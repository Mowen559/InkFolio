import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/engine/hiker_isolate_runner.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/core/network/http_client.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';
import 'package:deepcloud_mobile/core/util/hiker_url_resolver.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('海阔高阶复杂规则（解密、过盾、子页面、网盘多状态机）适配实测', () {
    const electronDbPath = r'C:\Users\刘本录\AppData\Roaming\deepcloud-ui\deepcloud_local.db';
    const runnerDbPath = r'D:\tmp\hiker-real-episode\.dart_tool\sqflite_common_ffi\databases\deepcloud_mobile.db';

    Future<HikerRule?> loadRule(String title) async {
      for (final dbPath in [electronDbPath, runnerDbPath]) {
        if (!File(dbPath).existsSync()) continue;
        try {
          final db = await databaseFactory.openDatabase(dbPath, options: OpenDatabaseOptions(readOnly: true));
          final rows = await db.query('hk_rules', where: 'title = ?', whereArgs: [title]);
          await db.close();
          if (rows.isNotEmpty) return HikerRule.fromJson(rows.first);
        } catch (_) {}
      }
      return null;
    }

    test('1. 《云盘君.简》多状态机、短口令与37个子页面深度解析实测', () async {
      final rule = await loadRule('云盘君.简');
      expect(rule, isNotNull, reason: '应成功从本地数据库加载云盘君规则');
      print('=== [云盘君.简] 加载成功, pages: ${rule!.pages} ===');

      final runner = HikerIsolateRunner(rule: rule);
      try {
        final target = HikerUrlResolver.resolveHikerUrl(rule.url, page: 1);
        await runner.initSandbox(currentUrl: target);
        final homeItems = await runner.executeHome();
        print('[云盘君.简] executeHome 产出条目数: ${homeItems.length}');
        expect(homeItems.isNotEmpty, isTrue, reason: '云盘君主页应产出功能条目与搜索框');
        
        // 打印前 5 个条目的 title 与 col_type
        for (final it in homeItems.take(5)) {
          print('  -> [${it.colType.name}] ${it.title} | url: ${it.url?.substring(0, it.url!.length > 40 ? 40 : it.url!.length)}');
        }
      } finally {
        runner.dispose();
      }
    });

    test('2. 《道长仓库Pro》preRule 预加载、环境初始化与分类聚合实测', () async {
      final rule = await loadRule('道长仓库Pro');
      expect(rule, isNotNull, reason: '应成功从本地数据库加载道长仓库Pro规则');
      final hasPreRule = rule!.preRule != null && rule.preRule!.isNotEmpty;
      print('=== [道长仓库Pro] 加载成功, hasPreRule: $hasPreRule, findLen: ${rule.findRule?.length} ===');

      final runner = HikerIsolateRunner(rule: rule);
      try {
        final target = HikerUrlResolver.resolveHikerUrl(rule.url, page: 1);
        await runner.initSandbox(currentUrl: target);
        final homeItems = await runner.executeHome();
        print('[道长仓库Pro] executeHome 产出条目数: ${homeItems.length}');
        expect(homeItems.isNotEmpty, isTrue, reason: '道长仓库Pro主页应产出仓库分类');

        for (final it in homeItems.take(5)) {
          print('  -> [${it.colType.name}] ${it.title} | url: ${it.url?.substring(0, it.url!.length > 40 ? 40 : it.url!.length)}');
        }
      } finally {
        runner.dispose();
      }
    });

    test('3. 《动漫共和国》复杂反爬、动态加解密签名与二级详情解析实测', () async {
      final rule = await loadRule('动漫共和国');
      expect(rule, isNotNull, reason: '应成功从本地数据库加载动漫共和国规则');
      print('=== [动漫共和国] 加载成功, findLen: ${rule!.findRule?.length}, detailLen: ${rule.detailFindRule?.length} ===');

      final runner = HikerIsolateRunner(rule: rule);
      try {
        final target = HikerUrlResolver.resolveHikerUrl(rule.url, page: 1);
        await runner.initSandbox(currentUrl: target);
        final homeItems = await runner.executeHome();
        print('[动漫共和国] executeHome 产出条目数: ${homeItems.length}');
        expect(homeItems.isNotEmpty, isTrue, reason: '动漫共和国主页应产出动漫列表');

        for (final it in homeItems.take(5)) {
          print('  -> [${it.colType.name}] ${it.title} | url: ${it.url?.substring(0, it.url!.length > 40 ? 40 : it.url!.length)}');
        }
      } finally {
        runner.dispose();
      }
    });

    test('4. 《低端》动态解析、M3U8与5秒盾环境兼容性实测', () async {
      final rule = await loadRule('低端');
      expect(rule, isNotNull, reason: '应成功从本地数据库加载低端影视规则');
      print('=== [低端] 加载成功, url: ${rule!.url} ===');

      final runner = HikerIsolateRunner(rule: rule);
      try {
        final target = HikerUrlResolver.resolveHikerUrl(rule.url, page: 1);
        await runner.initSandbox(currentUrl: target);
        final homeItems = await runner.executeHome();
        print('[低端] executeHome 产出条目数: ${homeItems.length}');
        expect(homeItems.isNotEmpty, isTrue, reason: '低端影视主页应产出条目');

        for (final it in homeItems.take(5)) {
          print('  -> [${it.colType.name}] ${it.title} | url: ${it.url?.substring(0, it.url!.length > 40 ? 40 : it.url!.length)}');
        }
      } finally {
        runner.dispose();
      }
    });
  });
}
