import 'dart:convert';
import 'package:flutter/material.dart';
import '../../../../core/rules/hiker_rule_normalizer.dart';
import '../../../../domain/models/rule.dart';
import 'rule_editor_basic_tab.dart';
import 'rule_editor_scripts_tab.dart';

/// 规则编辑器草稿状态控制器组（承载表单控件、子页面列表、JSON 双向同步与脏状态追踪）
class RuleEditorDraftState {
  late final RuleBasicFormControllers basic;
  late final TextEditingController preRuleCtrl;
  late final TextEditingController findRuleCtrl;
  late final TextEditingController searchFindCtrl;
  late final TextEditingController detailFindCtrl;
  late final TextEditingController sdetailFindCtrl;
  late final TextEditingController jsonCtrl;

  HikerRule baseRule;
  Map<String, dynamic> preservedExtras = {};
  List<HikerSubPageDraft> pages = [];
  late String initialSnapshotJson;

  RuleEditorDraftState(HikerRule? initialRule)
      : baseRule = initialRule ?? HikerRuleNormalizer.createEmptyDraft() {
    preservedExtras = HikerRuleNormalizer.extractSourceExtras(baseRule.sourceJson);
    pages = HikerRuleNormalizer.parsePages(baseRule.pages);
    basic = RuleBasicFormControllers(
      title: baseRule.title,
      author: baseRule.author,
      version: baseRule.version,
      group: _cleanGroup(baseRule.group),
      url: baseRule.url,
      colType: baseRule.colType,
      ua: _cleanUa(baseRule.ua),
      type: baseRule.type ?? '',
      icon: baseRule.icon ?? '',
      titleColor: _extra('titleColor'),
      searchUrl: baseRule.searchUrl ?? '',
      detailColType: _extra('detail_col_type'),
      sdetailColType: _extra('sdetail_col_type'),
      className: baseRule.className ?? '',
      classUrl: baseRule.classUrl ?? '',
      areaName: _extra('area_name'),
      areaUrl: _extra('area_url'),
      yearName: _extra('year_name'),
      yearUrl: _extra('year_url'),
      sortName: _extra('sort_name'),
      sortUrl: _extra('sort_url'),
      lastChapterRule: _extra('last_chapter_rule'),
      proxy: _extra('proxy'),
    );
    preRuleCtrl = TextEditingController(text: baseRule.preRule ?? '');
    findRuleCtrl = TextEditingController(text: baseRule.findRule ?? '');
    searchFindCtrl = TextEditingController(text: baseRule.searchFind ?? '');
    detailFindCtrl = TextEditingController(text: baseRule.detailFindRule ?? '');
    sdetailFindCtrl = TextEditingController(text: baseRule.sdetailFindRule ?? '');
    jsonCtrl = TextEditingController();
    syncJsonFromForm();
    initialSnapshotJson = jsonEncode(
      HikerRuleNormalizer.toEditableJsonMap(buildDraftRule(), includeId: true),
    );
  }

  bool get isEditing => baseRule.id.isNotEmpty;

  String _extra(String key) => preservedExtras[key]?.toString() ?? '';

  static String _cleanGroup(String? raw) =>
      (raw ?? '').trim().isEmpty ? '默认' : raw!.trim();

  static String _cleanUa(String? raw) =>
      (raw ?? '').trim().isEmpty ? 'mobile' : raw!.trim();

  void applyRule(HikerRule rule) {
    baseRule = rule;
    preservedExtras = HikerRuleNormalizer.extractSourceExtras(rule.sourceJson);
    pages = HikerRuleNormalizer.parsePages(rule.pages);
    basic.title.text = rule.title;
    basic.author.text = rule.author;
    basic.version.text = rule.version;
    basic.group.text = _cleanGroup(rule.group);
    basic.url.text = rule.url;
    basic.colType.text = rule.colType;
    basic.ua.text = _cleanUa(rule.ua);
    basic.type.text = rule.type ?? '';
    basic.icon.text = rule.icon ?? '';
    basic.titleColor.text = _extra('titleColor');
    basic.searchUrl.text = rule.searchUrl ?? '';
    basic.detailColType.text = _extra('detail_col_type');
    basic.sdetailColType.text = _extra('sdetail_col_type');
    basic.className.text = rule.className ?? '';
    basic.classUrl.text = rule.classUrl ?? '';
    basic.areaName.text = _extra('area_name');
    basic.areaUrl.text = _extra('area_url');
    basic.yearName.text = _extra('year_name');
    basic.yearUrl.text = _extra('year_url');
    basic.sortName.text = _extra('sort_name');
    basic.sortUrl.text = _extra('sort_url');
    basic.lastChapterRule.text = _extra('last_chapter_rule');
    basic.proxy.text = _extra('proxy');
    preRuleCtrl.text = rule.preRule ?? '';
    findRuleCtrl.text = rule.findRule ?? '';
    searchFindCtrl.text = rule.searchFind ?? '';
    detailFindCtrl.text = rule.detailFindRule ?? '';
    sdetailFindCtrl.text = rule.sdetailFindRule ?? '';
    syncJsonFromForm();
  }

  HikerRule buildDraftRule({bool generateId = false}) {
    final extras = Map<String, dynamic>.from(preservedExtras);
    void putExtra(String key, String value) {
      final clean = value.trim();
      if (clean.isEmpty) {
        extras.remove(key);
      } else {
        extras[key] = clean;
      }
    }

    putExtra('titleColor', basic.titleColor.text);
    putExtra('detail_col_type', basic.detailColType.text);
    putExtra('sdetail_col_type', basic.sdetailColType.text);
    putExtra('area_name', basic.areaName.text);
    putExtra('area_url', basic.areaUrl.text);
    putExtra('year_name', basic.yearName.text);
    putExtra('year_url', basic.yearUrl.text);
    putExtra('sort_name', basic.sortName.text);
    putExtra('sort_url', basic.sortUrl.text);
    putExtra('last_chapter_rule', basic.lastChapterRule.text);
    putExtra('proxy', basic.proxy.text);

    final title = basic.title.text.trim();
    final id = baseRule.id.isNotEmpty
        ? baseRule.id
        : (generateId && title.isNotEmpty ? HikerRule.generateStableId(title) : '');

    return HikerRule(
      id: id,
      title: title,
      author: basic.author.text.trim(),
      version: HikerRuleNormalizer.parseIntVersion(basic.version.text).toString(),
      url: basic.url.text.trim(),
      colType: basic.colType.text.trim().isEmpty ? 'movie_3' : basic.colType.text.trim(),
      type: basic.type.text.trim().isEmpty ? null : basic.type.text.trim(),
      className: basic.className.text.trim().isEmpty ? null : basic.className.text.trim(),
      classUrl: basic.classUrl.text.trim().isEmpty ? null : basic.classUrl.text.trim(),
      findRule: findRuleCtrl.text,
      searchUrl: basic.searchUrl.text.trim().isEmpty ? null : basic.searchUrl.text.trim(),
      searchFind: searchFindCtrl.text.trim().isEmpty ? null : searchFindCtrl.text,
      detailFindRule: detailFindCtrl.text.trim().isEmpty ? null : detailFindCtrl.text,
      sdetailFindRule: sdetailFindCtrl.text.trim().isEmpty ? null : sdetailFindCtrl.text,
      preRule: preRuleCtrl.text.trim().isEmpty ? null : preRuleCtrl.text,
      pages: HikerRuleNormalizer.encodePages(pages),
      icon: basic.icon.text.trim().isEmpty ? null : basic.icon.text.trim(),
      group: _cleanGroup(basic.group.text),
      ua: _cleanUa(basic.ua.text),
      sourceJson: extras.isEmpty ? null : jsonEncode(extras),
    );
  }

  void syncJsonFromForm() {
    final map = HikerRuleNormalizer.toEditableJsonMap(buildDraftRule(), includeId: false);
    jsonCtrl.text = const JsonEncoder.withIndent('  ').convert(map);
  }

  bool applyJsonToForm(String rawJson) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map) return false;
      final normalized = HikerRuleNormalizer.normalizeFromMap(
        Map<String, dynamic>.from(decoded),
        existingId: baseRule.id.isNotEmpty ? baseRule.id : null,
        generateIdIfMissing: false,
      );
      applyRule(normalized.rule);
      return true;
    } catch (_) {
      return false;
    }
  }

  bool computeIsDirty() {
    final nowJson = jsonEncode(
      HikerRuleNormalizer.toEditableJsonMap(buildDraftRule(), includeId: true),
    );
    return nowJson != initialSnapshotJson;
  }

  void markSavedSnapshot(HikerRule saved) {
    baseRule = saved;
    initialSnapshotJson = jsonEncode(
      HikerRuleNormalizer.toEditableJsonMap(saved, includeId: true),
    );
  }

  List<RuleScriptFieldSpec> buildScriptSpecs() => [
        RuleScriptFieldSpec(
          fieldName: 'preRule',
          label: '预处理规则 (preRule)',
          subtitle: '每次初始化沙箱前执行，适合声明公共函数或站点常量',
          controller: preRuleCtrl,
        ),
        RuleScriptFieldSpec(
          fieldName: 'find_rule',
          label: '首页解析规则 (find_rule)',
          subtitle: '解析首页列表与交互组件，完成后调用 setResult(d)',
          controller: findRuleCtrl,
          warnMissingResult: true,
        ),
        RuleScriptFieldSpec(
          fieldName: 'searchFind',
          label: '搜索解析规则 (searchFind)',
          subtitle: '解析搜索结果列表，留空可回退默认检索逻辑',
          controller: searchFindCtrl,
          warnMissingResult: true,
        ),
        RuleScriptFieldSpec(
          fieldName: 'detail_find_rule',
          label: '二级详情规则 (detail_find_rule)',
          subtitle: '点击条目进入详情或选集列表页时执行',
          controller: detailFindCtrl,
          warnMissingResult: true,
        ),
        RuleScriptFieldSpec(
          fieldName: 'sdetail_find_rule',
          label: '搜索二级规则 (sdetail_find_rule)',
          subtitle: '可选：仅搜索结果进入详情时覆盖 detail_find_rule',
          controller: sdetailFindCtrl,
        ),
      ];

  void dispose() {
    basic.dispose();
    preRuleCtrl.dispose();
    findRuleCtrl.dispose();
    searchFindCtrl.dispose();
    detailFindCtrl.dispose();
    sdetailFindCtrl.dispose();
    jsonCtrl.dispose();
  }
}
