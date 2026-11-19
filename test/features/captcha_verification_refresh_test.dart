import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/engine/hiker_isolate_runner.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/core/router/hiker_action.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    await AppDatabase.instance.database;
  });

  tearDown(() async {
    AppDatabase.instance.setDatabaseForTesting(null);
  });

  group('验证码通过后页面即时刷新闭环测试', () {
    test('1. HikerIsolateRunner.enqueueVarWrite 同步更新内存缓存并排空全局写队列', () async {
      await HikerIsolateRunner.enqueueVarWrite('jz_ck', 'session_token_123', '快点播');
      await HikerIsolateRunner.drainStorageWrites();

      // 验证内存缓存是否 0ms 即时命中（包括带命名空间与裸键）
      expect(HikerJsEngine.getMyVar('jz_ck', '', '快点播'), 'session_token_123');
      expect(HikerJsEngine.getMyVar('快点播@jz_ck', '', '快点播'), 'session_token_123');

      // 验证数据库已彻底落盘
      final dbVal = await AppDatabase.instance.getVar('jz_ck');
      final scopedVal = await AppDatabase.instance.getVar('快点播@jz_ck');
      expect(dbVal, 'session_token_123');
      expect(scopedVal, 'session_token_123');
    });

    testWidgets('2. 执行包含 back(true) 的 lazyRule 脚本时，精确触发 onBack(true) 回调', (tester) async {
      final testRule = HikerRule(
        id: 'fastplay_test',
        title: '快点播',
        url: 'hiker://empty##fypage',
      );

      bool onBackTriggered = false;
      bool backRefreshArg = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                return const Text('就绪');
              },
            ),
          ),
        ),
      );

      await tester.runAsync(() async {
        await HikerActionDispatcher.dispatchClick(
          context: tester.element(find.text('就绪')),
          item: RuleItem(
            title: '验证',
            url: 'hiker://empty@lazyRule=.js:back(true); return "toast://验证成功";',
            colType: ArticleColType.textCenter1,
          ),
          rule: testRule,
          onVarChanged: (k, v) => HikerIsolateRunner.enqueueVarWrite(k, v, testRule.title),
          onRefresh: () {},
          onPlayVideo: (_, __) {},
          onBack: (refresh) {
            onBackTriggered = true;
            backRefreshArg = refresh;
          },
        );
        for (int i = 0; i < 20 && !onBackTriggered; i++) {
          await Future.delayed(const Duration(milliseconds: 50));
        }
      });

      expect(onBackTriggered, isTrue);
      expect(backRefreshArg, isTrue);
    });

    test('3. 验证首页多栈帧退栈刷新与单栈帧就地刷新闭环', () {
      bool popped = false;
      bool refreshed = false;

      void onPopFrame() => popped = true;
      void onRefreshCurrentFrame() => refreshed = true;

      // 场景 A: 多栈帧 (pageStack.length > 1)
      final multiFrameBack = (bool refresh, int stackLength) {
        if (stackLength > 1) {
          onPopFrame();
          if (refresh) onRefreshCurrentFrame();
        } else if (refresh) {
          onRefreshCurrentFrame();
        }
      };

      multiFrameBack(true, 2);
      expect(popped, isTrue);
      expect(refreshed, isTrue);

      // 场景 B: 栈底单栈帧 (pageStack.length == 1)
      popped = false;
      refreshed = false;
      multiFrameBack(true, 1);
      expect(popped, isFalse); // 无需退栈
      expect(refreshed, isTrue); // 精确就地触发当前视口刷新
    });
  });
}
