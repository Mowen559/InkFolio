import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:http2/http2.dart';
import '../network/http_body_coercer.dart';
import '../network/http_client.dart';
import '../network/hybrid_cookie_bridge.dart';
import '../network/response_charset_decoder.dart';

/// 纯 Dart HTTP/2 (ALPN h2 / h2c prior-knowledge) 规则网络传输器，支持二进制 gRPC 与 trailers。
class HikerHttp2Transport {
  HikerHttp2Transport._();

  static const Set<String> _forbiddenHeaders = {
    'connection',
    'keep-alive',
    'proxy-connection',
    'transfer-encoding',
    'upgrade',
    'host',
  };

  static bool shouldUseHttp2({
    required String url,
    Map<String, dynamic>? headers,
    bool http2 = false,
    List<String>? protocols,
  }) {
    if (!url.startsWith('http://') && !url.startsWith('https://')) return false;
    if (http2) return true;
    final lowProtos = protocols?.map((p) => p.trim().toLowerCase()).toList() ?? const [];
    if (lowProtos.any((p) => p == 'h2' || p == 'h2_prior_knowledge' || p == 'http/2')) return true;
    if (lowProtos.length == 1 && lowProtos.first == 'http/1.1') return false;
    if (headers != null) {
      for (final e in headers.entries) {
        if (e.key.toLowerCase() == 'content-type' && e.value.toString().toLowerCase().contains('application/grpc')) {
          return true;
        }
      }
    }
    return false;
  }

  static Future<String?> execute({
    required String url,
    required String method,
    required Map<String, dynamic> headers,
    dynamic body,
    int? timeoutMs,
    bool withHeaders = false,
    bool withStatusCode = false,
    bool onlyHeaders = false,
    bool toHex = false,
    bool toBase64 = false,
    String? fallbackUa,
    String? ruleTitle,
    String? preloadedCookie,
    String? explicitCharset,
    List<String>? protocols,
  }) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasAuthority) return null;
    final isHttps = uri.scheme == 'https';
    final timeout = Duration(milliseconds: (timeoutMs ?? 15000).clamp(1500, 35000));
    final allowsHttp11 = protocols?.any((p) => p.trim().toLowerCase() == 'http/1.1') ?? false;

    Socket? socket;
    ClientTransportConnection? transport;
    try {
      if (isHttps) {
        final secure = await SecureSocket.connect(
          uri.host,
          uri.hasPort ? uri.port : 443,
          supportedProtocols: allowsHttp11 ? const ['h2', 'http/1.1'] : const ['h2'],
          onBadCertificate: (_) => true,
          timeout: timeout,
        );
        socket = secure;
        final negotiated = secure.selectedProtocol?.toLowerCase() ?? '';
        if (allowsHttp11 && negotiated != 'h2') {
          secure.destroy();
          return null;
        }
      } else {
        socket = await Socket.connect(uri.host, uri.hasPort ? uri.port : 80, timeout: timeout);
      }

      transport = ClientTransportConnection.viaSocket(socket);
      final reqHeaders = _buildHeaders(
        uri: uri,
        method: method,
        headers: headers,
        fallbackUa: fallbackUa,
        ruleTitle: ruleTitle,
        preloadedCookie: preloadedCookie,
      );
      final bodyBytes = (method == 'GET' || method == 'HEAD') ? null : _coerceBody(body, headers);
      final stream = transport.makeRequest(reqHeaders, endStream: bodyBytes == null || bodyBytes.isEmpty);
      if (bodyBytes != null && bodyBytes.isNotEmpty) {
        stream.sendData(bodyBytes, endStream: true);
      }

      int statusCode = 200;
      bool gotInitialHeaders = false;
      final respHeaders = <String, String>{};
      final respTrailers = <String, String>{};
      final chunks = <int>[];

      await for (final msg in stream.incomingMessages.timeout(timeout)) {
        if (msg is HeadersStreamMessage) {
          if (!gotInitialHeaders) {
            gotInitialHeaders = true;
            for (final h in msg.headers) {
              final k = utf8.decode(h.name, allowMalformed: true).toLowerCase();
              final v = utf8.decode(h.value, allowMalformed: true);
              if (k == ':status') {
                statusCode = int.tryParse(v) ?? 200;
              } else if (!k.startsWith(':')) {
                _appendHeader(respHeaders, k, v);
              }
            }
          } else {
            for (final h in msg.headers) {
              final k = utf8.decode(h.name, allowMalformed: true).toLowerCase();
              final v = utf8.decode(h.value, allowMalformed: true);
              if (!k.startsWith(':')) _appendHeader(respTrailers, k, v);
            }
          }
        } else if (msg is DataStreamMessage) {
          if (!onlyHeaders) chunks.addAll(msg.bytes);
        }
      }

      final setCookie = respHeaders['set-cookie'];
      if (setCookie != null && setCookie.isNotEmpty && uri.host.isNotEmpty) {
        HybridCookieBridge.instance.saveCookie(uri.host.toLowerCase(), setCookie, ruleTitle: ruleTitle);
      }

      List<int> decodedBytes = chunks;
      final enc = (respHeaders['content-encoding'] ?? '').toLowerCase();
      if (!toHex && !toBase64 && !onlyHeaders && chunks.isNotEmpty) {
        try {
          if (enc.contains('gzip')) {
            decodedBytes = gzip.decode(chunks);
          } else if (enc.contains('deflate')) {
            decodedBytes = zlib.decode(chunks);
          }
        } catch (_) {}
      }

      final bodyOut = onlyHeaders
          ? ''
          : (toBase64
              ? HttpBodyCoercer.bytesToBase64(decodedBytes)
              : (toHex
                  ? decodedBytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join()
                  : ResponseCharsetDecoder.decodeBytes(
                      decodedBytes,
                      explicitCharset: explicitCharset,
                      contentType: respHeaders['content-type'],
                    )));

      if (onlyHeaders || withHeaders || withStatusCode) {
        return jsonEncode({
          'statusCode': statusCode,
          'code': statusCode,
          'protocol': isHttps ? 'h2' : 'h2c',
          'headers': respHeaders,
          'trailers': respTrailers,
          'body': bodyOut,
          if (toBase64) 'bodyEncoding': 'base64',
          'url': url,
        });
      }
      return bodyOut;
    } on TimeoutException {
      return null;
    } on Object {
      return null;
    } finally {
      try { await transport?.finish().timeout(const Duration(milliseconds: 200)); } catch (_) {}
      try { socket?.destroy(); } catch (_) {}
    }
  }

  static void _appendHeader(Map<String, String> target, String k, String v) {
    final prev = target[k];
    target[k] = prev == null ? v : (k == 'set-cookie' ? '$prev; $v' : '$prev, $v');
  }

  static List<Header> _buildHeaders({
    required Uri uri,
    required String method,
    required Map<String, dynamic> headers,
    String? fallbackUa,
    String? ruleTitle,
    String? preloadedCookie,
  }) {
    final path = '${uri.path.isEmpty ? '/' : uri.path}${uri.hasQuery ? '?${uri.query}' : ''}';
    final authority = uri.hasPort ? '${uri.host}:${uri.port}' : uri.host;
    final out = <Header>[
      Header.ascii(':method', method.toUpperCase()),
      Header.ascii(':path', path),
      Header.ascii(':scheme', uri.scheme),
      Header.ascii(':authority', authority),
    ];
    bool hasUa = false;
    bool hasCookie = false;
    headers.forEach((k, v) {
      final low = k.toLowerCase();
      if (low.startsWith(':') || _forbiddenHeaders.contains(low)) return;
      if (low == 'te' && v.toString().toLowerCase() != 'trailers') return;
      final val = low == 'user-agent' ? AppHttpClient.resolveUserAgent(v.toString()) : v.toString();
      if (low == 'user-agent') hasUa = true;
      if (low == 'cookie' && val.trim().isNotEmpty) hasCookie = true;
      out.add(Header.ascii(low, val));
    });
    if (!hasUa) {
      final boundUa = uri.host.isNotEmpty ? HybridCookieBridge.instance.getBoundUaForHost(uri.host) : null;
      final ua = (boundUa != null && boundUa.isNotEmpty)
          ? boundUa
          : AppHttpClient.resolveUserAgent(
              fallbackUa,
              preferDesktopFallback: !uri.host.toLowerCase().startsWith('m.'),
            );
      out.add(Header.ascii('user-agent', ua));
    }
    if (!hasCookie && uri.host.isNotEmpty) {
      final ck = HybridCookieBridge.instance.getMergedCookieForHost(
        uri.host.toLowerCase(),
        ruleTitle: ruleTitle,
        preloadedCookie: preloadedCookie,
      );
      if (ck.isNotEmpty) out.add(Header.ascii('cookie', ck));
    }
    return out;
  }

  static Uint8List? _coerceBody(dynamic body, Map<String, dynamic> headers) {
    final coerced = HttpBodyCoercer.coerce(body);
    if (coerced != null) return coerced;
    if (body == null) return null;
    if (body is String) return Uint8List.fromList(utf8.encode(body));
    if (body is Map) {
      final ct = headers.entries
          .firstWhere((e) => e.key.toLowerCase() == 'content-type', orElse: () => const MapEntry('', ''))
          .value
          .toString()
          .toLowerCase();
      final str = ct.contains('application/json')
          ? jsonEncode(body)
          : body.entries.map((e) => '${Uri.encodeQueryComponent('${e.key}')}=${Uri.encodeQueryComponent('${e.value ?? ''}')}').join('&');
      return Uint8List.fromList(utf8.encode(str));
    }
    return Uint8List.fromList(utf8.encode(body.toString()));
  }
}
