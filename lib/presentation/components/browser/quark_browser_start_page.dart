import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import '../../../core/kernel/contribution_registry.dart';
import '../../../core/kernel/host_slot_context_hub.dart';
import '../../kernel/slot_carrier_host.dart';
import '../../theme/deep_ui_tokens.dart';
import 'quark_browser_models.dart';

/// 原生高颜值极简新标签页（iTab / 夸克美学 · 随皮肤自适应 · 零内置商业网址 · 秒开不闪退）。
class QuarkBrowserStartPage extends StatefulWidget {
  final List<QuarkEngineOption> engines;
  final QuarkEngineOption? activeEngine;
  final List<QuarkShortcutItem> shortcuts;
  final ValueChanged<QuarkEngineOption> onSelectEngine;
  final ValueChanged<String> onSubmitSearch;
  final ValueChanged<QuarkShortcutItem> onOpenShortcut;
  final VoidCallback onAddShortcut;
  final ValueChanged<QuarkShortcutItem> onDeleteShortcut;
  final bool active;

  const QuarkBrowserStartPage({
    super.key,
    required this.engines,
    required this.activeEngine,
    required this.shortcuts,
    required this.onSelectEngine,
    required this.onSubmitSearch,
    required this.onOpenShortcut,
    required this.onAddShortcut,
    required this.onDeleteShortcut,
    this.active = true,
  });

  @override
  State<QuarkBrowserStartPage> createState() => _QuarkBrowserStartPageState();
}

class _QuarkBrowserStartPageState extends State<QuarkBrowserStartPage> {
  final TextEditingController _ctrl = TextEditingController();
  Timer? _clockTimer;
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    _syncClockTimer();
  }

  @override
  void didUpdateWidget(covariant QuarkBrowserStartPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) _syncClockTimer();
  }

  void _syncClockTimer() {
    if (widget.active) {
      _now = DateTime.now();
      _clockTimer ??= Timer.periodic(const Duration(seconds: 15), (_) {
        if (mounted) setState(() => _now = DateTime.now());
      });
    } else {
      _clockTimer?.cancel();
      _clockTimer = null;
    }
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() {
    final text = _ctrl.text.trim();
    if (text.isEmpty) return;
    widget.onSubmitSearch(text);
    _ctrl.clear();
  }

  String get _timeText {
    final h = _now.hour.toString().padLeft(2, '0');
    final m = _now.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  String get _dateLine {
    const weekdays = ['一', '二', '三', '四', '五', '六', '日'];
    final w = weekdays[(_now.weekday - 1).clamp(0, 6)];
    final greeting = _now.hour < 6
        ? '夜深了'
        : _now.hour < 12
            ? '早安'
            : _now.hour < 18
                ? '下午好'
                : '晚上好';
    return '${_now.month}月${_now.day}日  星期$w  ·  $greeting';
  }

  @override
  Widget build(BuildContext context) {
    final t = DeepUiTokens.of(context);
    final cs = Theme.of(context).colorScheme;
    final isDark = t.brightness == Brightness.dark;
    final isMobile = MediaQuery.sizeOf(context).width < 640;

    return Stack(
      fit: StackFit.expand,
      children: [
        _buildAmbientBackdrop(t, isDark),
        Center(
          child: SingleChildScrollView(
            padding: EdgeInsets.symmetric(
              horizontal: isMobile ? 20 : 40,
              vertical: isMobile ? 24 : 36,
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 660),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _buildClockHeader(t, isDark, isMobile),
                  SizedBox(height: isMobile ? 24 : 30),
                  _buildGlassSearchPill(t, cs, isDark),
                  SizedBox(height: isMobile ? 28 : 34),
                  _buildShortcutDock(t, cs, isDark, isMobile),
                  AnimatedBuilder(
                    animation: ContributionRegistry.instance,
                    builder: (_, __) {
                      final newTabCtx = {'surface': 'browser.newTab', 'host': HostSlotContextHub.instance.buildHostSnapshot()};
                      final slots = ContributionRegistry.instance.extensions.resolveSlot('browser.newTab', evalContext: newTabCtx);
                      if (slots.isEmpty) return const SizedBox.shrink();
                      return Padding(
                        padding: const EdgeInsets.only(top: 20),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final slot in slots)
                              Container(
                                height: 220, margin: const EdgeInsets.only(bottom: 12), clipBehavior: Clip.antiAlias,
                                decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), border: Border.all(color: t.borderSubtle)),
                                child: SlotCarrierHost(descriptor: slot, readOnlyContext: newTabCtx),
                              ),
                          ],
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildAmbientBackdrop(DeepUiTokens t, bool isDark) {
    final glowA = t.accent.withOpacity(isDark ? 0.16 : 0.11);
    final glowB = (isDark ? const Color(0xFF4F46E5) : t.accent).withOpacity(isDark ? 0.10 : 0.06);
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: isDark
                    ? [t.bg.withOpacity(0.92), Color.alphaBlend(t.accent.withOpacity(0.05), t.bg)]
                    : [Colors.white.withOpacity(0.35), t.accentSoft.withOpacity(0.28)],
              ),
            ),
          ),
          Positioned(
            top: -110,
            left: -80,
            child: _softOrb(320, glowA),
          ),
          Positioned(
            right: -90,
            bottom: -120,
            child: _softOrb(360, glowB),
          ),
        ],
      ),
    );
  }

  Widget _softOrb(double size, Color color) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(colors: [color, color.withOpacity(0)]),
        ),
      );

  Widget _buildClockHeader(DeepUiTokens t, bool isDark, bool isMobile) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          _timeText,
          style: TextStyle(
            fontSize: isMobile ? 54 : 68,
            fontWeight: FontWeight.w300,
            letterSpacing: -2.0,
            height: 1.0,
            fontFeatures: const [FontFeature.tabularFigures()],
            color: t.textPrimary.withOpacity(isDark ? 0.96 : 0.88),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          _dateLine,
          style: TextStyle(
            fontSize: isMobile ? 13 : 14,
            fontWeight: FontWeight.w500,
            letterSpacing: 0.6,
            color: t.textSecondary.withOpacity(0.9),
          ),
        ),
      ],
    );
  }

  Widget _buildGlassSearchPill(DeepUiTokens t, ColorScheme cs, bool isDark) {
    final active = widget.activeEngine;
    return ClipRRect(
      borderRadius: BorderRadius.circular(28),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: Container(
          height: 56,
          padding: const EdgeInsets.only(left: 10, right: 6),
          decoration: BoxDecoration(
            color: isDark ? Colors.white.withOpacity(0.09) : Colors.white.withOpacity(0.82),
            borderRadius: BorderRadius.circular(28),
            border: Border.all(
              color: isDark ? Colors.white.withOpacity(0.14) : Colors.white.withOpacity(0.95),
              width: 1.1,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(isDark ? 0.28 : 0.07),
                blurRadius: 24,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth < 90) {
                return Center(
                  child: Icon(Icons.search_rounded, size: 18, color: t.textSecondary),
                );
              }
              final ultraCompact = constraints.maxWidth < 210;
              final hideSubmit = constraints.maxWidth < 130;
              return Row(
                children: [
                  if (widget.engines.isNotEmpty)
                    PopupMenuButton<QuarkEngineOption>(
                      tooltip: '切换引擎',
                      onSelected: widget.onSelectEngine,
                      itemBuilder: (_) => [
                        for (final e in widget.engines)
                          PopupMenuItem(
                            value: e,
                            child: Row(
                              children: [
                                Icon(
                                  e.urlTemplate == active?.urlTemplate
                                      ? Icons.check_rounded
                                      : Icons.search_rounded,
                                  size: 16,
                                  color: e.urlTemplate == active?.urlTemplate ? t.accent : t.textSecondary,
                                ),
                                const SizedBox(width: 8),
                                Flexible(child: Text(e.label, overflow: TextOverflow.ellipsis)),
                              ],
                            ),
                          ),
                      ],
                      child: Container(
                        padding: EdgeInsets.symmetric(
                          horizontal: ultraCompact ? 7 : 12,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: t.accentSoft,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: ultraCompact
                            ? Icon(Icons.search_rounded, size: 16, color: t.accent)
                            : Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  ConstrainedBox(
                                    constraints: const BoxConstraints(maxWidth: 88),
                                    child: Text(
                                      active?.label ?? '搜索',
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: t.accent),
                                    ),
                                  ),
                                  Icon(Icons.expand_more_rounded, size: 15, color: t.accent),
                                ],
                              ),
                      ),
                    )
                  else
                    Padding(
                      padding: EdgeInsets.symmetric(horizontal: ultraCompact ? 6 : 10),
                      child: Icon(Icons.search_rounded, size: 20, color: t.textSecondary),
                    ),
                  SizedBox(width: ultraCompact ? 6 : 10),
                  Expanded(
                    child: TextField(
                      controller: _ctrl,
                      textInputAction: TextInputAction.search,
                      onSubmitted: (_) => _submit(),
                      style: TextStyle(fontSize: 15, color: t.textPrimary),
                      decoration: InputDecoration(
                        hintText: ultraCompact ? '搜索' : '搜索或输入网址',
                        hintStyle: TextStyle(fontSize: 14.5, color: t.textSecondary.withOpacity(0.75)),
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: false,
                        isDense: true,
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                  ),
                  if (!hideSubmit)
                    IconButton(
                      tooltip: '前往',
                      onPressed: _submit,
                      padding: ultraCompact ? EdgeInsets.zero : const EdgeInsets.all(8),
                      constraints: ultraCompact ? const BoxConstraints.tightFor(width: 34, height: 34) : null,
                      icon: Container(
                        width: ultraCompact ? 30 : 36,
                        height: ultraCompact ? 30 : 36,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [cs.primary, cs.primary.withOpacity(0.82)],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(Icons.arrow_forward_rounded, size: ultraCompact ? 16 : 18, color: Colors.white),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildShortcutDock(DeepUiTokens t, ColorScheme cs, bool isDark, bool isMobile) {
    final size = isMobile ? 50.0 : 56.0;
    return Wrap(
      spacing: isMobile ? 16 : 22,
      runSpacing: 18,
      alignment: WrapAlignment.center,
      children: [
        for (final s in widget.shortcuts)
          _buildTile(
            width: isMobile ? 64 : 76,
            size: size,
            label: s.title,
            textColor: t.textPrimary.withOpacity(0.9),
            onTap: () => widget.onOpenShortcut(s),
            onLongPress: s.isUserSaved ? () => widget.onDeleteShortcut(s) : null,
            badge: _SquircleBadge(
              size: size,
              color: s.resolveBadgeColor(cs),
              isDark: isDark,
              child: Text(
                s.monogram,
                style: const TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        _buildTile(
          width: isMobile ? 64 : 76,
          size: size,
          label: '添加',
          textColor: t.textSecondary,
          onTap: widget.onAddShortcut,
          badge: Container(
            width: size,
            height: size,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: isDark ? Colors.white.withOpacity(0.08) : Colors.white.withOpacity(0.62),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: isDark ? Colors.white.withOpacity(0.14) : Colors.black.withOpacity(0.06),
              ),
            ),
            child: Icon(Icons.add_rounded, size: 24, color: t.textSecondary),
          ),
        ),
      ],
    );
  }

  Widget _buildTile({
    required double width,
    required double size,
    required String label,
    required Color textColor,
    required VoidCallback onTap,
    required Widget badge,
    VoidCallback? onLongPress,
  }) {
    return SizedBox(
      width: width,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              badge,
              const SizedBox(height: 7),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: textColor),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SquircleBadge extends StatelessWidget {
  final double size;
  final Color color;
  final bool isDark;
  final Widget child;

  const _SquircleBadge({
    required this.size,
    required this.color,
    required this.isDark,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [color.withOpacity(isDark ? 0.92 : 0.96), color.withOpacity(isDark ? 0.68 : 0.78)],
        ),
        boxShadow: [
          BoxShadow(
            color: color.withOpacity(isDark ? 0.28 : 0.24),
            blurRadius: 12,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: child,
    );
  }
}
