import 'package:flutter/material.dart';
import '../../theme/deep_ui_tokens.dart';
import 'dsl_kit_archetype_scope.dart';
import 'dsl_kit_data_feedback.dart';
import 'dsl_kit_form_controls.dart';
import 'dsl_kit_nav_layout.dart';
import 'dsl_kit_oss_showcase.dart';

/// Flutter 原生通用 DSL 组件库内置交互画廊页（完全隔离宿主主题，切换四套风格家族实时对比）。
class DslKitGalleryPage extends StatefulWidget {
  const DslKitGalleryPage({super.key});

  @override
  State<DslKitGalleryPage> createState() => _DslKitGalleryPageState();
}

class _DslKitGalleryPageState extends State<DslKitGalleryPage> {
  String _archetype = 'glass';
  String _radio = 'glass';
  List<String> _checks = ['tv', 'mobile'];
  num _count = 5;
  double _rate = 4.5;
  int _step = 1;

  static const _qualityOpts = <DslKitOption>[
    (value: 'glass', label: '琉璃磨砂', desc: '柔和折射与发丝高光'),
    (value: 'solid', label: '纯粹实色', desc: '清晰高对比低开销'),
    (value: 'paper', label: '宣纸留白', desc: '无投影极简东方风'),
  ];

  static const _platformOpts = <DslKitOption>[
    (value: 'mobile', label: '手机端', desc: ''),
    (value: 'desktop', label: '桌面端', desc: ''),
    (value: 'tv', label: 'TV 大屏', desc: ''),
  ];

  @override
  Widget build(BuildContext context) {
    final (_, tokens, _) = DslKitArchetypeScope.resolve(_archetype);

    return DslKitArchetypeScope(
      archetype: _archetype,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: const Text('Flutter 通用 DSL 组件库'),
          backgroundColor: tokens.surface,
          foregroundColor: tokens.textPrimary,
          elevation: 0,
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 40),
          children: [
            _archetypeSwitcher(tokens),
            const SizedBox(height: 18),
            _section(tokens, '已装包开源组件库 · 原厂实时渲染', const DslKitOssShowcase()),
            _section(
              tokens,
              'Form · 表单交互族',
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DslKitRadioGroup(
                    options: _qualityOpts,
                    value: _radio,
                    variant: 'card',
                    onChanged: (v, _) => setState(() => _radio = v),
                  ),
                  const DslKitDivider(label: '多选 / 胶囊'),
                  DslKitCheckboxGroup(
                    options: _platformOpts,
                    values: _checks,
                    variant: 'chip',
                    onChanged: (next, _) => setState(() => _checks = next),
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 24,
                    runSpacing: 14,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      DslKitInputNumber(
                        value: _count,
                        min: 1,
                        max: 20,
                        onChanged: (next) => setState(() => _count = next),
                      ),
                      DslKitRate(
                        value: _rate,
                        onChanged: (next) => setState(() => _rate = next),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  DslKitTextarea(
                    label: '备注说明',
                    placeholder: '支持跨端双向状态回传与 TV 焦点高亮...',
                    maxLines: 3,
                    onChanged: (_) {},
                  ),
                ],
              ),
            ),
            _section(
              tokens,
              'Feedback & Data · 反馈与展示族',
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const DslKitAlert(
                    title: '纯原生渲染 · 零 HTML 依赖',
                    description: '所有组件均消费 DeepUiTokens，无缝适配手机、桌面与 TV 遥控器。',
                    tone: 'info',
                    closable: true,
                  ),
                  const SizedBox(height: 10),
                  const DslKitAlert(
                    title: '资源校验通过',
                    tone: 'success',
                  ),
                  const SizedBox(height: 16),
                  const Wrap(
                    spacing: 14,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      DslKitAvatar(name: 'Deep', size: 'sm'),
                      DslKitAvatar(name: 'Cloud', size: 'md', online: true),
                      DslKitAvatar(name: 'TV', size: 'lg', rounded: true),
                    ],
                  ),
                  const DslKitDivider(label: '加载骨架屏'),
                  const DslKitSkeleton(variant: 'poster-grid', count: 4),
                  const SizedBox(height: 12),
                  DslKitEmpty(
                    title: '当前分类暂无条目',
                    description: '可尝试切换筛选条件或稍后刷新。',
                    actionLabel: '重新加载',
                    onAction: () {},
                  ),
                ],
              ),
            ),
            _section(
              tokens,
              'Navigation · 导航与容器族',
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DslKitBreadcrumb(
                    items: const [
                      (label: '首页', value: 'home'),
                      (label: '组件库', value: 'kit'),
                      (label: '导航容器', value: 'nav'),
                    ],
                    onTap: (_, __) {},
                  ),
                  const SizedBox(height: 18),
                  DslKitSteps(
                    activeIndex: _step,
                    steps: const [
                      (title: '选择风格', desc: 'Token 预设'),
                      (title: '编排布局', desc: 'DSL JSON'),
                      (title: '真机预览', desc: '全端一致'),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () => setState(() => _step = (_step + 1) % 3),
                      child: const Text('切换下一步'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  DslKitCollapse(
                    title: '折叠面板（Collapse）',
                    subtitle: '点击平滑展开 / 收起任意 DSL 子节点',
                    defaultExpanded: true,
                    child: Text(
                      '支持嵌套任意表单、列表、提示与多媒体卡片，全部跟肤联动。',
                      style: TextStyle(fontSize: 13, color: tokens.textSecondary, height: 1.45),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _archetypeSwitcher(DeepUiTokens tokens) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final preset in DslKitArchetypeScope.presets)
          ChoiceChip(
            selected: _archetype == preset.id,
            label: Text(preset.label),
            onSelected: (_) => setState(() => _archetype = preset.id),
            selectedColor: tokens.accentSoft,
            labelStyle: TextStyle(
              fontSize: 12.5,
              fontWeight: _archetype == preset.id ? FontWeight.w700 : FontWeight.w500,
              color: _archetype == preset.id ? tokens.accent : tokens.textPrimary,
            ),
            side: BorderSide(
              color: _archetype == preset.id ? tokens.accent : tokens.borderSubtle,
              width: 0.9,
            ),
            backgroundColor: tokens.surface,
          ),
      ],
    );
  }

  Widget _section(DeepUiTokens tokens, String title, Widget child) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 2, bottom: 10),
            child: Text(
              title,
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: tokens.textPrimary),
            ),
          ),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: tokens.surface,
              borderRadius: BorderRadius.circular(tokens.radiusLg),
              border: Border.all(color: tokens.borderSubtle, width: 0.8),
            ),
            child: child,
          ),
        ],
      ),
    );
  }
}
