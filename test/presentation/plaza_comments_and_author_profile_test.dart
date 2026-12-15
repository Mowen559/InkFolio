import 'dart:convert';
import 'package:deepcloud_mobile/core/auth/cloud_auth_service.dart';
import 'package:deepcloud_mobile/core/market/community_plaza_service.dart';
import 'package:deepcloud_mobile/presentation/pages/market/plaza_author_profile_sheet.dart';
import 'package:deepcloud_mobile/presentation/pages/market/plaza_rule_detail_sheet.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    CloudAuthService.instance.dio.interceptors.clear();
  });

  String buildJwt(String userId, String username) {
    final header = base64Url.encode(utf8.encode('{"alg":"none","typ":"JWT"}')).replaceAll('=', '');
    final exp = DateTime.now().add(const Duration(hours: 2)).millisecondsSinceEpoch ~/ 1000;
    final payload = base64Url
        .encode(utf8.encode(jsonEncode({'sub': userId, 'userName': username, 'exp': exp})))
        .replaceAll('=', '');
    return '$header.$payload.sig';
  }

  testWidgets('评论展示头像/时间、支持回复与折叠展开回复，并可打开用户资料主页与关注作者', (tester) async {
    CloudAuthService.instance.setSessionForTesting(
      token: buildJwt('100', 'viewer_user'),
      userId: '100',
      username: 'viewer_user',
      loggedIn: true,
    );

    final postedBodies = <Map<String, dynamic>>[];
    final followCalls = <Map<String, dynamic>>[];

    final dio = CloudAuthService.instance.dio;
    dio.interceptors.clear();
    dio.interceptors.add(InterceptorsWrapper(
      onRequest: (options, handler) {
        final path = options.uri.path;
        final qp = options.uri.queryParameters;
        if (options.method == 'GET' && path == '/api/v1/social/comments') {
          if (qp['rootId'] == '1') {
            handler.resolve(Response(
              requestOptions: options,
              statusCode: 200,
              data: {
                'code': '200',
                'data': {
                  'list': [
                    {
                      'id': 11,
                      'authorUserId': 200,
                      'authorUsername': '作者小红',
                      'authorAvatar': '',
                      'replyToUserId': 300,
                      'replyToUsername': '路人甲',
                      'rootId': 1,
                      'parentId': 1,
                      'content': '已修复短口令失效问题',
                      'replyCount': 0,
                      'createTime': DateTime.now().toIso8601String(),
                    },
                  ],
                },
              },
            ));
            return;
          }
          handler.resolve(Response(
            requestOptions: options,
            statusCode: 200,
            data: {
              'code': '200',
              'data': {
                'list': [
                  {
                    'id': 1,
                    'authorUserId': 300,
                    'authorUsername': '路人甲',
                    'authorAvatar': '',
                    'content': '书音FM很稳定',
                    'replyCount': 1,
                    'createTime': DateTime.now().subtract(const Duration(minutes: 5)).toIso8601String(),
                  },
                ],
              },
            },
          ));
          return;
        }
        if (options.method == 'POST' && path == '/api/v1/social/comments') {
          postedBodies.add(Map<String, dynamic>.from(options.data as Map));
          handler.resolve(Response(requestOptions: options, statusCode: 200, data: {'code': '200', 'data': 12}));
          return;
        }
        if (options.method == 'POST' && path == '/api/v1/social/relations/follow') {
          followCalls.add(Map<String, dynamic>.from(options.data as Map));
          handler.resolve(Response(requestOptions: options, statusCode: 200, data: {'code': '200', 'data': null}));
          return;
        }
        if (options.method == 'GET' && path == '/api/v1/market/cloud-shares/plaza/authors/300') {
          handler.resolve(Response(
            requestOptions: options,
            statusCode: 200,
            data: {
              'code': '200',
              'data': {
                'authorUserId': 300,
                'authorUsername': '路人甲',
                'authorAvatar': '',
                'gender': 'MALE',
                'age': 26,
                'bio': '专注有声书规则测试',
                'followerCount': 18,
                'followingCount': 4,
                'followedByMe': false,
                'totalLikes': 33,
                'rules': [
                  {
                    'id': 88,
                    'ownerUserId': 300,
                    'ownerUsername': '路人甲',
                    'visibility': 'PUBLIC',
                    'fileType': 'SHORT_TOKEN',
                    'category': 'audio',
                    'title': '路人甲分享的有声站',
                    'summary': '高音质直连',
                    'activeShareCode': '',
                    'shareUri': '',
                    'passwordProtected': false,
                    'authorPrice': 0,
                    'totalInkCost': 1,
                    'downloadCount': 12,
                    'likeCount': 5,
                    'commentCount': 2,
                    'followerCount': 18,
                    'likedByMe': false,
                    'followedByMe': false,
                    'unlockedByMe': false,
                    'staleWarning': false,
                    'staleDays': 0,
                  },
                ],
              },
            },
          ));
          return;
        }
        handler.resolve(Response(requestOptions: options, statusCode: 200, data: {'code': '200', 'data': {}}));
      },
    ));

    const card = PlazaRuleCard(
      id: 77,
      ownerUserId: 200,
      ownerUsername: '作者小红',
      visibility: 'PUBLIC',
      fileType: 'SHORT_TOKEN',
      category: 'audio',
      title: '书音FM听书',
      summary: '海阔视界规则短口令',
      activeShareCode: 'ABCD1234',
      shareUri: 'dccloud://ABCD1234',
      authorPrice: 0,
      totalInkCost: 1,
      downloadCount: 5,
      likeCount: 1,
      commentCount: 1,
      followerCount: 3,
      likedByMe: false,
      followedByMe: false,
      unlockedByMe: false,
      ownedByMe: false,
      staleWarning: false,
      staleDays: 0,
    );

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PlazaRuleDetailSheet(card: card, onChanged: () {}),
      ),
    ));
    await tester.pumpAndSettle();

    // 1. 关注作者按钮可见且可点击
    expect(find.text('+ 关注作者'), findsOneWidget);
    await tester.tap(find.text('+ 关注作者'));
    await tester.pumpAndSettle();
    expect(find.text('已关注'), findsOneWidget);
    expect(followCalls.last['targetId'], equals('200'));

    // 2. 评论区展示头像首字母、发送时间与折叠展开回复
    expect(find.text('路人甲'), findsOneWidget);
    expect(find.text('5分钟前'), findsOneWidget);
    expect(find.text('展开 1 条回复'), findsOneWidget);

    await tester.tap(find.text('展开 1 条回复'));
    await tester.pumpAndSettle();
    expect(find.textContaining('已修复短口令失效问题'), findsOneWidget);
    expect(find.text('收起回复'), findsOneWidget);

    await tester.tap(find.text('收起回复'));
    await tester.pumpAndSettle();
    expect(find.textContaining('已修复短口令失效问题'), findsNothing);

    // 3. 点击评论回复，发送携带 parentId 的评论
    await tester.tap(find.text('回复').first);
    await tester.pump();
    expect(find.text('正在回复 @路人甲'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '感谢分享，已亲测可用');
    await tester.tap(find.text('发送'));
    await tester.pumpAndSettle();
    expect(postedBodies.last['parentId'], equals(1));
    expect(postedBodies.last['content'], equals('感谢分享，已亲测可用'));

    // 4. 点击评论者名称打开个人资料主页，展示简介、关注数、TA的公开分享并可关注
    await tester.tap(find.text('路人甲').first);
    await tester.pumpAndSettle();
    expect(find.byType(PlazaAuthorProfileSheet), findsOneWidget);
    expect(find.text('专注有声书规则测试'), findsOneWidget);
    expect(find.text('18 粉丝'), findsOneWidget);
    expect(find.text('4 关注'), findsOneWidget);
    expect(find.text('路人甲分享的有声站'), findsOneWidget);

    await tester.tap(find.text('关注'));
    await tester.pumpAndSettle();
    expect(followCalls.last['targetId'], equals('300'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('支持评论与回复游标分页加载、作者资料关注状态回流详情页、本人主页隐藏关注', (tester) async {
    CloudAuthService.instance.setSessionForTesting(
      token: buildJwt('100', 'viewer_user'),
      userId: '100',
      username: 'viewer_user',
      loggedIn: true,
    );

    final dio = CloudAuthService.instance.dio;
    dio.interceptors.clear();
    dio.interceptors.add(InterceptorsWrapper(
      onRequest: (options, handler) {
        final path = options.uri.path;
        final qp = options.uri.queryParameters;
        if (options.method == 'GET' && path == '/api/v1/social/comments') {
          if (qp['rootId'] == '10') {
            final isPage2 = qp['cursorId'] == '101';
            handler.resolve(Response(
              requestOptions: options,
              statusCode: 200,
              data: {
                'code': '200',
                'data': {
                  'list': [
                    if (!isPage2)
                      {
                        'id': 101,
                        'authorUserId': 301,
                        'authorUsername': '回复者一',
                        'rootId': 10,
                        'parentId': 10,
                        'content': '第一页回复',
                        'replyCount': 0,
                        'createTime': DateTime.now().toIso8601String(),
                      }
                    else
                      {
                        'id': 102,
                        'authorUserId': 302,
                        'authorUsername': '回复者二',
                        'rootId': 10,
                        'parentId': 10,
                        'content': '第二页回复',
                        'replyCount': 0,
                        'createTime': DateTime.now().toIso8601String(),
                      },
                  ],
                  'nextCursorId': isPage2 ? null : '101',
                  'total': 4,
                },
              },
            ));
            return;
          }
          final isPage2 = qp['cursorId'] == '10';
          handler.resolve(Response(
            requestOptions: options,
            statusCode: 200,
            data: {
              'code': '200',
              'data': {
                'list': [
                  if (!isPage2)
                    {
                      'id': 10,
                      'authorUserId': 300,
                      'authorUsername': '评论者A',
                      'content': '首屏评论',
                      'replyCount': 2,
                      'createTime': DateTime.now().toIso8601String(),
                    }
                  else
                    {
                      'id': 5,
                      'authorUserId': 100,
                      'authorUsername': 'viewer_user',
                      'content': '分页追加评论',
                      'replyCount': 0,
                      'createTime': DateTime.now().toIso8601String(),
                    },
                ],
                'nextCursorId': isPage2 ? null : '10',
                'total': 4,
              },
            },
          ));
          return;
        }
        if (options.method == 'GET' && path == '/api/v1/market/cloud-shares/plaza/authors/200') {
          handler.resolve(Response(
            requestOptions: options,
            statusCode: 200,
            data: {
              'code': '200',
              'data': {
                'authorUserId': 200,
                'authorUsername': '作者小红',
                'followerCount': 3,
                'followingCount': 1,
                'followedByMe': false,
                'totalLikes': 5,
                'rules': [],
              },
            },
          ));
          return;
        }
        if (options.method == 'GET' && path == '/api/v1/market/cloud-shares/plaza/authors/100') {
          handler.resolve(Response(
            requestOptions: options,
            statusCode: 200,
            data: {
              'code': '200',
              'data': {
                'authorUserId': 100,
                'authorUsername': 'viewer_user',
                'followerCount': 9,
                'followingCount': 2,
                'followedByMe': false,
                'totalLikes': 12,
                'rules': [],
              },
            },
          ));
          return;
        }
        if (options.method == 'POST' && path == '/api/v1/social/relations/follow') {
          handler.resolve(Response(requestOptions: options, statusCode: 200, data: {'code': '200', 'data': null}));
          return;
        }
        handler.resolve(Response(requestOptions: options, statusCode: 200, data: {'code': '200', 'data': {}}));
      },
    ));

    const card = PlazaRuleCard(
      id: 77,
      ownerUserId: 200,
      ownerUsername: '作者小红',
      visibility: 'PUBLIC',
      fileType: 'SHORT_TOKEN',
      category: 'audio',
      title: '书音FM听书',
      summary: '海阔视界规则短口令',
      activeShareCode: 'ABCD1234',
      shareUri: 'dccloud://ABCD1234',
      authorPrice: 0,
      totalInkCost: 1,
      downloadCount: 5,
      likeCount: 1,
      commentCount: 4,
      followerCount: 3,
      likedByMe: false,
      followedByMe: false,
      unlockedByMe: false,
      ownedByMe: false,
      staleWarning: false,
      staleDays: 0,
    );

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PlazaRuleDetailSheet(card: card, onChanged: () {}),
      ),
    ));
    await tester.pumpAndSettle();

    // 评论总数展示 4 而不是仅首屏数量
    expect(find.text('评论 (4)'), findsOneWidget);
    expect(find.text('首屏评论'), findsOneWidget);
    expect(find.text('加载更多评论'), findsOneWidget);

    await tester.tap(find.text('加载更多评论'));
    await tester.pumpAndSettle();
    expect(find.text('分页追加评论'), findsOneWidget);
    expect(find.text('加载更多评论'), findsNothing);

    // 折叠回复支持加载更多回复
    expect(find.text('展开 2 条回复'), findsOneWidget);
    await tester.tap(find.text('展开 2 条回复'));
    await tester.pumpAndSettle();
    expect(find.text('第一页回复'), findsOneWidget);
    expect(find.text('加载更多回复'), findsOneWidget);

    await tester.tap(find.text('加载更多回复'));
    await tester.pumpAndSettle();
    expect(find.text('第二页回复'), findsOneWidget);
    expect(find.text('加载更多回复'), findsNothing);

    // 点自己头像进入主页应隐藏关注按钮
    await tester.tap(find.text('viewer_user').first);
    await tester.pumpAndSettle();
    expect(find.byType(PlazaAuthorProfileSheet), findsOneWidget);
    expect(find.text('关注'), findsNothing);
    Navigator.of(tester.element(find.byType(PlazaAuthorProfileSheet))).pop();
    await tester.pumpAndSettle();

    // 点作者小红进入主页并关注，关闭后详情页顶部立即同步为已关注与 4 粉丝
    await tester.tap(find.textContaining('作者小红').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('关注'));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byType(PlazaAuthorProfileSheet))).pop();
    await tester.pumpAndSettle();

    expect(find.text('已关注'), findsOneWidget);
    expect(find.text('作者小红 · 4 粉丝'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
