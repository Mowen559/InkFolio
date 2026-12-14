import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/auth/cloud_auth_email_helper.dart';
import 'package:deepcloud_mobile/core/auth/cloud_invite_quota_service.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/cloud_bind_email_dialog.dart';

class _StubAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(RequestOptions options) handler;
  _StubAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => handler(options);

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('RegisterConfigInfo 解析 emailAuthRequired 开关默认值与开启态', () {
    final legacy = RegisterConfigInfo.fromJson({'registerMode': 'INVITE_OPTIONAL'});
    expect(legacy.emailAuthRequired, isFalse);

    final enforced = RegisterConfigInfo.fromJson({'registerMode': 'INVITE_OPTIONAL', 'emailAuthRequired': true});
    expect(enforced.emailAuthRequired, isTrue);
  });

  test('CloudAuthEmailHelper 引导绑定与绑定请求契约正确', () async {
    final calls = <Map<String, dynamic>>[];
    final dio = Dio()
      ..httpClientAdapter = _StubAdapter((options) async {
        calls.add({'method': options.method, 'path': options.path, 'data': options.data});
        return ResponseBody.fromString(
          jsonEncode({'code': '200', 'data': {'accessToken': 'jwt-1', 'refreshToken': 'ref-1'}}),
          200,
          headers: {Headers.contentTypeHeader: [Headers.jsonContentType]},
        );
      });

    final guided = await CloudAuthEmailHelper.completeGuidedEmailBind(
      dio: dio, serverBaseUrl: 'http://localhost:8080',
      bindTicket: 'tk-123', email: ' test@qq.com ', code: ' 654321 ',
    );
    expect(guided['accessToken'], 'jwt-1');
    expect(calls[0]['path'], 'http://localhost:8080/api/v1/auth/email/bind');
    expect(calls[0]['data'], {'bindTicket': 'tk-123', 'email': 'test@qq.com', 'code': '654321'});

    final bindRes = await CloudAuthEmailHelper.bindAccountEmail(
      executeRequest: (method, path, {data}) async => dio.request(
        'http://localhost:8080$path', data: data, options: Options(method: method),
      ),
      serverBaseUrl: 'http://localhost:8080',
      email: 'new@qq.com',
      code: '112233',
    );
    expect(bindRes.ok, isTrue);
    expect(calls[1]['method'], 'PUT');
    expect(calls[1]['path'], 'http://localhost:8080/api/v1/user/email');
  });

  testWidgets('CloudBindEmailDialog 换绑禁止向当前已绑邮箱发送验证码', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: CloudBindEmailDialog(currentEmail: 'self@qq.com')),
    ));
    expect(find.text('更换绑定邮箱'), findsOneWidget);
    expect(find.textContaining('self@qq.com'), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, 'SELF@qq.com');
    await tester.tap(find.text('获取验证码'));
    await tester.pump();
    expect(find.text('该邮箱已绑定到当前账号，请输入新的邮箱地址'), findsOneWidget);
  });
}
