import 'package:flutter/material.dart';
import '../../../../core/rules/hiker_rule_dev_guide.dart';
import '../../../../core/rules/hiker_rule_normalizer.dart';
import 'rule_col_type_picker.dart';

/// 规则基础元数据与高级多维筛选表单控制器组
class RuleBasicFormControllers {
  final TextEditingController title;
  final TextEditingController author;
  final TextEditingController version;
  final TextEditingController group;
  final TextEditingController url;
  final TextEditingController colType;
  final TextEditingController ua;
  final TextEditingController type;
  final TextEditingController icon;
  final TextEditingController titleColor;
  final TextEditingController searchUrl;
  final TextEditingController detailColType;
  final TextEditingController sdetailColType;
  final TextEditingController className;
  final TextEditingController classUrl;
  final TextEditingController areaName;
  final TextEditingController areaUrl;
  final TextEditingController yearName;
  final TextEditingController yearUrl;
  final TextEditingController sortName;
  final TextEditingController sortUrl;
  final TextEditingController lastChapterRule;
  final TextEditingController proxy;

  RuleBasicFormControllers({
    required String title,
    required String author,
    required String version,
    required String group,
    required String url,
    required String colType,
    required String ua,
    required String type,
    required String icon,
    required String titleColor,
    required String searchUrl,
    required String detailColType,
    required String sdetailColType,
    required String className,
    required String classUrl,
    required String areaName,
    required String areaUrl,
    required String yearName,
    required String yearUrl,
    required String sortName,
    required String sortUrl,
    String lastChapterRule = '',
    String proxy = '',
  })  : title = TextEditingController(text: title),
        author = TextEditingController(text: author),
        version = TextEditingController(text: version),
        group = TextEditingController(text: group),
        url = TextEditingController(text: url),
        colType = TextEditingController(text: colType),
        ua = TextEditingController(text: ua),
        type = TextEditingController(text: type),
        icon = TextEditingController(text: icon),
        titleColor = TextEditingController(text: titleColor),
        searchUrl = TextEditingController(text: searchUrl),
        detailColType = TextEditingController(text: detailColType),
        sdetailColType = TextEditingController(text: sdetailColType),
        className = TextEditingController(text: className),
        classUrl = TextEditingController(text: classUrl),
        areaName = TextEditingController(text: areaName),
        areaUrl = TextEditingController(text: areaUrl),
        yearName = TextEditingController(text: yearName),
        yearUrl = TextEditingController(text: yearUrl),
        sortName = TextEditingController(text: sortName),
        sortUrl = TextEditingController(text: sortUrl),
        lastChapterRule = TextEditingController(text: lastChapterRule),
        proxy = TextEditingController(text: proxy);

  List<TextEditingController> get all => [
        title,
        author,
        version,
        group,
        url,
        colType,
        ua,
        type,
        icon,
        titleColor,
        searchUrl,
        detailColType,
        sdetailColType,
        className,
        classUrl,
        areaName,
        areaUrl,
        yearName,
        yearUrl,
        sortName,
        sortUrl,
        lastChapterRule,
        proxy,
      ];

  void dispose() {
    for (final c in all) {
      c.dispose();
    }
  }
}

/// 仿海阔视界规则基本信息与高级筛选分类编辑标签页
class RuleEditorBasicTab extends StatelessWidget {
  final RuleBasicFormControllers c;
  final List<String> availableGroups;
  final VoidCallback onChanged;

  const RuleEditorBasicTab({
    super.key,
    required this.c,
    required this.availableGroups,
    required this.onChanged,
  });

  static const List<String> _presetTypes = ['video', 'novel', 'comic', 'music', 'tool'];
  static const List<String> _presetColors = [
    '',
    '#ff4f52',
    '#ff9800',
    '#4caf50',
    '#2196f3',
    '#9c27b0',
  ];

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        _field(c.title, label: '规则标题 (title) *', hint: '例如：我的示例小程序'),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              flex: 2,
              child: _field(c.author, label: '作者 (author)', hint: '开发者署名'),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _field(
                c.version,
                label: '版本',
                keyboardType: TextInputType.number,
                suffix: TextButton(
                  key: const ValueKey('rule_version_bump_btn'),
                  onPressed: () {
                    c.version.text = HikerRuleNormalizer.bumpVersion(c.version.text);
                    onChanged();
                  },
                  child: const Text('+1', style: TextStyle(fontWeight: FontWeight.bold)),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        _field(
          c.url,
          label: '首页链接 (url) *',
          hint: 'https://example.invalid/page?p=fypage 或 hiker://empty',
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _field(
                c.colType,
                label: '显示样式 (col_type)',
                suffix: IconButton(
                  tooltip: '选择 col_type 样式',
                  icon: const Icon(Icons.grid_view_rounded, size: 19),
                  onPressed: () async {
                    final picked = await RuleColTypePicker.show(
                      context,
                      currentColType: c.colType.text.trim(),
                    );
                    if (picked != null) {
                      c.colType.text = picked;
                      onChanged();
                    }
                  },
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _field(c.group, label: '所属分组 (group)', hint: '默认'),
            ),
          ],
        ),
        if (availableGroups.isNotEmpty) ...[
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: availableGroups.take(10).map((g) {
              return ActionChip(
                label: Text(g, style: const TextStyle(fontSize: 11)),
                onPressed: () {
                  c.group.text = g;
                  onChanged();
                },
              );
            }).toList(),
          ),
        ],
        const SizedBox(height: 10),
        _field(c.ua, label: 'User-Agent 标识 (ua)', hint: 'mobile / pc / system / auto'),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          children: HikerRuleDevGuide.recommendedUaPresets.map((preset) {
            return ChoiceChip(
              label: Text(preset, style: const TextStyle(fontSize: 12)),
              selected: c.ua.text.trim().toLowerCase() == preset,
              onSelected: (_) {
                c.ua.text = preset;
                onChanged();
              },
            );
          }).toList(),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(child: _field(c.type, label: '分类属性 (type)', hint: 'video / novel / comic')),
            const SizedBox(width: 10),
            Expanded(child: _field(c.titleColor, label: '标题色 (titleColor)', hint: '#ff4f52')),
          ],
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final t in _presetTypes)
              ActionChip(
                label: Text(t, style: const TextStyle(fontSize: 11)),
                onPressed: () {
                  c.type.text = t;
                  onChanged();
                },
              ),
            for (final colorHex in _presetColors.where((e) => e.isNotEmpty))
              InkWell(
                onTap: () {
                  c.titleColor.text = colorHex;
                  onChanged();
                },
                child: Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: _parseHexColor(colorHex),
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white54),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),
        _field(c.icon, label: '图标地址 (icon)', hint: 'https://... 或本地资源地址'),
        const SizedBox(height: 12),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: const Text('高级：搜索链接与多维分类筛选', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
          subtitle: const Text('search_url / detail_col_type / class / area / year / sort', style: TextStyle(fontSize: 11)),
          children: [
            const SizedBox(height: 6),
            _field(c.searchUrl, label: '搜索链接 (search_url)', hint: '例如：https://.../search?wd=**&p=fypage'),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(child: _field(c.detailColType, label: '二级默认样式 (detail_col_type)')),
                const SizedBox(width: 10),
                Expanded(child: _field(c.sdetailColType, label: '搜索二级样式 (sdetail_col_type)')),
              ],
            ),
            const SizedBox(height: 10),
            _field(c.className, label: '一级分类名 (class_name)', hint: '电影&剧集&动漫（支持 @@ 声明多维度）'),
            const SizedBox(height: 10),
            _field(c.classUrl, label: '一级分类值 (class_url)', hint: '1&2&3'),
            const SizedBox(height: 10),
            _field(c.areaName, label: '地区名 (area_name)'),
            const SizedBox(height: 10),
            _field(c.areaUrl, label: '地区值 (area_url)'),
            const SizedBox(height: 10),
            _field(c.yearName, label: '年份名 (year_name)'),
            const SizedBox(height: 10),
            _field(c.yearUrl, label: '年份值 (year_url)'),
            const SizedBox(height: 10),
            _field(c.sortName, label: '排序名 (sort_name)'),
            const SizedBox(height: 10),
            _field(c.sortUrl, label: '排序值 (sort_url)'),
            const SizedBox(height: 10),
            _field(c.lastChapterRule, label: '最新章节规则 (last_chapter_rule)', hint: '选填：列表或 js: 脚本'),
            const SizedBox(height: 10),
            _field(c.proxy, label: '代理脚本 (proxy)', hint: '选填：代理地址或本地路由脚本'),
            const SizedBox(height: 8),
          ],
        ),
      ],
    );
  }

  Widget _field(
    TextEditingController controller, {
    required String label,
    String? hint,
    TextInputType? keyboardType,
    Widget? suffix,
  }) {
    return TextField(
      controller: controller,
      keyboardType: keyboardType,
      onChanged: (_) => onChanged(),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        isDense: true,
        suffixIcon: suffix,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }

  static Color _parseHexColor(String hex) {
    final clean = hex.replaceFirst('#', '');
    final parsed = int.tryParse(clean.length == 6 ? 'FF$clean' : clean, radix: 16);
    return parsed != null ? Color(parsed) : Colors.blueGrey;
  }
}
