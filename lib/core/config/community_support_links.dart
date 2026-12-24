import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../auth/cloud_auth_service.dart';
import '../database/app_database.dart';

/// 联系渠道与外部仓库条目
class CommunityLinkItem {
  final String id;
  final String title;
  final String badge;
  final String description;
  final String url;
  final String iconType;

  const CommunityLinkItem({
    required this.id,
    required this.title,
    required this.badge,
    required this.description,
    required this.url,
    this.iconType = 'website',
  });

  factory CommunityLinkItem.fromJson(Map<String, dynamic> j) => CommunityLinkItem(
        id: (j['linkKey'] ?? j['id'] ?? '').toString(),
        title: (j['title'] ?? '').toString(),
        badge: (j['badge'] ?? '').toString(),
        description: (j['description'] ?? '').toString(),
        url: (j['url'] ?? '').toString(),
        iconType: (j['iconType'] ?? j['linkKey'] ?? 'website').toString(),
      );

  Map<String, dynamic> toJson() => {
        'linkKey': id,
        'title': title,
        'badge': badge,
        'description': description,
        'url': url,
        'iconType': iconType,
      };
}

/// 社区联系与赞赏支持配置中心（默认内置初始地址，并支持从云端管理端动态同步更新）
class CommunitySupportLinks {
  CommunitySupportLinks._();

  static const String _cacheKey = '__cloud_contact_links_cache_v1__';

  static const String qqChannelName = 'deepcloud';
  static const String qqChannelTitle = '腾讯频道【$qqChannelName】';
  static const String qqChannelUrl = 'https://pd.qq.com/s/w127pjkh';
  static const String qqChannelInviteText = '点击链接加入$qqChannelTitle：$qqChannelUrl';
  static const String desktopReleasesUrl = 'https://github.com/Mowen559/deepcloud-releases';
  static const String seacloudRepoUrl = 'https://github.com/Mowen559/seacloud';
  static const String telegramUrl = 'https://t.me/+JwRkkE8riB0zNTVl';
  static const String telegramTitle = 'TG';

  /// 赞赏作者付款码与发电主页配置常量
  static const String afdianQrAssetPath = 'assets/images/sponsor_afdian_qr.png';
  static const String alipayQrAssetPath = afdianQrAssetPath;
  static const String wechatQrAssetPath = 'assets/images/sponsor_wechat_qr.jpg';

  static const List<CommunityLinkItem> defaultContactLinks = [
    CommunityLinkItem(
      id: 'qq_channel',
      title: 'QQ',
      badge: '频道',
      description: '点击跳转 QQ 频道',
      url: qqChannelUrl,
      iconType: 'qq_channel',
    ),
    CommunityLinkItem(
      id: 'desktop_releases',
      title: '仓库1',
      badge: 'GitHub',
      description: '点击跳转仓库 1',
      url: desktopReleasesUrl,
      iconType: 'desktop_releases',
    ),
    CommunityLinkItem(
      id: 'seacloud_repo',
      title: '仓库2',
      badge: 'GitHub',
      description: '点击跳转仓库 2',
      url: seacloudRepoUrl,
      iconType: 'seacloud_repo',
    ),
    CommunityLinkItem(
      id: 'telegram',
      title: telegramTitle,
      badge: 'Telegram',
      description: '点击跳转 TG',
      url: telegramUrl,
      iconType: 'telegram',
    ),
  ];

  /// 统一生成不含长链接/仓库全路径的极简展示文案（兼容旧云端缓存记录）
  static String compactLabelFor(CommunityLinkItem item) {
    final key = (item.iconType.isNotEmpty ? item.iconType : item.id).toLowerCase();
    final id = item.id.toLowerCase();
    if (id == 'qq_channel' || key == 'qq_channel' || key == 'qq') {
      return item.title == qqChannelTitle ? 'QQ' : item.title;
    }
    if (id == 'desktop_releases' || key == 'desktop_releases') {
      return '仓库1';
    }
    if (id == 'seacloud_repo' || key == 'seacloud_repo') {
      return '仓库2';
    }
    if (id == 'telegram' || key == 'telegram' || key == 'tg') {
      return 'TG';
    }
    final clean = item.title.replaceAll(RegExp(r'https?://\S+'), '').trim();
    return clean.isEmpty ? '链接' : clean;
  }

  static final ValueNotifier<List<CommunityLinkItem>> contactLinksNotifier =
      ValueNotifier<List<CommunityLinkItem>>(defaultContactLinks);

  static List<CommunityLinkItem> get contactLinks => contactLinksNotifier.value;

  static String get primaryContactSummary => contactLinks.isEmpty
      ? 'QQ · 仓库1 · 仓库2 · TG'
      : contactLinks.map(compactLabelFor).join(' · ');

  static bool isSafeExternalUrl(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || uri.host.trim().isEmpty) return false;
    final scheme = uri.scheme.toLowerCase();
    return scheme == 'http' || scheme == 'https';
  }

  static Future<void> hydrateLocalCache() async {
    try {
      final raw = await AppDatabase.instance.getVar(_cacheKey);
      if (raw == null || raw.trim().isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        final parsed = _parseList(decoded);
        if (parsed.isNotEmpty) contactLinksNotifier.value = parsed;
      }
    } catch (_) {}
  }

  static Future<List<CommunityLinkItem>> syncFromCloud({bool persistCache = true}) async {
    try {
      final base = CloudAuthService.instance.serverBaseUrl;
      final resp = await CloudAuthService.instance.dio.get('$base/api/v1/system/public/contact-links');
      final body = resp.data;
      final dynamic rawData = body is Map ? body['data'] : body;
      if (rawData is List) {
        final parsed = _parseList(rawData);
        contactLinksNotifier.value = parsed;
        if (persistCache) {
          try {
            await AppDatabase.instance.putVar(_cacheKey, jsonEncode(parsed.map((e) => e.toJson()).toList()));
          } catch (_) {}
        }
        return parsed;
      }
    } catch (e) {
      debugPrint('[CommunitySupportLinks] syncFromCloud fallback: $e');
    }
    return contactLinksNotifier.value;
  }

  static List<CommunityLinkItem> _parseList(List rawList) {
    final out = <CommunityLinkItem>[];
    for (final entry in rawList) {
      if (entry is! Map) continue;
      final item = CommunityLinkItem.fromJson(Map<String, dynamic>.from(entry));
      if (item.title.trim().isNotEmpty && isSafeExternalUrl(item.url)) {
        out.add(item);
      }
    }
    return out;
  }

  @visibleForTesting
  static void setContactLinksForTesting(List<CommunityLinkItem> items) {
    contactLinksNotifier.value = List<CommunityLinkItem>.unmodifiable(items);
  }

  @visibleForTesting
  static void resetForTesting() {
    contactLinksNotifier.value = defaultContactLinks;
  }

  static CommunityLinkItem? _primaryQqItem() {
    for (final item in contactLinks) {
      if (item.id == 'qq_channel' || item.iconType == 'qq_channel') return item;
    }
    return contactLinks.isNotEmpty ? contactLinks.first : null;
  }

  /// 跳转指定社区或仓库外链，外部拉起失败时自动复制链接兜底
  static Future<bool> openExternalLink(
    BuildContext context, {
    required String url,
    required String label,
    Future<bool> Function(Uri uri)? launcherOverride,
  }) async {
    if (!isSafeExternalUrl(url)) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('无效或不安全的外部链接'), behavior: SnackBarBehavior.floating),
        );
      }
      return false;
    }
    final uri = Uri.parse(url.trim());
    var launched = false;
    try {
      launched = launcherOverride != null
          ? await launcherOverride(uri)
          : await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      launched = false;
    }

    if (!launched) {
      await Clipboard.setData(ClipboardData(text: url));
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('无法直接打开$label，已复制链接：$url'),
            duration: const Duration(seconds: 3),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
    return launched;
  }

  static Future<void> copyLink(BuildContext context, {required String url, required String label}) async {
    await Clipboard.setData(ClipboardData(text: url));
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('已复制$label链接：$url'),
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  static Future<bool> openQqChannel(
    BuildContext context, {
    Future<bool> Function(Uri uri)? launcherOverride,
  }) {
    final primary = _primaryQqItem();
    return openExternalLink(
      context,
      url: primary?.url ?? qqChannelUrl,
      label: primary?.title ?? qqChannelTitle,
      launcherOverride: launcherOverride,
    );
  }

  static Future<void> copyQqChannelLink(BuildContext context) {
    final primary = _primaryQqItem();
    return copyLink(
      context,
      url: primary?.url ?? qqChannelUrl,
      label: primary?.badge.isNotEmpty == true ? primary!.badge : '腾讯频道',
    );
  }
}
