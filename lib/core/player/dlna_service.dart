import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// DLNA 渲染设备模型 (UPnP MediaRenderer)
class DlnaDevice {
  final String id;
  final String name;
  final String ip;
  final String location;
  final String controlUrl;

  DlnaDevice({
    required this.id,
    required this.name,
    required this.ip,
    required this.location,
    required this.controlUrl,
  });
}

/// 移动端与 TV 跨端 DLNA / UPnP 投屏与双向控制中枢 (DlnaService)
class DlnaService extends ChangeNotifier {
  static final DlnaService instance = DlnaService._internal();
  factory DlnaService() => instance;
  DlnaService._internal();

  final List<DlnaDevice> _devices = [];
  bool _isScanning = false;

  // 活跃投屏状态
  DlnaDevice? _activeDevice;
  bool _isCasting = false;
  bool _isPlaying = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  String _currentTitle = '';

  Timer? _pollingTimer;
  HttpServer? _proxyServer;
  static const int _proxyPort = 19895;

  List<DlnaDevice> get devices => _devices;
  bool get isScanning => _isScanning;
  bool get isCasting => _isCasting;
  bool get isPlaying => _isPlaying;
  DlnaDevice? get activeDevice => _activeDevice;
  Duration get position => _position;
  Duration get duration => _duration;
  String get currentTitle => _currentTitle;

  /// 初始化本地防盗链代理服务器
  Future<void> initProxy() async {
    if (_proxyServer != null) return;
    try {
      _proxyServer = await HttpServer.bind(InternetAddress.anyIPv4, _proxyPort);
      _proxyServer!.listen(_handleProxyRequest);
      debugPrint('[DLNA] 本地投屏代理服务启动: 0.0.0.0:$_proxyPort');
    } catch (e) {
      debugPrint('[DLNA] 代理服务启动异常或端口占用: $e');
    }
  }

  /// 获取本机非虚拟局域网 IP
  Future<String> _getLocalIp() async {
    try {
      final interfaces = await NetworkInterface.list(
        includeLoopback: false,
        type: InternetAddressType.IPv4,
      );
      for (final iface in interfaces) {
        final name = iface.name.toLowerCase();
        if (!name.contains('wsl') &&
            !name.contains('docker') &&
            !name.contains('vmware') &&
            !name.contains('vbox')) {
          if (iface.addresses.isNotEmpty) {
            return iface.addresses.first.address;
          }
        }
      }
      if (interfaces.isNotEmpty && interfaces.first.addresses.isNotEmpty) {
        return interfaces.first.addresses.first.address;
      }
    } catch (_) {}
    return '127.0.0.1';
  }

  /// 处理代理流媒体转发 (注入 Referer / UA，攻克 403 黑屏)
  void _handleProxyRequest(HttpRequest request) async {
    try {
      final targetUrl = request.uri.queryParameters['url'];
      if (targetUrl == null || targetUrl.isEmpty) {
        request.response.statusCode = HttpStatus.badRequest;
        request.response.close();
        return;
      }

      final client = HttpClient();
      final remoteReq = await client.getUrl(Uri.parse(targetUrl));

      // 提取并注入 Headers
      final rawHeaders = request.uri.queryParameters['headers'];
      if (rawHeaders != null && rawHeaders.isNotEmpty) {
        try {
          final Map<String, dynamic> headersMap = jsonDecode(rawHeaders);
          headersMap.forEach((k, v) {
            remoteReq.headers.set(k, v.toString());
          });
        } catch (_) {}
      }

      // 透传 Range 请求头 (电视断点/切片拉流支持)
      final range = request.headers.value(HttpHeaders.rangeHeader);
      if (range != null) {
        remoteReq.headers.set(HttpHeaders.rangeHeader, range);
      }

      final remoteRes = await remoteReq.close();
      request.response.statusCode = remoteRes.statusCode;

      remoteRes.headers.forEach((name, values) {
        for (var v in values) {
          request.response.headers.add(name, v);
        }
      });
      request.response.headers.set('Access-Control-Allow-Origin', '*');

      await remoteRes.pipe(request.response);
    } catch (e) {
      try {
        request.response.statusCode = HttpStatus.internalServerError;
        request.response.close();
      } catch (_) {}
    }
  }

  /// 扫描局域网 UPnP / DLNA 渲染设备 (SSDP 组播发现)
  Future<List<DlnaDevice>> scanDevices({int timeoutSeconds = 3}) async {
    if (_isScanning) return _devices;
    _isScanning = true;
    _devices.clear();
    notifyListeners();

    RawDatagramSocket? socket;
    try {
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      socket.broadcastEnabled = true;

      const ssdpMsg = 'M-SEARCH * HTTP/1.1\r\n'
          'HOST: 239.255.255.250:1900\r\n'
          'MAN: "ssdp:discover"\r\n'
          'MX: 2\r\n'
          'ST: urn:schemas-upnp-org:device:MediaRenderer:1\r\n\r\n';

      final targetGroup = InternetAddress('239.255.255.250');
      socket.send(utf8.encode(ssdpMsg), targetGroup, 1900);

      final Map<String, String> foundLocations = {};

      final completer = Completer<void>();
      Timer(Duration(seconds: timeoutSeconds), () {
        if (!completer.isCompleted) completer.complete();
      });

      socket.listen((RawSocketEvent event) {
        if (event == RawSocketEvent.read) {
          final datagram = socket!.receive();
          if (datagram != null) {
            final text = utf8.decode(datagram.data, allowMalformed: true);
            final locMatch = RegExp(r'LOCATION:\s*(https?://[^\r\n]+)',
                    caseSensitive: false)
                .firstMatch(text);
            final usnMatch =
                RegExp(r'USN:\s*([^\r\n]+)', caseSensitive: false)
                    .firstMatch(text);

            if (locMatch != null) {
              final loc = locMatch.group(1)!.trim();
              final usn = usnMatch != null ? usnMatch.group(1)!.trim() : loc;
              foundLocations[usn] = loc;
            }
          }
        }
      });

      await completer.future;

      // 异步解析各设备的 XML 描述文件
      for (final entry in foundLocations.entries) {
        try {
          final loc = entry.value;
          final res = await http.get(Uri.parse(loc)).timeout(
                const Duration(seconds: 2),
              );
          if (res.statusCode == 200) {
            final xml = res.body;
            final nameMatch = RegExp(r'<friendlyName>([^<]+)</friendlyName>',
                    caseSensitive: false)
                .firstMatch(xml);
            final friendlyName =
                nameMatch != null ? nameMatch.group(1)!.trim() : '大屏电视';

            // 提取 AVTransport controlURL
            String controlUrl = '';
            if (xml.contains('urn:schemas-upnp-org:service:AVTransport:1')) {
              final transportBlock = xml.split(
                  'urn:schemas-upnp-org:service:AVTransport:1')[1];
              final ctrlMatch = RegExp(r'<controlURL>([^<]+)</controlURL>',
                      caseSensitive: false)
                  .firstMatch(transportBlock);
              if (ctrlMatch != null) {
                final rawCtrl = ctrlMatch.group(1)!.trim();
                final baseUri = Uri.parse(loc);
                controlUrl = baseUri.resolve(rawCtrl).toString();
              }
            }

            if (controlUrl.isNotEmpty) {
              final ip = Uri.parse(loc).host;
              _devices.add(DlnaDevice(
                id: entry.key,
                name: friendlyName,
                ip: ip,
                location: loc,
                controlUrl: controlUrl,
              ));
            }
          }
        } catch (_) {}
      }
    } catch (e) {
      debugPrint('[DlnaService] 扫描异常: $e');
    } finally {
      socket?.close();
      _isScanning = false;
      notifyListeners();
    }

    return _devices;
  }

  /// 发起投屏播放
  Future<bool> startCast({
    required DlnaDevice device,
    required String videoUrl,
    required String title,
    Map<String, String>? headers,
  }) async {
    await initProxy();
    _activeDevice = device;
    _currentTitle = title;

    // 处理防盗链代理转换
    String playUrl = videoUrl;
    Map<String, String> finalHeaders = headers ?? {};

    if (videoUrl.contains('@')) {
      final parts = videoUrl.split('@');
      playUrl = parts[0];
      for (final seg in parts.slice(1)) {
        final eq = seg.indexOf('=');
        if (eq != -1) {
          finalHeaders[seg.substring(0, eq).trim()] =
              seg.substring(eq + 1).trim();
        }
      }
    }

    if (finalHeaders.isNotEmpty) {
      final localIp = await _getLocalIp();
      final encUrl = Uri.encodeComponent(playUrl);
      final encHeaders = Uri.encodeComponent(jsonEncode(finalHeaders));
      playUrl =
          'http://$localIp:$_proxyPort/cast/stream?url=$encUrl&headers=$encHeaders';
    }

    // 1. 发送 SetAVTransportURI
    final setUriSuccess = await _sendSoapAction(
      controlUrl: device.controlUrl,
      serviceType: 'urn:schemas-upnp-org:service:AVTransport:1',
      action: 'SetAVTransportURI',
      arguments: {
        'InstanceID': '0',
        'CurrentURI': playUrl,
        'CurrentURIMetaData': _buildDidlMetadata(title, playUrl),
      },
    );

    if (!setUriSuccess) {
      return false;
    }

    // 2. 发送 Play
    final playSuccess = await _sendSoapAction(
      controlUrl: device.controlUrl,
      serviceType: 'urn:schemas-upnp-org:service:AVTransport:1',
      action: 'Play',
      arguments: {
        'InstanceID': '0',
        'Speed': '1',
      },
    );

    if (playSuccess) {
      _isCasting = true;
      _isPlaying = true;
      notifyListeners();
      _startStatusPolling();
      return true;
    }

    return false;
  }

  /// 暂停
  Future<bool> pause() async {
    if (_activeDevice == null) return false;
    final ok = await _sendSoapAction(
      controlUrl: _activeDevice!.controlUrl,
      serviceType: 'urn:schemas-upnp-org:service:AVTransport:1',
      action: 'Pause',
      arguments: {'InstanceID': '0'},
    );
    if (ok) {
      _isPlaying = false;
      notifyListeners();
    }
    return ok;
  }

  /// 恢复播放
  Future<bool> resume() async {
    if (_activeDevice == null) return false;
    final ok = await _sendSoapAction(
      controlUrl: _activeDevice!.controlUrl,
      serviceType: 'urn:schemas-upnp-org:service:AVTransport:1',
      action: 'Play',
      arguments: {'InstanceID': '0', 'Speed': '1'},
    );
    if (ok) {
      _isPlaying = true;
      notifyListeners();
    }
    return ok;
  }

  /// 进度 Seek
  Future<bool> seek(Duration target) async {
    if (_activeDevice == null) return false;
    final timeStr = _formatDuration(target);
    return await _sendSoapAction(
      controlUrl: _activeDevice!.controlUrl,
      serviceType: 'urn:schemas-upnp-org:service:AVTransport:1',
      action: 'Seek',
      arguments: {
        'InstanceID': '0',
        'Unit': 'REL_TIME',
        'Target': timeStr,
      },
    );
  }

  /// 停止投屏
  Future<void> stopCast() async {
    if (_activeDevice != null) {
      await _sendSoapAction(
        controlUrl: _activeDevice!.controlUrl,
        serviceType: 'urn:schemas-upnp-org:service:AVTransport:1',
        action: 'Stop',
        arguments: {'InstanceID': '0'},
      );
    }
    _stopStatusPolling();
    _isCasting = false;
    _isPlaying = false;
    _activeDevice = null;
    notifyListeners();
  }

  void _startStatusPolling() {
    _pollingTimer?.cancel();
    _pollingTimer = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (_activeDevice == null || !_isCasting) return;
      try {
        final soapBody = await _callSoap(
          controlUrl: _activeDevice!.controlUrl,
          serviceType: 'urn:schemas-upnp-org:service:AVTransport:1',
          action: 'GetPositionInfo',
          arguments: {'InstanceID': '0'},
        );
        if (soapBody != null) {
          final relTimeMatch =
              RegExp(r'<RelTime>([^<]+)</RelTime>').firstMatch(soapBody);
          final trackDurMatch =
              RegExp(r'<TrackDuration>([^<]+)</TrackDuration>')
                  .firstMatch(soapBody);

          if (relTimeMatch != null) {
            _position = _parseDuration(relTimeMatch.group(1)!);
          }
          if (trackDurMatch != null) {
            _duration = _parseDuration(trackDurMatch.group(1)!);
          }
          notifyListeners();
        }
      } catch (_) {}
    });
  }

  void _stopStatusPolling() {
    _pollingTimer?.cancel();
    _pollingTimer = null;
  }

  Future<bool> _sendSoapAction({
    required String controlUrl,
    required String serviceType,
    required String action,
    required Map<String, String> arguments,
  }) async {
    final res = await _callSoap(
      controlUrl: controlUrl,
      serviceType: serviceType,
      action: action,
      arguments: arguments,
    );
    return res != null;
  }

  Future<String?> _callSoap({
    required String controlUrl,
    required String serviceType,
    required String action,
    required Map<String, String> arguments,
  }) async {
    try {
      final argsXml = arguments.entries
          .map((e) => '<${e.key}>${e.value}</${e.key}>')
          .join('');
      final soapXml = '<?xml version="1.0" encoding="utf-8"?>\r\n'
          '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">\r\n'
          '  <s:Body>\r\n'
          '    <u:$action xmlns:u="$serviceType">\r\n'
          '      $argsXml\r\n'
          '    </u:$action>\r\n'
          '  </s:Body>\r\n'
          '</s:Envelope>';

      final resp = await http.post(
        Uri.parse(controlUrl),
        headers: {
          'Content-Type': 'text/xml; charset="utf-8"',
          'SOAPACTION': '"$serviceType#$action"',
        },
        body: utf8.encode(soapXml),
      ).timeout(const Duration(seconds: 4));

      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        return resp.body;
      }
    } catch (_) {}
    return null;
  }

  String _buildDidlMetadata(String title, String url) {
    final isM3u8 = url.contains('.m3u8');
    final mime = isM3u8 ? 'application/vnd.apple.mpegurl' : 'video/mp4';
    return '<DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" '
        'xmlns:dc="http://purl.org/dc/elements/1.1/" '
        'xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">'
        '<item id="0" parentID="-1" restricted="1">'
        '<dc:title>$title</dc:title>'
        '<upnp:class>object.item.videoItem</upnp:class>'
        '<res protocolInfo="http-get:*:$mime:*">$url</res>'
        '</item>'
        '</DIDL-Lite>';
  }

  String _formatDuration(Duration d) {
    final h = d.inHours.toString().padLeft(2, '0');
    final m = (d.inMinutes % 60).toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  Duration _parseDuration(String text) {
    try {
      final parts = text.split(':');
      if (parts.length == 3) {
        final h = int.parse(parts[0]);
        final m = int.parse(parts[1]);
        final s = double.parse(parts[2]).toInt();
        return Duration(hours: h, minutes: m, seconds: s);
      }
    } catch (_) {}
    return Duration.zero;
  }

  @override
  void dispose() {
    _stopStatusPolling();
    _proxyServer?.close(force: true);
    super.dispose();
  }
}

extension _ListSlice<T> on List<T> {
  List<T> slice(int start, [int? end]) {
    final actualEnd = end ?? length;
    return sublist(start, actualEnd);
  }
}
