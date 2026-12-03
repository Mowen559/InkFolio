import 'package:flutter/material.dart';
import '../../../core/rules/secret_space_service.dart';

/// 56 种标准海阔 col_type（严格遵循零内置业务代码铁律，仅用于纯中立离线自检）
const List<String> standardHikerColTypes = [
  'text_1', 'text_2', 'text_3', 'text_4', 'text_5', 'text_center_1',
  'movie_1', 'movie_2', 'movie_3', 'movie_1_left_pic', 'movie_1_vertical_pic',
  'movie_1_vertical_pic_blur', 'movie_3_marquee',
  'pic_1', 'pic_2', 'pic_3', 'pic_1_full', 'pic_1_center', 'pic_3_square', 'pic_1_card', 'pic_2_card',
  'icon_1_search', 'icon_2', 'icon_2_round', 'icon_3_round_fill', 'icon_3_fill', 'icon_small_3',
  'icon_4', 'icon_4_card', 'icon_small_4', 'icon_round_4', 'icon_round_small_4', 'icon_5', 'icon_5_no_crop',
  'long_text', 'rich_text', 'avatar', 'text_icon', 'x5_webview_single',
  'header', 'footer', 'line', 'line_blank', 'blank_block', 'big_blank_block', 'big_big_blank_block',
  'flex_button', 'scroll_button',
  'card_pic_2', 'card_pic_3', 'card_pic_3_center', 'card_pic_1', 'card_pic_2_2', 'card_pic_2_2_left',
  'input', 'icon_1_left_pic',
];

List<Map<String, dynamic>> buildNeutralColTypeSmokeItems() {
  return List.generate(standardHikerColTypes.length, (index) {
    final colType = standardHikerColTypes[index];
    return {
      'title': colType,
      'desc': '中立自检组件 #${index + 1} ($colType)',
      'col_type': colType,
      'url': 'hiker://empty',
    };
  });
}

/// 纯中立 56 种 col_type 离线自检与秘密空间状态预览面板
class ColTypeSmokePreviewSheet extends StatelessWidget {
  const ColTypeSmokePreviewSheet({super.key});

  static Future<void> show(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const SizedBox(
        height: 520,
        child: ColTypeSmokePreviewSheet(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = buildNeutralColTypeSmokeItems();
    final secret = SecretSpaceService.instance;
    return Scaffold(
      appBar: AppBar(
        title: Text('沙箱离线自检 (${items.length} 种组件)'),
        automaticallyImplyLeading: false,
        actions: [
          if (secret.hasPasscode)
            IconButton(
              icon: Icon(secret.isLocked ? Icons.lock : Icons.lock_open),
              tooltip: secret.isLocked ? '秘密空间已锁定' : '点击锁定秘密空间',
              onPressed: () => secret.lock(),
            ),
          IconButton(
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
      body: ListView.separated(
        padding: const EdgeInsets.all(12),
        itemCount: items.length,
        separatorBuilder: (_, __) => const Divider(height: 1),
        itemBuilder: (context, index) {
          final item = items[index];
          return ListTile(
            dense: true,
            leading: CircleAvatar(
              radius: 14,
              child: Text('${index + 1}', style: const TextStyle(fontSize: 11)),
            ),
            title: Text(item['title'].toString()),
            subtitle: Text(item['desc'].toString()),
            trailing: const Icon(Icons.check_circle_outline, size: 18),
          );
        },
      ),
    );
  }
}
