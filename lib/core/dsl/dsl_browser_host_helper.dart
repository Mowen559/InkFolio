import '../browser/browser_dsl_store.dart';

/// 处理 DSL `openHost(target: "browserTabs" | "browserStore")` 动作的纯正宿主协同器
class DslBrowserHostHelper {
  DslBrowserHostHelper._();

  static Map<String, dynamic> executeBrowserTabs(
    Map<String, dynamic> workingState,
    Map<String, dynamic> act,
  ) {
    final action = '${act['action'] ?? ''}'.trim();
    final next = Map<String, dynamic>.from(workingState);
    final rawTabs = next['tabs'] is List ? (next['tabs'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() : <Map<String, dynamic>>[];
    var activeId = '${next['activeTabId'] ?? ''}'.trim();

    switch (action) {
      case 'newTab':
        final url = '${act['url'] ?? 'about:blank'}'.trim();
        final title = '${act['title'] ?? '新标签页'}'.trim();
        final newId = 'tab-${DateTime.now().microsecondsSinceEpoch}';
        rawTabs.add({
          'id': newId,
          'key': newId,
          'label': title,
          'title': title,
          'url': url.isEmpty ? 'about:blank' : url,
          'muted': false,
          'pinnedAudio': false,
        });
        next['tabs'] = rawTabs;
        next['activeTabId'] = newId;
        next['currentUrl'] = url.isEmpty ? 'about:blank' : url;
        next['pageTitle'] = title;
        return next;

      case 'selectTab':
        final targetId = '${act['tabId'] ?? ''}'.trim();
        final match = rawTabs.where((t) => '${t['id'] ?? t['key']}' == targetId).firstOrNull;
        if (match == null) return next;
        next['activeTabId'] = targetId;
        next['currentUrl'] = '${match['url'] ?? 'about:blank'}';
        next['pageTitle'] = '${match['title'] ?? match['label'] ?? '标签页'}';
        return next;

      case 'closeTab':
        final targetId = '${act['tabId'] ?? activeId}'.trim();
        rawTabs.removeWhere((t) => '${t['id'] ?? t['key']}' == targetId);
        if (rawTabs.isEmpty) {
          rawTabs.add({
            'id': 'tab-1',
            'key': 'tab-1',
            'label': '起始页',
            'title': '起始页',
            'url': 'about:blank',
            'muted': false,
            'pinnedAudio': false,
          });
        }
        if (targetId == activeId || !rawTabs.any((t) => '${t['id'] ?? t['key']}' == activeId)) {
          final fallback = rawTabs.last;
          activeId = '${fallback['id'] ?? fallback['key']}';
          next['activeTabId'] = activeId;
          next['currentUrl'] = '${fallback['url'] ?? 'about:blank'}';
          next['pageTitle'] = '${fallback['title'] ?? fallback['label'] ?? '起始页'}';
        }
        next['tabs'] = rawTabs;
        return next;

      case 'updateTab':
        final targetId = '${act['tabId'] ?? activeId}'.trim();
        for (final t in rawTabs) {
          if ('${t['id'] ?? t['key']}' == targetId) {
            if (act['url'] != null && '${act['url']}'.trim().isNotEmpty) {
              t['url'] = '${act['url']}'.trim();
            }
            if (act['title'] != null && '${act['title']}'.trim().isNotEmpty) {
              final title = '${act['title']}'.trim();
              t['title'] = title;
              t['label'] = title.length > 14 ? '${title.substring(0, 14)}…' : title;
            }
            break;
          }
        }
        next['tabs'] = rawTabs;
        return next;

      case 'toggleMute':
      case 'togglePinAudio':
        final targetId = '${act['tabId'] ?? activeId}'.trim();
        final field = action == 'togglePinAudio' ? 'pinnedAudio' : 'muted';
        for (final t in rawTabs) {
          if ('${t['id'] ?? t['key']}' == targetId) {
            t[field] = act['value'] is bool ? act['value'] : !(t[field] == true);
            break;
          }
        }
        next['tabs'] = rawTabs;
        return next;

      default:
        return next;
    }
  }

  static Future<bool> executeBrowserStore(
    Map<String, dynamic> act, {
    BrowserDslStore? store,
  }) async {
    final s = store ?? BrowserDslStore.instance;
    final action = '${act['action'] ?? ''}'.trim();
    switch (action) {
      case 'upsertBookmark':
        await s.upsertBookmark(BrowserBookmark.fromMap(act));
        return true;
      case 'toggleBookmark':
        await s.toggleBookmark(BrowserBookmark.fromMap(act));
        return true;
      case 'deleteBookmark':
        await s.deleteBookmark('${act['id'] ?? ''}');
        return true;
      case 'upsertGroup':
        await s.upsertGroup(BrowserGroup.fromMap(act));
        return true;
      case 'deleteGroup':
        await s.deleteGroup('${act['id'] ?? ''}');
        return true;
      case 'appendHistory':
        await s.appendHistory(
          url: '${act['url'] ?? ''}',
          title: '${act['title'] ?? ''}',
          favicon: '${act['favicon'] ?? ''}',
          isIncognito: act['isIncognito'] == true,
        );
        return false;
      case 'deleteHistoryItem':
        await s.deleteHistoryItem('${act['id'] ?? ''}');
        return true;
      case 'clearHistory':
        await s.clearHistory();
        return true;
      case 'setDomainConfig':
        await s.saveDomainConfig(BrowserDomainConfig.fromMap({
          ...act,
          'updatedAt': DateTime.now().millisecondsSinceEpoch,
        }));
        return true;
      default:
        return false;
    }
  }
}
