import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/router/subpage_rule_resolver.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  final parentRule = HikerRule(
    id: '1',
    title: '云盘君.简',
    url: 'hiker://empty',
    pages: jsonEncode([
      {'path': 'sou', 'name': '搜索', 'rule': 'var d = [];'},
    ]),
  );

  final quarkRule = HikerRule(
    id: '2',
    title: 'Quark.简',
    url: 'hiker://empty',
    pages: jsonEncode([
      {'path': 'quarkList', 'name': '夸克列表', 'rule': 'var d = [];'},
    ]),
  );

  test('显式携带 ?rule= 时优先解析目标规则', () async {
    final (resolved, missing) = await SubpageRuleResolver.resolve(
      activeUrl: 'hiker://page/quarkList?rule=Quark.简&realurl=https://pan.quark.cn/s/abc',
      cleanPath: 'quarkList',
      fallbackRule: parentRule,
      findByTitle: (t) async => t == 'Quark.简' ? quarkRule : null,
      loadAllRules: () async => [parentRule, quarkRule],
    );
    expect(missing, isNull);
    expect(resolved.title, 'Quark.简');
  });

  test('未携带 ?rule= 且当前规则无此子页面时自动全局反查提供方规则', () async {
    final (resolved, missing) = await SubpageRuleResolver.resolve(
      activeUrl: 'hiker://page/quarkList?realurl=https://pan.quark.cn/s/abc',
      cleanPath: 'quarkList',
      fallbackRule: parentRule,
      findByTitle: (_) async => null,
      loadAllRules: () async => [parentRule, quarkRule],
    );
    expect(missing, isNull);
    expect(resolved.title, 'Quark.简');
  });

  test('就地刷新不带 ?rule= 时保留当前已激活规则', () async {
    final (resolved, missing) = await SubpageRuleResolver.resolve(
      activeUrl: 'hiker://page/quarkList?pdir_fid=123',
      cleanPath: 'quarkList',
      fallbackRule: quarkRule,
      findByTitle: (_) async => null,
      loadAllRules: () async => throw StateError('当前规则已命中，不应扫描全库'),
    );
    expect(missing, isNull);
    expect(resolved.title, 'Quark.简');
  });

  test('显式指定未安装的跨规则目标时返回缺失提示标识', () async {
    final (resolved, missing) = await SubpageRuleResolver.resolve(
      activeUrl: 'hiker://page/aliList?rule=阿里.简',
      cleanPath: 'aliList',
      fallbackRule: parentRule,
      findByTitle: (_) async => null,
      loadAllRules: () async => [parentRule, quarkRule],
    );
    expect(resolved.title, '云盘君.简');
    expect(missing, '阿里.简');
  });
}
