import 'dart:convert';
import 'package:flutter/material.dart';
import '../../core/toolkits/capability_base_registry.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../../domain/models/rule.dart';
import '../dsl/deep_app_host_page.dart';

/// 拦截已纳管为「能力底座」的 DeepApp 页面打开请求：
/// 避免将其替换为主页当前片库入口并叠加主页搜索栏，而是以独立宿主页推栈打开。
bool tryOpenCapabilityBaseHost(BuildContext context, HikerRule rule) {
  if (!rule.isDeepApp || !CapabilityBaseRegistry.instance.isHiddenCapabilityRule(rule)) {
    return false;
  }
  final raw = (rule.sourceJson ?? '').trim();
  if (!raw.startsWith('{')) return false;
  try {
    final decoded = jsonDecode(raw);
    if (decoded is Map) {
      final map = Map<String, dynamic>.from(decoded);
      if (DeepAppPackage.isValidJson(map)) {
        final pkg = DeepAppPackage.fromJson(map);
        if (pkg.pages.isNotEmpty) {
          Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => DeepAppHostPage(pkg: pkg)),
          );
          return true;
        }
      }
    }
  } catch (_) {}
  return false;
}
