import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/auth/cloud_auth_profile_helper.dart';
import 'package:deepcloud_mobile/core/auth/cloud_auth_service.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_sidebar_profile_entry.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/cloud_profile_edit_dialog.dart';

class _ProfileStubAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(RequestOptions options) handler;
  _ProfileStubAdapter(this.handler);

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

  test('CloudUserProfile.isSafeAvatarUrl 仅允许 HTTP/HTTPS 网络图片链接', () {
    expect(CloudUserProfile.isSafeAvatarUrl('https://cdn.qq.com/a.png'), isTrue);
    expect(CloudUserProfile.isSafeAvatarUrl('http://img.example.com/1.jpg'), isTrue);
    expect(CloudUserProfile.isSafeAvatarUrl('javascript:alert(1)'), isFalse);
    expect(CloudUserProfile.isSafeAvatarUrl('data:image/png;base64,AAA'), isFalse);
    expect(CloudUserProfile.isSafeAvatarUrl('file:///tmp/a.png'), isFalse);
    expect(CloudUserProfile.isSafeAvatarUrl(''), isFalse);
  });

  test('CloudAuthProfileHelper.updateProfile 发送正确载荷并解析个人资料', () async {
    final calls = <Map<String, dynamic>>[];
    final dio = Dio()
      ..httpClientAdapter = _ProfileStubAdapter((options) async {
        calls.add({'method': options.method, 'path': options.path, 'data': options.data});
        return ResponseBody.fromString(
          jsonEncode({
            'code': '200',
            'data': {
              'username': '自由昵称·测试',
              'avatar': 'https://cdn.example.com/a.png',
              'gender': 'MALE',
              'age': 24,
              'qq': '2082188130',
              'bio': '喜欢折腾全端开发',
            },
          }),
          200,
          headers: {Headers.contentTypeHeader: [Headers.jsonContentType]},
        );
      });

    final res = await CloudAuthProfileHelper.updateProfile(
      executeRequest: (method, path, {data}) async => dio.request(
        'http://localhost:8080$path',
        data: data,
        options: Options(method: method),
      ),
      serverBaseUrl: 'http://localhost:8080',
      username: '自由昵称·测试',
      avatar: 'https://cdn.example.com/a.png',
      gender: 'MALE',
      age: 24,
      qq: '2082188130',
      bio: '喜欢折腾全端开发',
    );
    expect(res.ok, isTrue);
    expect(res.username, '自由昵称·测试');
    expect(res.profile?.age, 24);
    expect(res.profile?.bio, '喜欢折腾全端开发');
    expect(calls[0]['method'], 'PUT');
    expect(calls[0]['path'], 'http://localhost:8080/api/v1/user/profile');
  });

  testWidgets('CloudProfileEditDialog 校验证书协议与非必填字段回显，HikerSidebarProfileEntry 安全渲染', (tester) async {
    CloudAuthService.instance.setSessionForTesting(username: '自由用户名', loggedIn: true);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: HikerSidebarProfileEntry(onTap: () {})),
    ));
    expect(find.text('自由用户名'), findsOneWidget);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: CloudProfileEditDialog(auth: CloudAuthService.instance)),
    ));
    await tester.enterText(find.byType(TextField).first, 'javascript:alert(1)');
    await tester.tap(find.text('保存资料'));
    await tester.pump();
    expect(find.text('头像仅支持 http:// 或 https:// 网络图片链接'), findsOneWidget);
  });
}
