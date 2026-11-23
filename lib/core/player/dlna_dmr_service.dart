import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';

/// 电视端接收投屏回调
typedef OnDlnaPlayReceived = void Function(String videoUrl, String title);
typedef OnDlnaControlReceived = void Function(String action, dynamic argument);

/// Android TV / 电视端 DLNA DMR (Digital Media Renderer) 接收端引擎
///
/// 核心特性：
/// 1. 监听 SSDP 组播 (239.255.255.250:1900)，响应手机与电脑的 M-SEARCH 探针；
/// 2. 宣告为 "DeepCloud 客厅电视"，对外提供标准 UPnP 协议描述 XML；
/// 3. 监听 AVTransport SOAP 指令 (SetAVTransportURI, Play, Pause, Stop)，一键唤起 PlayerPage。
class DlnaDmrService {
  static final DlnaDmrService instance = DlnaDmrService._internal();
  factory DlnaDmrService() => instance;
  DlnaDmrService._internal();

  bool _isRunning = false;
  RawDatagramSocket? _ssdpSocket;
  HttpServer? _httpServer;
  static const int _httpPort = 19896;

  OnDlnaPlayReceived? onPlayReceived;
  OnDlnaControlReceived? onControlReceived;

  String _currentUri = '';
  String _currentTitle = '移动端投屏媒体';
  String _transportState = 'STOPPED';

  bool get isRunning => _isRunning;

  /// 启动电视端 DMR 接收服务
  Future<void> start({
    String friendlyName = 'DeepCloud 客厅电视',
    OnDlnaPlayReceived? onPlay,
    OnDlnaControlReceived? onControl,
  }) async {
    if (_isRunning) return;
    onPlayReceived = onPlay;
    onControlReceived = onControl;

    try {
      // 1. 启动轻量 UPnP HTTP 服务 (端口 19896)
      try {
        _httpServer = await HttpServer.bind(InternetAddress.anyIPv4, _httpPort);
        _httpServer!.listen((req) => _handleHttpRequest(req, friendlyName));
        debugPrint('[DLNA DMR] 电视投屏接收 HTTP 引擎就绪: 0.0.0.0:$_httpPort');
      } catch (httpErr) {
        debugPrint('[DLNA DMR] HTTP 端口绑定静默降级: $httpErr');
      }

      // 2. 绑定 SSDP 组播套接字响应局域网扫描
      try {
        await _initSsdpResponder(friendlyName);
      } catch (ssdpErr) {
        debugPrint('[DLNA DMR] SSDP 组播绑定静默降级: $ssdpErr');
      }

      _isRunning = true;
    } catch (e) {
      debugPrint('[DLNA DMR] 启动异常: $e');
    }
  }

  /// 停止服务
  Future<void> stop() async {
    _ssdpSocket?.close();
    _ssdpSocket = null;
    await _httpServer?.close(force: true);
    _httpServer = null;
    _isRunning = false;
  }

  Future<void> _initSsdpResponder(String friendlyName) async {
    try {
      _ssdpSocket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        1900,
        reuseAddress: true,
        reusePort: !Platform.isWindows && !Platform.isAndroid,
      );

      final multicastGroup = InternetAddress('239.255.255.250');
      try {
        _ssdpSocket!.joinMulticast(multicastGroup);
      } catch (_) {}

      _ssdpSocket!.listen((RawSocketEvent event) {
        if (event == RawSocketEvent.read) {
          final datagram = _ssdpSocket!.receive();
          if (datagram != null) {
            final text = utf8.decode(datagram.data, allowMalformed: true);
            if (text.startsWith('M-SEARCH') &&
                (text.contains('MediaRenderer') || text.contains('ssdp:all'))) {
              _sendSsdpResponse(datagram.address, datagram.port);
            }
          }
        }
      });
    } catch (e) {
      debugPrint('[DLNA DMR] SSDP 套接字绑定提示: $e');
    }
  }

  Future<void> _sendSsdpResponse(InternetAddress remoteAddress, int remotePort) async {
    try {
      final localIp = await _getLocalIp();
      final response = 'HTTP/1.1 200 OK\r\n'
          'CACHE-CONTROL: max-age=1800\r\n'
          'DATE: ${HttpDate.format(DateTime.now())}\r\n'
          'EXT:\r\n'
          'LOCATION: http://$localIp:$_httpPort/description.xml\r\n'
          'SERVER: Android/10.0 UPnP/1.0 DeepCloud/1.0\r\n'
          'ST: urn:schemas-upnp-org:device:MediaRenderer:1\r\n'
          'USN: uuid:deepcloud-tv-dmr-001::urn:schemas-upnp-org:device:MediaRenderer:1\r\n\r\n';

      _ssdpSocket?.send(utf8.encode(response), remoteAddress, remotePort);
    } catch (_) {}
  }

  void _handleHttpRequest(HttpRequest request, String friendlyName) async {
    final path = request.uri.path;

    if (path == '/description.xml') {
      final xml = _buildDeviceDescriptionXml(friendlyName);
      request.response
        ..headers.contentType = ContentType('text', 'xml', charset: 'utf-8')
        ..write(xml);
      await request.response.close();
      return;
    }

    if (path == '/AVTransport/control') {
      final body = await utf8.decodeStream(request);
      _handleAvTransportSoap(request, body);
      return;
    }

    request.response
      ..statusCode = HttpStatus.notFound
      ..write('Not Found');
    await request.response.close();
  }

  void _handleAvTransportSoap(HttpRequest request, String soapBody) async {
    String action = 'Unknown';
    if (soapBody.contains('SetAVTransportURI')) {
      action = 'SetAVTransportURI';
      final uriMatch = RegExp(r'<CurrentURI>([^<]+)</CurrentURI>').firstMatch(soapBody);
      final metaMatch = RegExp(r'<CurrentURIMetaData>([^<]+)</CurrentURIMetaData>').firstMatch(soapBody);

      if (uriMatch != null) {
        _currentUri = uriMatch.group(1)!.trim();
        if (metaMatch != null) {
          final decodedMeta = _unescapeXml(metaMatch.group(1)!);
          final titleMatch = RegExp(r'<dc:title>([^<]+)</dc:title>').firstMatch(decodedMeta);
          if (titleMatch != null) {
            _currentTitle = titleMatch.group(1)!.trim();
          }
        }
      }
    } else if (soapBody.contains('Play')) {
      action = 'Play';
      _transportState = 'PLAYING';
      if (_currentUri.isNotEmpty && onPlayReceived != null) {
        onPlayReceived!(_currentUri, _currentTitle);
      }
      onControlReceived?.call('play', null);
    } else if (soapBody.contains('Pause')) {
      action = 'Pause';
      _transportState = 'PAUSED_PLAYBACK';
      onControlReceived?.call('pause', null);
    } else if (soapBody.contains('Stop')) {
      action = 'Stop';
      _transportState = 'STOPPED';
      onControlReceived?.call('stop', null);
    }

    final respXml = '<?xml version="1.0" encoding="utf-8"?>\r\n'
        '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">\r\n'
        '  <s:Body>\r\n'
        '    <u:${action}Response xmlns:u="urn:schemas-upnp-org:service:AVTransport:1">\r\n'
        '    </u:${action}Response>\r\n'
        '  </s:Body>\r\n'
        '</s:Envelope>';

    request.response
      ..headers.contentType = ContentType('text', 'xml', charset: 'utf-8')
      ..write(respXml);
    await request.response.close();
  }

  String _buildDeviceDescriptionXml(String friendlyName) {
    return '<?xml version="1.0"?>\r\n'
        '<root xmlns="urn:schemas-upnp-org:device-1-0">\r\n'
        '  <specVersion><major>1</major><minor>0</minor></specVersion>\r\n'
        '  <device>\r\n'
        '    <deviceType>urn:schemas-upnp-org:device:MediaRenderer:1</deviceType>\r\n'
        '    <friendlyName>$friendlyName</friendlyName>\r\n'
        '    <manufacturer>DeepCloud</manufacturer>\r\n'
        '    <modelName>DeepCloud TV DMR</modelName>\r\n'
        '    <UDN>uuid:deepcloud-tv-dmr-001</UDN>\r\n'
        '    <serviceList>\r\n'
        '      <service>\r\n'
        '        <serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType>\r\n'
        '        <serviceId>urn:upnp-org:serviceId:AVTransport</serviceId>\r\n'
        '        <controlURL>/AVTransport/control</controlURL>\r\n'
        '        <eventSubURL>/AVTransport/event</eventSubURL>\r\n'
        '        <SCPDURL>/AVTransport/scpd.xml</SCPDURL>\r\n'
        '      </service>\r\n'
        '    </serviceList>\r\n'
        '  </device>\r\n'
        '</root>';
  }

  String _unescapeXml(String input) {
    return input
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&amp;', '&')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'");
  }

  Future<String> _getLocalIp() async {
    try {
      final interfaces = await NetworkInterface.list(
        includeLoopback: false,
        type: InternetAddressType.IPv4,
      );
      if (interfaces.isNotEmpty && interfaces.first.addresses.isNotEmpty) {
        return interfaces.first.addresses.first.address;
      }
    } catch (_) {}
    return '127.0.0.1';
  }
}
