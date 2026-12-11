import 'package:flutter/material.dart';

const Map<String, String> _capabilityLabels = {
  'host': '宿主能力调用',
  'hostAction': '宿主页面动作',
  'network': '网络请求访问',
  'credential': '账号与凭据访问',
  'file': '本地沙箱文件读写',
  'provider': '跨应用扩展调用',
  'role': '协同角色能力调用',
  'legacy': '外部规则兼容调用',
};

const Map<String, String> _appLabels = {
  'biecuile-shell-template': '影客影视框架',
  'toolkit-tmdb-scraper': 'TMDB 元数据刮削',
  'toolkit-netdisk-resolver': '网盘流媒体解析',
  'toolkit-netdisk-accounts': '网盘账号管理',
  'toolkit-series-tracker': '追更订阅管理',
};

const Map<String, String> _resourceLabels = {
  'mediaCatalog:query': '片单目录查询',
  'toolkit:enrichDetail': '影视详情补全',
  'toolkit:trending': '热门榜单获取',
  'toolkit:isTracked': '追更状态查询',
  'toolkit:list': '追更列表读取',
  'favorites:isFavorite': '收藏状态查询',
  'appPrefs:query': '应用偏好读取',
  'installedRules:query': '已装规则查询',
  'netdisk:use': '网盘播放解析',
  'netdisk:registerRules': '网盘规则同步',
  'netdisk:statuses': '网盘登录状态查询',
  'metadata-provider': '影视元数据服务',
  'stream-resolver': '流媒体解析服务',
  'tracker-provider': '追更订阅服务',
  'danmaku-provider': '弹幕源服务',
};

/// 格式化应用标识、能力类型及范围的中文展示文案
({String appName, String capabilityName, String resourceName}) formatDslCapabilityLabels(
  String app,
  String capability,
  String resource,
) {
  final baseApp = app.split('@').first;
  final appName = _appLabels[baseApp] ?? baseApp;
  final capabilityName = _capabilityLabels[capability] ?? capability;
  var resourceName = _resourceLabels[resource] ?? resource;
  if (capability == 'network' && resource.isNotEmpty) {
    resourceName = '访问网络地址（$resource）';
  }
  return (appName: appName, capabilityName: capabilityName, resourceName: resourceName);
}

Future<bool> showDslCapabilityDialog(BuildContext context, String app, String capability, String resource) async {
  if (!context.mounted) return false;
  final labels = formatDslCapabilityLabels(app, capability, resource);
  return await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('应用能力授权'),
          content: Text(
            '应用：${labels.appName}\n'
            '请求能力：${labels.capabilityName}\n'
            '涉及范围：${labels.resourceName}\n\n'
            '同意后该应用后续使用此项能力将自动放行，无需重复确认。',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('拒绝')),
            FilledButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: const Text('允许')),
          ],
        ),
      ) ??
      false;
}
