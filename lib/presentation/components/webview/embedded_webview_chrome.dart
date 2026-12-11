import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../tv_focusable_card.dart';
import 'embedded_webview_config.dart';

/// 内嵌 WebView 顶部控制栏（零溢出、支持加载停止切换、实时地址复制、Cookie 同步与 UA 切换）
class EmbeddedWebviewToolbar extends StatelessWidget {
  final String pageTitle;
  final String currentUrl;
  final bool isLoading;
  final bool canGoBack;
  final bool canGoForward;
  final bool isDesktopUa;
  final bool hasSyncedCookie;
  final VoidCallback onBack;
  final VoidCallback onForward;
  final VoidCallback onReloadOrStop;
  final VoidCallback onToggleUa;
  final VoidCallback onSyncCookie;

  const EmbeddedWebviewToolbar({
    super.key,
    required this.pageTitle,
    required this.currentUrl,
    required this.isLoading,
    required this.canGoBack,
    required this.canGoForward,
    required this.isDesktopUa,
    required this.hasSyncedCookie,
    required this.onBack,
    required this.onForward,
    required this.onReloadOrStop,
    required this.onToggleUa,
    required this.onSyncCookie,
  });

  String get _hostDisplay {
    final uri = Uri.tryParse(currentUrl);
    if (uri != null && uri.host.isNotEmpty) return uri.host;
    return currentUrl;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: theme.cardColor,
        border: Border(
          bottom: BorderSide(
            color: theme.dividerColor.withOpacity(0.10),
            width: 0.8,
          ),
        ),
      ),
      child: Row(
        children: [
          _navBtn(Icons.arrow_back_ios_rounded, 14, canGoBack ? onBack : null, '后退'),
          _navBtn(Icons.arrow_forward_ios_rounded, 14, canGoForward ? onForward : null, '前进'),
          _navBtn(
            isLoading ? Icons.close_rounded : Icons.refresh_rounded,
            16,
            onReloadOrStop,
            isLoading ? '停止加载' : '刷新页面',
          ),
          const SizedBox(width: 6),
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: () => _copyCurrentUrl(context),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      pageTitle,
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, height: 1.1),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      _hostDisplay,
                      style: TextStyle(fontSize: 10, color: theme.hintColor, height: 1.15),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ),
          ),
          _navBtn(
            Icons.copy_rounded,
            15,
            () => _copyCurrentUrl(context),
            '复制当前网址',
            color: theme.hintColor,
          ),
          _navBtn(
            Icons.cookie_outlined,
            15,
            onSyncCookie,
            hasSyncedCookie ? '已同步登录凭证（点击立即再次同步）' : '同步当前页 Cookie 凭证',
            color: hasSyncedCookie ? theme.colorScheme.primary : theme.hintColor,
          ),
          _navBtn(
            isDesktopUa ? Icons.desktop_windows_rounded : Icons.phone_android_rounded,
            16,
            onToggleUa,
            isDesktopUa ? '当前为电脑版 UA（点击切换手机版）' : '当前为手机版 UA（点击切换电脑版）',
            color: isDesktopUa ? theme.colorScheme.primary : theme.hintColor,
          ),
        ],
      ),
    );
  }

  Widget _navBtn(
    IconData icon,
    double size,
    VoidCallback? onPressed,
    String tooltip, {
    Color? color,
  }) {
    final btn = IconButton(
      icon: Icon(icon, size: size, color: color),
      tooltip: tooltip,
      padding: EdgeInsets.zero,
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints(minWidth: 28, minHeight: 28, maxWidth: 30),
      style: IconButton.styleFrom(
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        minimumSize: const Size(28, 28),
        padding: EdgeInsets.zero,
      ),
      onPressed: onPressed,
    );
    if (onPressed == null) return btn;
    return TvFocusable(
      onTap: onPressed,
      borderRadius: BorderRadius.circular(8),
      scaleMultiplier: 1.05,
      child: btn,
    );
  }

  Future<void> _copyCurrentUrl(BuildContext context) async {
    if (currentUrl.trim().isEmpty) return;
    await Clipboard.setData(ClipboardData(text: currentUrl));
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已复制当前页面链接'), duration: Duration(seconds: 2)),
      );
    }
  }
}

/// 浮动多流媒体嗅探感知胶囊（支持直接起播、多源选择底板与复制直链）
class EmbeddedWebviewMediaCapsule extends StatelessWidget {
  final List<String> streams;
  final ValueChanged<String> onPlayStream;
  final VoidCallback onDismiss;

  const EmbeddedWebviewMediaCapsule({
    super.key,
    required this.streams,
    required this.onPlayStream,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    if (streams.isEmpty) return const SizedBox.shrink();
    final best = streams.first;
    final tag = SniffedMediaPool.formatTag(best);
    final label = streams.length > 1
        ? '已嗅探 ${streams.length} 条流 ($tag)'
        : '已嗅探到 $tag 媒体流';

    return Positioned(
      bottom: 14,
      left: 16,
      right: 16,
      child: Center(
        child: Material(
          elevation: 6,
          borderRadius: BorderRadius.circular(30),
          color: Colors.transparent,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFF6366F1), Color(0xFF4F46E5)],
              ),
              borderRadius: BorderRadius.circular(30),
              boxShadow: [
                BoxShadow(
                  color: Colors.indigo.withOpacity(0.35),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.play_circle_filled_rounded, color: Colors.white, size: 20),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 12.5,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 10),
                _pillAction('立即起播', () => onPlayStream(best)),
                if (streams.length > 1) ...[
                  const SizedBox(width: 6),
                  _pillAction('选源', () => _showStreamPicker(context)),
                ],
                const SizedBox(width: 6),
                TvFocusable(
                  onTap: onDismiss,
                  borderRadius: BorderRadius.circular(14),
                  child: const Padding(
                    padding: EdgeInsets.all(2),
                    child: Icon(Icons.close_rounded, color: Colors.white70, size: 18),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _pillAction(String label, VoidCallback onTap) {
    return TvFocusable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      scaleMultiplier: 1.05,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.24),
          borderRadius: BorderRadius.circular(18),
        ),
        child: Text(
          label,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 11.5,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }

  void _showStreamPicker(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetCtx) {
        return SafeArea(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 360),
            child: ListView.separated(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              itemCount: streams.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (_, index) {
                final url = streams[index];
                final tag = SniffedMediaPool.formatTag(url);
                return ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(
                    radius: 16,
                    child: Text(tag, style: const TextStyle(fontSize: 9, fontWeight: FontWeight.bold)),
                  ),
                  title: Text(
                    SniffedMediaPool.shortLabel(url),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    url,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11),
                  ),
                  trailing: IconButton(
                    icon: const Icon(Icons.copy_rounded, size: 16),
                    tooltip: '复制直链',
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: url));
                      if (sheetCtx.mounted) {
                        Navigator.of(sheetCtx).pop();
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('已复制媒体流直链'), duration: Duration(seconds: 2)),
                        );
                      }
                    },
                  ),
                  onTap: () {
                    Navigator.of(sheetCtx).pop();
                    onPlayStream(url);
                  },
                );
              },
            ),
          ),
        );
      },
    );
  }
}

/// 主帧加载错误提示蒙层
class EmbeddedWebviewErrorOverlay extends StatelessWidget {
  final String errorMessage;
  final String failedUrl;
  final VoidCallback onRetry;

  const EmbeddedWebviewErrorOverlay({
    super.key,
    required this.errorMessage,
    required this.failedUrl,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Positioned.fill(
      child: Container(
        color: theme.scaffoldBackgroundColor.withOpacity(0.96),
        padding: const EdgeInsets.all(24),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline_rounded, size: 42, color: Colors.amber),
              const SizedBox(height: 12),
              const Text('网页载入遇到问题', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
              const SizedBox(height: 6),
              Text(
                errorMessage.isNotEmpty ? errorMessage : '网络连接中断或目标站点无响应',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: theme.hintColor),
              ),
              if (failedUrl.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  failedUrl,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: theme.hintColor.withOpacity(0.7)),
                ),
              ],
              const SizedBox(height: 16),
              TvFocusable(
                autoFocus: true,
                onTap: onRetry,
                borderRadius: BorderRadius.circular(24),
                child: FilledButton.icon(
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  label: const Text('重新加载'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 固定高度场景的圆角卡片装饰框（全视口模式支持无边贴合）
class EmbeddedWebviewCardFrame extends StatelessWidget {
  final double height;
  final Widget child;
  final bool flushEdge;

  const EmbeddedWebviewCardFrame({
    super.key,
    required this.height,
    required this.child,
    this.flushEdge = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isWideScreen = !flushEdge && MediaQuery.of(context).size.width >= 600;
    final radius = isWideScreen ? BorderRadius.circular(16) : BorderRadius.zero;
    return Container(
      width: double.infinity,
      height: height,
      margin: flushEdge ? EdgeInsets.zero : const EdgeInsets.symmetric(vertical: 4),
      decoration: flushEdge
          ? null
          : BoxDecoration(
              color: isDark ? const Color(0xFF141416) : theme.cardColor,
              borderRadius: radius,
              border: isWideScreen
                  ? Border.all(
                      color: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06),
                      width: 0.8,
                    )
                  : Border.symmetric(
                      horizontal: BorderSide(
                        color: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06),
                        width: 0.8,
                      ),
                    ),
              boxShadow: isWideScreen
                  ? [
                      BoxShadow(
                        color: Colors.black.withOpacity(isDark ? 0.32 : 0.08),
                        blurRadius: 14,
                        offset: const Offset(0, 4),
                      ),
                    ]
                  : null,
            ),
      child: flushEdge ? child : ClipRRect(borderRadius: radius, child: child),
    );
  }
}
