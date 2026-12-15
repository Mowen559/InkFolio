import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/config/community_support_links.dart';
import '../../../core/config/sponsor_config_service.dart';
import '../../../core/device/device_profile.dart';
import 'contact_us_tile.dart';
import 'sponsor_qr_slot_card.dart';

typedef SponsorAssetLoader = Future<ByteData?> Function(String assetPath);

/// 赞赏作者页面（支持全屏独立页及负一屏侧边栏内嵌展示，优先渲染云端持久缓存的爱发电二维码，离线/未配置回退内置静态图）
class SponsorAuthorPage extends StatefulWidget {
  final bool embedded;
  final SponsorAssetLoader? assetLoaderOverride;
  final Future<bool> Function(Uri uri)? launcherOverride;

  const SponsorAuthorPage({
    super.key,
    this.embedded = false,
    this.assetLoaderOverride,
    this.launcherOverride,
  });

  @override
  State<SponsorAuthorPage> createState() => _SponsorAuthorPageState();
}

class _SponsorAuthorPageState extends State<SponsorAuthorPage> {
  Future<Uint8List?>? _bundledAfdianFuture;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bundle = DefaultAssetBundle.of(context);
    _bundledAfdianFuture ??= _loadBundledQrBytes(bundle, CommunitySupportLinks.afdianQrAssetPath);
  }

  Future<Uint8List?> _loadBundledQrBytes(AssetBundle bundle, String assetPath) async {
    try {
      final data = widget.assetLoaderOverride != null
          ? await widget.assetLoaderOverride!(assetPath)
          : await bundle.load(assetPath);
      return data?.buffer.asUint8List();
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isTv = DeviceProfile.isTv(context);

    return ValueListenableBuilder<SponsorConfigSnapshot>(
      valueListenable: SponsorConfigService.instance.configNotifier,
      builder: (context, cfg, _) {
        final slot = SponsorSlotSpec(
          cardKey: const ValueKey('sponsor_afdian_slot'),
          title: cfg.title,
          badge: cfg.badge,
          scanHint: cfg.scanHint,
          assetPath: CommunitySupportLinks.afdianQrAssetPath,
          accent: const Color(0xFF946CE6),
          icon: Icons.bolt_rounded,
        );
        final qrFuture = (cfg.hasCloudQr && cfg.qrBytes != null && cfg.qrBytes!.isNotEmpty)
            ? Future<Uint8List?>.value(cfg.qrBytes)
            : _bundledAfdianFuture!;

        final scrollBody = SingleChildScrollView(
          padding: widget.embedded
              ? const EdgeInsets.fromLTRB(10, 10, 10, 16)
              : EdgeInsets.symmetric(
                  horizontal: isTv ? 28 : 16,
                  vertical: isTv ? 22 : 16,
                ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildHeroCard(theme, isDark, isTv, cfg),
              SizedBox(height: widget.embedded ? 12 : (isTv ? 20 : 16)),
              if (cfg.enabled) ...[
                Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: widget.embedded ? double.infinity : 420,
                    ),
                    child: SponsorQrSlotCard(
                      spec: slot,
                      future: qrFuture,
                      embedded: widget.embedded,
                    ),
                  ),
                ),
                if (cfg.homepageUrl.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Center(
                    child: FilledButton.tonalIcon(
                      key: const ValueKey('sponsor_open_homepage_btn'),
                      onPressed: () => CommunitySupportLinks.openExternalLink(
                        context,
                        url: cfg.homepageUrl,
                        label: cfg.badge,
                        launcherOverride: widget.launcherOverride,
                      ),
                      icon: const Icon(Icons.open_in_new_rounded, size: 16),
                      label: Text('前往${cfg.badge}主页'),
                    ),
                  ),
                ],
              ] else
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest.withOpacity(0.35),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '云端已暂时关闭赞赏入口展示',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12.5, color: theme.hintColor),
                  ),
                ),
              SizedBox(height: widget.embedded ? 12 : (isTv ? 20 : 16)),
              CommunityLinksBanner(launcherOverride: widget.launcherOverride),
              const SizedBox(height: 10),
              Text(
                '赞赏完全自愿，不解锁任何付费特权。DeepCloud 将持续保持开源免费与纯白盒中立沙箱定位。',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: isTv ? 13 : 11,
                  color: theme.colorScheme.onSurface.withAlpha(135),
                ),
              ),
            ],
          ),
        );

        if (widget.embedded) {
          return Column(
            children: [
              _buildEmbeddedHeader(theme, isDark),
              Container(
                height: 1,
                color: isDark
                    ? Colors.white.withOpacity(0.06)
                    : Colors.black.withOpacity(0.04),
              ),
              Expanded(child: scrollBody),
            ],
          );
        }

        return Scaffold(
          appBar: AppBar(
            title: Text(
              '赞赏作者',
              style: TextStyle(
                fontSize: isTv ? 20 : 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            centerTitle: false,
            actions: [
              IconButton(
                tooltip: '同步云端赞赏配置',
                icon: const Icon(Icons.refresh_rounded),
                onPressed: () => SponsorConfigService.instance.syncFromCloud(),
              ),
            ],
          ),
          body: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: scrollBody,
            ),
          ),
        );
      },
    );
  }

  Widget _buildEmbeddedHeader(ThemeData theme, bool isDark) {
    const accent = Color(0xFF946CE6);
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 8, 6),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: accent.withAlpha(isDark ? 50 : 25),
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Icon(
              Icons.volunteer_activism_outlined,
              color: accent,
              size: 16,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  '赞赏作者',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.bold),
                ),
                Text(
                  '通过爱发电支持开源创作',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10,
                    color: theme.colorScheme.onSurface.withAlpha(140),
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: '同步云端赞赏配置',
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.refresh_rounded, size: 16),
            onPressed: () => SponsorConfigService.instance.syncFromCloud(),
          ),
        ],
      ),
    );
  }

  Widget _buildHeroCard(ThemeData theme, bool isDark, bool isTv, SponsorConfigSnapshot cfg) {
    const accent = Color(0xFF946CE6);
    final compact = widget.embedded;
    return Container(
      padding: EdgeInsets.all(compact ? 11 : (isTv ? 20 : 16)),
      decoration: BoxDecoration(
        color: accent.withAlpha(isDark ? 30 : 16),
        borderRadius: BorderRadius.circular(compact ? 12 : 16),
        border: Border.all(color: accent.withAlpha(isDark ? 80 : 50)),
      ),
      child: Row(
        children: [
          if (!compact) ...[
            Container(
              padding: EdgeInsets.all(isTv ? 12 : 10),
              decoration: BoxDecoration(
                color: accent.withAlpha(isDark ? 55 : 28),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                Icons.volunteer_activism_rounded,
                color: accent,
                size: isTv ? 28 : 24,
              ),
            ),
            const SizedBox(width: 14),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '感谢支持 DeepCloud 开源开发',
                  style: TextStyle(
                    fontSize: compact ? 13 : (isTv ? 18 : 15.5),
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  cfg.subtitle,
                  style: TextStyle(
                    fontSize: compact ? 11 : (isTv ? 13.5 : 12.5),
                    height: 1.4,
                    color: theme.colorScheme.onSurface.withAlpha(175),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
