import 'package:flutter/material.dart';
import '../../../theme/deep_ui_primitives.dart';
import '../../../theme/deep_ui_tokens.dart';
import '../dsl_kit_data_feedback.dart';
import '../dsl_kit_nav_layout.dart';

/// 容器与反馈组：弹窗与抽屉 / 布局与容器 / 反馈与排版。
class GalleryContainerSections {
  GalleryContainerSections._();

  static Widget buildSection(BuildContext context, String categoryId, DeepUiTokens t) {
    switch (categoryId) {
      case 'dialog':
        return Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            DeepActionButton(
              label: '预览确认弹窗',
              icon: Icons.open_in_new_rounded,
              onPressed: () => showDialog<void>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('确认应用主题？'),
                  content: const Text('弹窗、按钮与边框均自动消费当前 DeepUiTokens。'),
                  actions: [
                    TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('取消')),
                    FilledButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('确定')),
                  ],
                ),
              ),
            ),
            DeepActionButton(
              label: '预览底部抽屉',
              icon: Icons.vertical_align_bottom_rounded,
              primary: false,
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                showDragHandle: true,
                builder: (ctx) => Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('跟肤底部抽屉', style: DeepTypography.title(DeepUiTokens.of(ctx))),
                      const SizedBox(height: 8),
                      Text('自带顶部圆角、抓手条与柔和表面层次。', style: DeepTypography.body(DeepUiTokens.of(ctx))),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      case 'layout':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: _layoutBox(t, '主内容区')),
                const SizedBox(width: 10),
                SizedBox(width: 96, child: _layoutBox(t, '侧栏')),
              ],
            ),
            const DslKitDivider(label: '折叠面板'),
            DslKitCollapse(
              title: '折叠面板（Collapse）',
              subtitle: '点击平滑展开 / 收起任意 DSL 子节点',
              defaultExpanded: true,
              child: Text(
                '支持嵌套表单、列表、提示与多媒体卡片，全部跟肤联动。',
                style: DeepTypography.body(t, size: 13),
              ),
            ),
          ],
        );
      default:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('主标题 Display · 22px', style: DeepTypography.display(t, size: 22)),
            const SizedBox(height: 4),
            Text('区块标题 Title · 16px', style: DeepTypography.title(t, size: 16)),
            const SizedBox(height: 4),
            Text('正文 Body · 13.5px，舒适阅读行高与层级对比。', style: DeepTypography.body(t)),
            const SizedBox(height: 4),
            Row(
              children: [
                Text('辅助信息 Caption · ', style: DeepTypography.caption(t)),
                Text('01:24:08 · 9.4', style: DeepTypography.numeric(t, size: 12, color: t.accent)),
              ],
            ),
            const DslKitDivider(label: '提示 / 骨架 / 空态'),
            const DslKitAlert(
              title: '纯原生渲染 · 零 HTML 依赖',
              description: '所有组件消费 DeepUiTokens，无缝适配手机、桌面与 TV。',
              tone: 'info',
              closable: true,
            ),
            const SizedBox(height: 12),
            const Wrap(
              spacing: 14,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                DslKitAvatar(name: 'Deep', size: 'sm'),
                DslKitAvatar(name: 'Cloud', size: 'md', online: true),
                DslKitAvatar(name: 'TV', size: 'lg', rounded: true),
              ],
            ),
            const SizedBox(height: 12),
            const DslKitSkeleton(variant: 'poster-grid', count: 4),
            const SizedBox(height: 12),
            DslKitEmpty(
              title: '当前分类暂无条目',
              description: '可尝试切换筛选条件或稍后刷新。',
              actionLabel: '重新加载',
              onAction: () {},
            ),
          ],
        );
    }
  }

  static Widget _layoutBox(DeepUiTokens t, String label) {
    return Container(
      height: 58,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: t.surfaceSubtle,
        borderRadius: BorderRadius.circular(t.radiusMd),
        border: Border.all(color: t.borderSubtle, width: 0.85),
      ),
      child: Text(label, style: DeepTypography.caption(t, color: t.textPrimary)),
    );
  }
}
