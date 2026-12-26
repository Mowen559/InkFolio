import 'package:flutter/material.dart';
import '../../../theme/deep_ui_primitives.dart';
import '../../../theme/deep_ui_tokens.dart';
import '../dsl_kit_form_controls.dart';
import '../dsl_kit_nav_layout.dart';

/// 交互与表单组：按钮 / 选择框 / 输入与表单 / 滑块与进度。
class GalleryInteractionSections extends StatefulWidget {
  final String categoryId;
  final DeepUiTokens tokens;

  const GalleryInteractionSections({
    super.key,
    required this.categoryId,
    required this.tokens,
  });

  @override
  State<GalleryInteractionSections> createState() =>
      _GalleryInteractionSectionsState();
}

class _GalleryInteractionSectionsState
    extends State<GalleryInteractionSections> {
  String _radio = 'glass';
  List<String> _checks = ['desktop', 'mobile'];
  bool _switchOn = true;
  num _count = 5;
  double _rate = 4.5;
  double _slider = 0.64;

  static const _qualityOpts = <DslKitOption>[
    (value: 'glass', label: '琉璃磨砂', desc: '柔和折射与发丝高光'),
    (value: 'solid', label: '纯粹实色', desc: '清晰高对比低开销'),
  ];

  static const _platformOpts = <DslKitOption>[
    (value: 'mobile', label: '手机端', desc: ''),
    (value: 'desktop', label: '桌面端', desc: ''),
    (value: 'tv', label: 'TV 大屏', desc: ''),
  ];

  @override
  Widget build(BuildContext context) {
    final t = widget.tokens;
    switch (widget.categoryId) {
      case 'button':
        return Wrap(
          spacing: 10,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            DeepActionButton(label: '立即播放', icon: Icons.play_arrow_rounded, onPressed: () {}),
            DeepActionButton(label: '次要操作', icon: Icons.bookmark_border_rounded, primary: false, onPressed: () {}),
            DeepActionButton(label: '危险操作', icon: Icons.delete_outline_rounded, danger: true, onPressed: () {}),
            const DeepActionButton(label: '加载中', loading: true, onPressed: null),
            TextButton.icon(onPressed: () {}, icon: const Icon(Icons.share_outlined, size: 17), label: const Text('幽灵按钮')),
          ],
        );
      case 'selection':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DslKitRadioGroup(
              options: _qualityOpts,
              value: _radio,
              variant: 'card',
              onChanged: (v, _) => setState(() => _radio = v),
            ),
            const DslKitDivider(label: '多选胶囊 / 开关'),
            Wrap(
              spacing: 14,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                DslKitCheckboxGroup(
                  options: _platformOpts,
                  values: _checks,
                  variant: 'chip',
                  onChanged: (next, _) => setState(() => _checks = next),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('自动跳过片头', style: DeepTypography.caption(t, color: t.textPrimary)),
                    const SizedBox(width: 6),
                    Switch.adaptive(value: _switchOn, onChanged: (v) => setState(() => _switchOn = v)),
                  ],
                ),
              ],
            ),
          ],
        );
      case 'form-input':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              decoration: InputDecoration(
                prefixIcon: Icon(Icons.search_rounded, size: 19, color: t.textMuted),
                hintText: '搜索影片、资源包或组件...',
              ),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 24,
              runSpacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                DslKitInputNumber(
                  value: _count,
                  min: 1,
                  max: 20,
                  onChanged: (next) => setState(() => _count = next),
                ),
                DslKitRate(value: _rate, onChanged: (next) => setState(() => _rate = next)),
              ],
            ),
            const SizedBox(height: 14),
            DslKitTextarea(
              label: '备注说明',
              placeholder: '支持跨端双向状态回传与 TV 焦点高亮...',
              maxLines: 3,
              onChanged: (_) {},
            ),
          ],
        );
      default:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text('音量 / 透明度', style: DeepTypography.caption(t, color: t.textPrimary)),
                const Spacer(),
                Text('${(_slider * 100).round()}%', style: DeepTypography.numeric(t, color: t.accent)),
              ],
            ),
            Slider.adaptive(value: _slider, onChanged: (v) => setState(() => _slider = v)),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(value: _slider, minHeight: 7),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 18,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(width: 28, height: 28, child: CircularProgressIndicator(value: _slider, strokeWidth: 3)),
                SharedStatusPill(label: '缓冲 82%', icon: Icons.speed_rounded, color: t.accent),
                SharedStatusPill(label: '下载中 3/5', icon: Icons.downloading_rounded, color: t.secondaryAccent),
              ],
            ),
          ],
        );
    }
  }
}
