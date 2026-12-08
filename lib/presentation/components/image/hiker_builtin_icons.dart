import '../../../core/ui_assets/ui_asset_data.dart';
import 'package:flutter/material.dart';

/// 海阔视界内置 `hiker://images/*` 图标名到 Flutter Material 矢量图标映射
class HikerBuiltinIcons {
  HikerBuiltinIcons._();

  static const Map<String, (IconData, Color?)> _iconMap = {
    'ic_star_fill': (Icons.star_rounded, Color(0xFFF59E0B)),
    'ic_star': (Icons.star_border_rounded, null),
    'ic_bookmark': (Icons.bookmark_rounded, Color(0xFF3B82F6)),
    'ic_history': (Icons.history_rounded, null),
    'ic_search': (Icons.search_rounded, null),
    'ic_download': (Icons.download_rounded, Color(0xFF10B981)),
    'ic_home': (Icons.home_rounded, null),
    'ic_settings': (Icons.settings_rounded, null),
    'ic_share': (Icons.share_rounded, null),
    'ic_delete': (Icons.delete_outline_rounded, Color(0xFFEF4444)),
    'ic_refresh': (Icons.refresh_rounded, null),
    'ic_play': (Icons.play_arrow_rounded, Color(0xFF3B82F6)),
    'ic_folder': (Icons.folder_rounded, Color(0xFFF59E0B)),
    'ic_close': (Icons.close_rounded, null),
    'ic_add': (Icons.add_rounded, null),
    'ic_edit': (Icons.edit_rounded, null),
    'ic_info': (Icons.info_outline_rounded, null),
    'ic_warning': (Icons.warning_amber_rounded, Color(0xFFF59E0B)),
    'ic_check': (Icons.check_rounded, Color(0xFF10B981)),
  };

  static Set<String> get supportedIds => _iconMap.keys.toSet();

  static Widget? tryBuild(
    String rawUrl, {
    double? width,
    double? height,
  }) {
    final lower = rawUrl.trim().toLowerCase();
    if (!lower.startsWith('hiker://images/') || lower.startsWith('hiker://images/null')) {
      return null;
    }
    final name = lower.substring('hiker://images/'.length).split(RegExp(r'[?#]'))[0].replaceAll(RegExp(r'\.(png|jpg|webp|svg)$'), '');
    final entry = _iconMap[UiAssetData.icon(name)?['id'] ?? name];
    final size = (width != null && width > 0)
        ? width * 0.72
        : (height != null && height > 0)
            ? height * 0.72
            : 22.0;

    if (entry != null) {
      return Center(
        child: Icon(entry.$1, size: size.clamp(14.0, 40.0), color: entry.$2),
      );
    }
    return Center(
      child: Icon(Icons.apps_rounded, size: size.clamp(14.0, 40.0)),
    );
  }
}
