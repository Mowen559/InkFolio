import 'package:flutter/material.dart';
import '../../../core/config/app_settings.dart';
import '../../kernel/player_panel_controller.dart';
import '../../components/tv_focusable_card.dart';

/// 播放器底部播控栏布局排版器与「居中 / 偏左」实时切换控件
///
/// 职责：
/// 1. 统一承载小屏/窄屏/内嵌与大屏/桌面/TV 底栏的「居中」与「偏左」双模式排版；
/// 2. 在「居中」模式下通过左右等宽弹性槽位 + 右侧可滚动兜底，确保暂停/上一集/下一集水平居中的同时不与选集/全屏按钮碰撞溢出；
/// 3. 提供绑定 [AppSettings.instance] 的开关组件供播放器设置浮层复用，修改后底栏即时生效并持久化。
class PlayerBottomControlsLayout {
  const PlayerBottomControlsLayout._();

  /// 判定大屏/桌面/TV 底部控制栏是否应显示「全屏 / 最大化」切换按钮
  static bool shouldShowLargeFullscreenButton({
    required bool isTv,
    required bool embeddedMode,
    required bool isDesktop,
  }) =>
      !isTv || embeddedMode || isDesktop;

  /// 构建支持 TV 遥控器焦点与鼠标点击的全屏/最大化按钮
  static Widget buildTvFullscreenButton({
    required FocusNode focusNode,
    required FocusOnKeyEventCallback onCustomKeyEvent,
    required bool isFullscreen,
    required VoidCallback onToggle,
  }) {
    return TvFocusable(
      focusNode: focusNode,
      onCustomKeyEvent: onCustomKeyEvent,
      borderRadius: BorderRadius.circular(8),
      onTap: onToggle,
      child: Tooltip(
        message: isFullscreen ? '退出全屏 (Esc)' : '全屏 (F)',
        verticalOffset: 24,
        margin: const EdgeInsets.only(right: 8),
        waitDuration: const Duration(milliseconds: 500),
        child: Padding(
          padding: const EdgeInsets.all(5),
          child: Icon(
            isFullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
            color: Colors.white,
            size: 22,
          ),
        ),
      ),
    );
  }

  /// 根据全局偏好或显式覆盖值构建响应式底部播控栏
  static Widget buildRowWithSettings({
    required Widget primaryControls,
    required Widget secondaryActions,
    Widget? leftAccessory,
    double gapBetween = 8.0,
    bool? overrideCentered,
  }) {
    if (overrideCentered != null) {
      return buildAdaptiveRow(
        centered: overrideCentered,
        primaryControls: primaryControls,
        secondaryActions: secondaryActions,
        leftAccessory: leftAccessory,
        gapBetween: gapBetween,
      );
    }
    return ListenableBuilder(
      listenable: AppSettings.instance,
      builder: (_, __) => buildAdaptiveRow(
        centered: AppSettings.instance.centerPlayerBottomControls,
        primaryControls: primaryControls,
        secondaryActions: secondaryActions,
        leftAccessory: leftAccessory,
        gapBetween: gapBetween,
      ),
    );
  }

  /// 构建可切换「偏左」或「居中」对齐的底部播控行
  static Widget buildAdaptiveRow({
    required bool centered,
    required Widget primaryControls,
    required Widget secondaryActions,
    Widget? leftAccessory,
    double gapBetween = 8.0,
  }) {
    if (!centered) {
      return Row(
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              primaryControls,
              if (leftAccessory != null) ...[
                SizedBox(width: gapBetween),
                leftAccessory,
              ],
            ],
          ),
          SizedBox(width: gapBetween),
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                reverse: true,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const PlayerBottomReservedSlotsBar(mediaType: 'video'),
                    secondaryActions,
                  ],
                ),
              ),
            ),
          ),
        ],
      );
    }

    return Row(
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: leftAccessory ?? const SizedBox.shrink(),
          ),
        ),
        Flexible(
          flex: 0,
          child: primaryControls,
        ),
        Expanded(
          child: Align(
            alignment: Alignment.centerRight,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              reverse: true,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const PlayerBottomReservedSlotsBar(mediaType: 'video'),
                  secondaryActions,
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 播放器设置面板内的「暂停 / 上一集 / 下一集按钮居中」切换开关
class PlayerBottomControlsPositionSwitch extends StatelessWidget {
  final bool? valueOverride;
  final ValueChanged<bool>? onChangedOverride;

  const PlayerBottomControlsPositionSwitch({
    super.key,
    this.valueOverride,
    this.onChangedOverride,
  });

  @override
  Widget build(BuildContext context) {
    if (valueOverride != null && onChangedOverride != null) {
      return _buildTile(context, valueOverride!, onChangedOverride!);
    }
    return ListenableBuilder(
      listenable: AppSettings.instance,
      builder: (ctx, _) => _buildTile(
        ctx,
        valueOverride ?? AppSettings.instance.centerPlayerBottomControls,
        onChangedOverride ?? (val) => AppSettings.instance.setCenterPlayerBottomControls(val),
      ),
    );
  }

  Widget _buildTile(BuildContext context, bool centered, ValueChanged<bool> onChanged) {
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      secondary: Icon(
        centered ? Icons.align_horizontal_center_rounded : Icons.align_horizontal_left_rounded,
      ),
      title: const Text(
        '播控按钮居中显示',
        style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
      ),
      subtitle: Text(
        centered ? '当前：居中（暂停、上一集、下一集居中排布）' : '当前：偏左（暂停、上一集、下一集靠左排布）',
        style: const TextStyle(fontSize: 11),
      ),
      value: centered,
      onChanged: onChanged,
    );
  }
}
