import 'package:flutter/material.dart';

/// 通用组件库 4 大分组。
enum GalleryGroup {
  media('media', '展示与媒体'),
  navigation('navigation', '导航与筛选'),
  interaction('interaction', '交互与表单'),
  container('container', '容器与反馈');

  final String id;
  final String label;
  const GalleryGroup(this.id, this.label);
}

/// 单个组件分类的契约元数据（让画廊既能看颜值，也能直接指导 DSL 创作）。
@immutable
class GalleryCategorySpec {
  final String id;
  final GalleryGroup group;
  final String label;
  final IconData icon;
  final String platforms;
  final String dslTypes;
  final List<String> keywords;

  const GalleryCategorySpec({
    required this.id,
    required this.group,
    required this.label,
    required this.icon,
    required this.platforms,
    required this.dslTypes,
    this.keywords = const [],
  });

  bool matches(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return label.toLowerCase().contains(q) ||
        group.label.toLowerCase().contains(q) ||
        dslTypes.toLowerCase().contains(q) ||
        keywords.any((k) => k.toLowerCase().contains(q));
  }
}

/// 4 大组 → 12 小类注册表（开源原厂组件对照单独置于「开源对照」页签）。
const List<GalleryCategorySpec> kGalleryCategories = [
  GalleryCategorySpec(
    id: 'poster',
    group: GalleryGroup.media,
    label: '海报',
    icon: Icons.photo_library_outlined,
    platforms: '手机 · 桌面 · TV',
    dslTypes: 'PosterCard / Banner / Hero',
    keywords: ['封面', '剧照', '竖版', '横版', '轮播', 'poster'],
  ),
  GalleryCategorySpec(
    id: 'list',
    group: GalleryGroup.media,
    label: '列表与列表项',
    icon: Icons.view_list_rounded,
    platforms: '手机 · 桌面 · TV',
    dslTypes: 'DataList / Grid / ListTile',
    keywords: ['宫格', '单列', '历史', '设置行', 'list'],
  ),
  GalleryCategorySpec(
    id: 'media-detail',
    group: GalleryGroup.media,
    label: '媒体与详情',
    icon: Icons.movie_outlined,
    platforms: '手机 · 桌面 · TV',
    dslTypes: 'DetailHero / EpisodeMatrix / MiniPlayer',
    keywords: ['选集', '详情', '线路', '演职员', '播控', 'hero'],
  ),
  GalleryCategorySpec(
    id: 'filter-bar',
    group: GalleryGroup.navigation,
    label: '分类条',
    icon: Icons.filter_list_rounded,
    platforms: '手机 · 桌面 · TV',
    dslTypes: 'FilterBar / CategoryTabs / ChipGroup',
    keywords: ['筛选', '标签', '胶囊', '频道', 'filter'],
  ),
  GalleryCategorySpec(
    id: 'nav-frame',
    group: GalleryGroup.navigation,
    label: '导航与框架',
    icon: Icons.web_outlined,
    platforms: '桌面 · 手机 · TV',
    dslTypes: 'TopBar / Sidebar / Breadcrumb / Steps',
    keywords: ['侧栏', '侧边框', '顶栏', '底栏', '面包屑', '步骤'],
  ),
  GalleryCategorySpec(
    id: 'button',
    group: GalleryGroup.interaction,
    label: '按钮',
    icon: Icons.smart_button_rounded,
    platforms: '手机 · 桌面 · TV',
    dslTypes: 'ActionButton / IconButton',
    keywords: ['主按钮', '次按钮', '光效', '玻璃', 'button'],
  ),
  GalleryCategorySpec(
    id: 'selection',
    group: GalleryGroup.interaction,
    label: '选择框',
    icon: Icons.check_box_outlined,
    platforms: '手机 · 桌面 · TV',
    dslTypes: 'RadioGroup / CheckboxGroup / Switch',
    keywords: ['单选', '多选', '开关', '下拉', 'select'],
  ),
  GalleryCategorySpec(
    id: 'form-input',
    group: GalleryGroup.interaction,
    label: '输入与表单',
    icon: Icons.text_fields_rounded,
    platforms: '手机 · 桌面 · TV',
    dslTypes: 'SearchBox / Textarea / InputNumber / Rate',
    keywords: ['搜索', '输入', '文本域', '评分', '表单', 'form'],
  ),
  GalleryCategorySpec(
    id: 'slider-progress',
    group: GalleryGroup.interaction,
    label: '滑块与进度',
    icon: Icons.tune_rounded,
    platforms: '手机 · 桌面 · TV',
    dslTypes: 'Slider / ProgressBar / Steps',
    keywords: ['进度条', '音量', '亮度', '缓冲', '滑块', 'slider'],
  ),
  GalleryCategorySpec(
    id: 'dialog',
    group: GalleryGroup.container,
    label: '弹窗与抽屉',
    icon: Icons.layers_outlined,
    platforms: '手机 · 桌面 · TV',
    dslTypes: 'Dialog / Sheet / Popover / Tooltip',
    keywords: ['对话框', '底部抽屉', '浮层', '确认', 'modal'],
  ),
  GalleryCategorySpec(
    id: 'layout',
    group: GalleryGroup.container,
    label: '布局与容器',
    icon: Icons.dashboard_outlined,
    platforms: '手机 · 桌面 · TV',
    dslTypes: 'GlassCard / Collapse / Divider / SplitPane',
    keywords: ['布局', '分屏', '折叠', '卡片', '分割线', 'layout'],
  ),
  GalleryCategorySpec(
    id: 'feedback-type',
    group: GalleryGroup.container,
    label: '反馈与排版',
    icon: Icons.article_outlined,
    platforms: '手机 · 桌面 · TV',
    dslTypes: 'Alert / Skeleton / Empty / Badge / Text',
    keywords: ['提示', '骨架屏', '空态', '字体', '排版', '徽标', 'avatar'],
  ),
];
