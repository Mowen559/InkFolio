import 'package:deepcloud_mobile/core/auth/cloud_auth_service.dart';
import 'package:deepcloud_mobile/core/auth/oidc_self_service.dart';
import 'package:deepcloud_mobile/core/auth/oidc_webview_bridge.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('OidcSelfService', () {
    test('lists, creates and unwraps self-service OIDC apps', () async {
      final calls = <String>[];
      final service = OidcSelfService(
        executeRequest: (method, path, {data}) async {
          calls.add('$method $path');
          if (method == 'GET') {
            return Response(
              requestOptions: RequestOptions(path: path),
              data: {
                'code': '200',
                'data': {
                  'records': [
                    {
                      'clientId': 'miniapp-123',
                      'clientName': '测试小程序',
                      'clientType': 'PUBLIC',
                      'redirectUris': ['deepcloud://miniapp/auth/callback'],
                      'scopes': ['openid', 'profile'],
                      'requireConsent': false,
                    }
                  ],
                },
              },
            );
          }
          if (method == 'POST' && path == '/api/v1/iam/oidc-clients/my') {
            return Response(
              requestOptions: RequestOptions(path: path),
              data: {
                'code': '200',
                'data': {'clientId': 'miniapp-new', 'clientSecret': 'sec-abc'},
              },
            );
          }
          return Response(requestOptions: RequestOptions(path: path), data: {'code': '200'});
        },
      );

      final list = await service.listMyClients(keyword: '测试');
      expect(list.length, 1);
      expect(list.first.clientId, 'miniapp-123');
      expect(list.first.requireConsent, isFalse);

      final created = await service.createMyClient(
        clientName: '新小程序',
        clientIdPrefix: 'miniapp',
        clientType: 'CONFIDENTIAL',
        redirectUris: ['deepcloud://miniapp/cb'],
        requireConsent: false,
      );
      expect(created.clientId, 'miniapp-new');
      expect(created.clientSecret, 'sec-abc');
      expect(calls.first, contains('keyword='));
    });

    test('throws error message when backend returns non-200 business code', () async {
      final service = OidcSelfService(
        executeRequest: (method, path, {data}) async => Response(
          requestOptions: RequestOptions(path: path),
          data: {'code': '400', 'message': '无权操作该单点登录应用'},
        ),
      );

      await expectLater(
        service.deleteMyClient('other-app'),
        throwsA(isA<Exception>().having((e) => e.toString(), 'msg', contains('无权操作'))),
      );
    });
  });

  group('OidcWebviewBridge', () {
    test('enforces Windows active WebView guard before writing cookie', () async {
      final auth = CloudAuthService();
      auth.setSessionForTesting(token: 'jwt-token-xyz', loggedIn: true);

      var writeCount = 0;
      String? writtenName;
      String? writtenValue;
      final bridge = OidcWebviewBridge(
        authService: auth,
        isWindowsChecker: () => true,
        cookieWriter: ({
          required url,
          required name,
          required value,
          required domain,
          required path,
          required isSecure,
          required isHttpOnly,
        }) async {
          writeCount++;
          writtenName = name;
          writtenValue = value;
          expect(isHttpOnly, isTrue);
        },
      );

      final skipped = await bridge.syncSessionCookie(hasActiveWebView: false);
      expect(skipped, isFalse);
      expect(writeCount, 0);

      final synced = await bridge.syncSessionCookie(hasActiveWebView: true);
      expect(synced, isTrue);
      expect(writeCount, 1);
      expect(writtenName, OidcWebviewBridge.accessTokenCookieName);
      expect(writtenValue, 'jwt-token-xyz');
    });

    test('matches only platform OIDC authorize/consent/login paths on server host', () {
      final auth = CloudAuthService();
      final serverUri = Uri.parse(auth.serverBaseUrl);
      final bridge = OidcWebviewBridge(authService: auth);

      expect(
        bridge.isPlatformAuthorizeUri(Uri.parse('${serverUri.scheme}://${serverUri.authority}/oauth2/authorize?client_id=x')),
        isTrue,
      );
      expect(
        bridge.isPlatformAuthorizeUri(Uri.parse('${serverUri.scheme}://${serverUri.authority}/oauth2/consent')),
        isTrue,
      );
      expect(
        bridge.isPlatformAuthorizeUri(Uri.parse('https://evil.example.com/oauth2/authorize')),
        isFalse,
      );
    });
  });
}
