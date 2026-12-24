import 'package:flutter/material.dart';
import 'slot_management_page.dart';

/// 兼容旧入口：统一跳转至独立 `SlotManagementPage`（按主页 / 侧边栏 / 视频播放器 / 音频播放器分域管理）
class SlotAssemblyManagerSheet {
  SlotAssemblyManagerSheet._();

  static Future<void> show(BuildContext context) => SlotManagementPage.open(context);
}
