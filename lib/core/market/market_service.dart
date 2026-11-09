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
  final String? className;
  final String? classUrl;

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
    this.className,
    this.classUrl,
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
      className: json['className']?.toString() ?? json['class_name']?.toString(),
      classUrl: json['classUrl']?.toString() ?? json['class_url']?.toString(),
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
      searchFind: searchRule,
      pages: pages ?? '[]',
      className: className,
      classUrl: classUrl,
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
      author: '官方精选',
      version: '3.0.0',
      category: '影视',
      description: '全网高质量影视聚合解析，秒级切流，原生支持全画质探测与多路线换源。',
      icon: 'https://img.icons8.com/color/96/movie-projector.png',
      ruleUrl: 'hiker://empty##模板汇盒',
      className: '热播精选&院线大片&国产热剧&欧美经典&动漫新番',
      classUrl: 'hot&movie&tv&us&anime',
      findRule: '''js:
var cate = MY_CATE || 'hot';
var d = [];
if (MY_PAGE === 1) {
  d.push({
    title: '🌟 DeepCloud 移动视界 · 全天候超清流媒体中心',
    desc: '跨平台端云协同 · 支持 4K 蓝光与自适应码率切换',
    pic: 'https://images.unsplash.com/photo-1536440136628-849c177e76a1?w=1200&auto=format&fit=crop',
    url: 'toast://欢迎使用 DeepCloud 移动视界',
    col_type: 'pic_1_card'
  });
}
var items = [
  { title: '流浪地球 2 (4K杜比)', desc: '9.3分 · 院线巨献', pic: 'https://images.unsplash.com/photo-1451187580459-43490279c0fa?w=600&auto=format&fit=crop', url: 'https://v.gsuus.com/play/68e27c08bc50410aa6fe637d40224219.m3u8' },
  { title: '繁花 (双语双轨全集)', desc: '9.2分 · 王家卫导演', pic: 'https://images.unsplash.com/photo-1514565131-fce0801e5785?w=600&auto=format&fit=crop', url: 'https://v.gsuus.com/play/68e27c08bc50410aa6fe637d40224219.m3u8' },
  { title: '沙丘 2 (杜比视界)', desc: '9.0分 · 史诗科幻大片', pic: 'https://images.unsplash.com/photo-1509198397868-475647b2a1e5?w=600&auto=format&fit=crop', url: 'https://v.gsuus.com/play/68e27c08bc50410aa6fe637d40224219.m3u8' },
  { title: '庆余年 第二季', desc: '8.8分 · 范闲京都归来', pic: 'https://images.unsplash.com/photo-1518709268805-4e9042af9f23?w=600&auto=format&fit=crop', url: 'https://v.gsuus.com/play/68e27c08bc50410aa6fe637d40224219.m3u8' },
  { title: '奥本海默 (IMAX 60fps)', desc: '9.1分 · 原子弹之父传记', pic: 'https://images.unsplash.com/photo-1446776811953-b23d57bd21aa?w=600&auto=format&fit=crop', url: 'https://v.gsuus.com/play/68e27c08bc50410aa6fe637d40224219.m3u8' },
  { title: '狂飙 (全39集完整版)', desc: '9.1分 · 高启强与安欣', pic: 'https://images.unsplash.com/photo-1579783900882-c0d3dad7b119?w=600&auto=format&fit=crop', url: 'https://v.gsuus.com/play/68e27c08bc50410aa6fe637d40224219.m3u8' }
];
for (var i = 0; i < items.length; i++) {
  d.push({ title: items[i].title, desc: items[i].desc, pic: items[i].pic, url: items[i].url, col_type: 'movie_3' });
}
setResult(d);
''',
    ),
    const MarketRuleItem(
      id: 'market_anime',
      title: '次元狂想 (ACG)',
      author: '风铃动漫',
      version: '2.0.0',
      category: '动漫',
      description: '专注新番连载、国创国漫、剧场版超清番剧库，自带多源备用线路与超清画质。',
      icon: 'https://img.icons8.com/color/96/anime.png',
      ruleUrl: 'hiker://empty##次元狂想',
      className: '新番热播&热血战斗&治愈日常&科幻机战',
      classUrl: 'latest&action&healing&scifi',
      findRule: '''js:
var d = [];
var animes = [
  { title: '咒术回战 第二季', desc: '9.4分 · 涩谷事变篇全集', pic: 'https://images.unsplash.com/photo-1578632767115-351597cf2477?w=600&auto=format&fit=crop', url: 'https://v.gsuus.com/play/68e27c08bc50410aa6fe637d40224219.m3u8' },
  { title: '葬送的芙莉莲', desc: '9.6分 · 旅途与记忆的诗篇', pic: 'https://images.unsplash.com/photo-1607604276583-eef5d076aa5f?w=600&auto=format&fit=crop', url: 'https://v.gsuus.com/play/68e27c08bc50410aa6fe637d40224219.m3u8' },
  { title: '间谍过家家 剧场版', desc: '8.8分 · 代号白代号行动', pic: 'https://images.unsplash.com/photo-1534447677768-be436bb09401?w=600&auto=format&fit=crop', url: 'https://v.gsuus.com/play/68e27c08bc50410aa6fe637d40224219.m3u8' },
  { title: '鬼灭之刃 柱训练篇', desc: '9.2分 · 极速迎战无限城', pic: 'https://images.unsplash.com/photo-1563089145-599997674d42?w=600&auto=format&fit=crop', url: 'https://v.gsuus.com/play/68e27c08bc50410aa6fe637d40224219.m3u8' },
  { title: '铃芽之旅 (4K HDR)', desc: '9.0分 · 新海诚灾难三部曲', pic: 'https://images.unsplash.com/photo-1518709268805-4e9042af9f23?w=600&auto=format&fit=crop', url: 'https://v.gsuus.com/play/68e27c08bc50410aa6fe637d40224219.m3u8' },
  { title: '进击的巨人 最终季', desc: '9.8分 · 完结篇后篇巨献', pic: 'https://images.unsplash.com/photo-1579783900882-c0d3dad7b119?w=600&auto=format&fit=crop', url: 'https://v.gsuus.com/play/68e27c08bc50410aa6fe637d40224219.m3u8' }
];
for (var i = 0; i < animes.length; i++) {
  d.push({ title: animes[i].title, desc: animes[i].desc, pic: animes[i].pic, url: animes[i].url, col_type: 'movie_3' });
}
setResult(d);
''',
    ),
    const MarketRuleItem(
      id: 'market_audiobook',
      title: '有声听书馆',
      author: '行者有声',
      version: '2.0.0',
      category: '听书',
      description: '畅销评书、玄幻修真、悬疑推理有声书库，原生对接移动音频大舞台，支持脱网播放。',
      icon: 'https://img.icons8.com/color/96/audiobook.png',
      ruleUrl: 'hiker://empty##有声听书馆',
      className: '经典评书&玄幻修真&相声小品&悬疑惊悚',
      classUrl: 'pingshu&xuanhuan&xiangsheng&xuanyi',
      findRule: '''js:
var d = [];
var audios = [
  { title: '三国演义 (单田芳全集)', desc: '经典评书 · 桃园三结义', pic: 'https://images.unsplash.com/photo-1505740420928-5e560c06d30e?w=600&auto=format&fit=crop', url: 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-1.mp3' },
  { title: '凡人修仙传 (有声剧)', desc: '忘语原著 · 韩立修真传奇', pic: 'https://images.unsplash.com/photo-1511671782779-c97d3d27a1d4?w=600&auto=format&fit=crop', url: 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-2.mp3' },
  { title: '郭德纲经典相声合集', desc: '德云社 20 周年珍藏版', pic: 'https://images.unsplash.com/photo-1478737270239-2f02b77fc618?w=600&auto=format&fit=crop', url: 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-3.mp3' },
  { title: '鬼吹灯之精绝古城', desc: '艾宝良演播 · 摸金校尉探险', pic: 'https://images.unsplash.com/photo-1447752875215-b2761acb3c5d?w=600&auto=format&fit=crop', url: 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-4.mp3' }
];
for (var i = 0; i < audios.length; i++) {
  d.push({ title: audios[i].title, desc: audios[i].desc, pic: audios[i].pic, url: audios[i].url, col_type: 'movie_2' });
}
setResult(d);
''',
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
      className: '自然地理&宇宙天文&深海探索',
      classUrl: 'nature&space&ocean',
      findRule: '''js:
var d = [];
var films = [
  { title: '地球脉动 (Planet Earth 4K)', desc: 'BBC 史诗自然纪录片', pic: 'https://images.unsplash.com/photo-1451187580459-43490279c0fa?w=600&auto=format&fit=crop', url: 'https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/BigBuckBunny.mp4' },
  { title: '宇宙时空之旅 (COSMOS)', desc: '探索百亿光年的深邃星系', pic: 'https://images.unsplash.com/photo-1506703719100-a0f3a48c0f86?w=600&auto=format&fit=crop', url: 'https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/ElephantsDream.mp4' },
  { title: '蓝色星球 2 (Blue Planet II)', desc: '深海未解之谜与深渊生命', pic: 'https://images.unsplash.com/photo-1518709268805-4e9042af9f23?w=600&auto=format&fit=crop', url: 'https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/TearsOfSteel.mp4' }
];
for (var i = 0; i < films.length; i++) {
  d.push({ title: films[i].title, desc: films[i].desc, pic: films[i].pic, url: films[i].url, col_type: 'movie_3' });
}
setResult(d);
''',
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
