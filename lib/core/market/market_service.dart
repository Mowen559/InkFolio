import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../database/app_database.dart';
import '../../domain/models/rule.dart';

/// 市场规则条目实体
class MarketRuleItem {
  final String id;
  final String title;
  final String author;
  final String version;
  final String category;
  final String description;
  final String icon;
  final String ruleUrl;
  final String? findRule;
  final String? searchRule;
  final String? pages;

  const MarketRuleItem({
    required this.id,
    required this.title,
    required this.author,
    required this.version,
    required this.category,
    required this.description,
    required this.icon,
    required this.ruleUrl,
    this.findRule,
    this.searchRule,
    this.pages,
  });

  factory MarketRuleItem.fromJson(Map<String, dynamic> json) {
    return MarketRuleItem(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? '未知规则',
      author: json['author']?.toString() ?? '社区开源',
      version: json['version']?.toString() ?? '1.0.0',
      category: json['category']?.toString() ?? '综合',
      description: json['description']?.toString() ?? '海阔视界精选生态规则',
      icon: json['icon']?.toString() ?? '',
      ruleUrl: json['ruleUrl']?.toString() ?? '',
      findRule: json['findRule']?.toString(),
      searchRule: json['searchRule']?.toString(),
      pages: json['pages'] is List ? jsonEncode(json['pages']) : json['pages']?.toString(),
    );
  }

  HikerRule toHikerRule() {
    return HikerRule(
      id: id.isNotEmpty ? id : DateTime.now().millisecondsSinceEpoch.toString(),
      title: title,
      author: author,
      version: version,
      url: ruleUrl.isNotEmpty ? ruleUrl : 'hiker://empty##$title',
      findRule: findRule ?? "js:\$.require('csdown')",
      searchRule: searchRule,
      pages: pages ?? '[]',
    );
  }
}

/// 规则生态市场与订阅中枢服务 (MarketService)
class MarketService {
  static final MarketService instance = MarketService._internal();
  factory MarketService() => instance;
  MarketService._internal();

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 15),
    ),
  );

  /// 预置高品质生态规则精选集
  static final List<MarketRuleItem> defaultPresetRules = [
    const MarketRuleItem(
      id: 'market_csdown',
      title: '模板汇盒',
      author: '发飙涂鸦&',
      version: '2.5.0',
      category: '影视',
      description: '全网高质量影视线路聚合解析，秒级切流，原生支持全画质探测与多路线换源。',
      icon: 'https://img.icons8.com/color/96/movie-projector.png',
      ruleUrl: 'hiker://empty##模板汇盒',
      findRule: "js:\$.require('csdown')",
    ),
    const MarketRuleItem(
      id: 'market_anime',
      title: '次元狂想 (ACG)',
      author: '风铃动漫',
      version: '1.8.2',
      category: '动漫',
      description: '专注新番连载、国创国漫、剧场版超清番剧库，自带弹幕匹配通道与多源备用线路。',
      icon: 'https://img.icons8.com/color/96/anime.png',
      ruleUrl: 'hiker://empty##次元狂想',
      findRule: "js:\$.require('csdown')",
    ),
    const MarketRuleItem(
      id: 'market_audiobook',
      title: '有声听书馆',
      author: '行者有声',
      version: '1.3.0',
      category: '听书',
      description: '畅销评书、玄幻修真、悬疑推理、相声小品有声书库，支持后台定时静音脱网聆听。',
      icon: 'https://img.icons8.com/color/96/audiobook.png',
      ruleUrl: 'hiker://empty##有声听书馆',
      findRule: "js:\$.require('csdown')",
    ),
    const MarketRuleItem(
      id: 'market_live_stream',
      title: '全球超清视界',
      author: '极客视讯',
      version: '3.1.0',
      category: '综合',
      description: '聚合全球自然纪录片、4K 风光实况与科普视讯，硬件加速零卡顿沉浸式视觉盛宴。',
      icon: 'https://img.icons8.com/color/96/planet.png',
      ruleUrl: 'hiker://empty##全球超清视界',
      findRule: "js:\$.require('csdown')",
    ),
    const MarketRuleItem(
      id: 'market_sniffer_tool',
      title: '全景通用嗅探宝',
      author: '云帆安全',
      version: '1.2.0',
      category: '工具',
      description: '集成人机验证过盾门禁与后台无头音视频嗅探，智能解析隐藏 M3U8 蓝光直链。',
      icon: 'https://img.icons8.com/color/96/radar-tool.png',
      ruleUrl: 'hiker://empty##通用嗅探',
      findRule: "js:\$.require('csdown')",
    ),
  ];

  /// 获取市场规则列表 (支持在线源与本地预置混合)
  Future<List<MarketRuleItem>> fetchMarketRules({String? subscriptionUrl}) async {
    final List<MarketRuleItem> result = List.from(defaultPresetRules);

    if (subscriptionUrl != null && subscriptionUrl.trim().isNotEmpty) {
      try {
        final response = await _dio.get(subscriptionUrl);
        if (response.data != null) {
          final data = response.data is String ? jsonDecode(response.data) : response.data;
          if (data is List) {
            for (final item in data) {
              if (item is Map) {
                result.add(MarketRuleItem.fromJson(Map<String, dynamic>.from(item)));
              }
            }
          }
        }
      } catch (e) {
        debugPrint('[MarketService] 拉取远端市场订阅源异常: $e');
      }
    }

    return result;
  }

  /// 检查规则是否已经安装在本地 SQLite
  Future<Map<String, HikerRule>> getInstalledRuleMap() async {
    final installedRules = await AppDatabase.instance.getAllRules();
    final Map<String, HikerRule> map = {};
    for (final r in installedRules) {
      map[r.title] = r;
    }
    return map;
  }

  /// 安装或升级规则至本地 SQLite
  Future<void> installOrUpdateRule(MarketRuleItem item) async {
    final rule = item.toHikerRule();
    await AppDatabase.instance.insertOrUpdateRule(rule);
  }
}
