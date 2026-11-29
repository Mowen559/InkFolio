import 'package:dio/dio.dart';
import 'netdisk_account_store.dart';
import 'netdisk_share_resolver.dart';
import 'netdisk_toolkit_service.dart';
import 'toolkit_models.dart';

/// 网盘工具包目录路由与已扫码虚拟挂载点辅助器
class NetdiskCatalogHelper {
  NetdiskCatalogHelper._();

  static ToolkitResourceEntry? buildVirtualEntry(String sourceId) {
    if (sourceId == 'virtual-netdisk-quark') {
      return const ToolkitResourceEntry(
        id: 'virtual-netdisk-quark',
        kind: 'quark',
        title: '夸克网盘（本机扫码账号）',
        group: '网盘挂载',
      );
    }
    if (sourceId == 'virtual-netdisk-alipan') {
      return const ToolkitResourceEntry(
        id: 'virtual-netdisk-alipan',
        kind: 'alipan',
        title: '阿里云盘（本机扫码账号）',
        group: '网盘挂载',
      );
    }
    return null;
  }

  static Future<List<ToolkitResourceEntry>> withVirtualLoggedEntries(
    List<ToolkitResourceEntry> entries,
  ) async {
    final result = List<ToolkitResourceEntry>.from(entries);
    final kinds = result.map((e) => e.kind).toSet();
    final accounts = await NetdiskAccountStore.loadAll();
    if (!kinds.contains('quark') && (accounts['quark']?.isLoggedIn ?? false)) {
      result.add(buildVirtualEntry('virtual-netdisk-quark')!);
    }
    if (!kinds.contains('alipan') && (accounts['alipan']?.isLoggedIn ?? false)) {
      final nick = accounts['alipan']!.accountName.trim();
      result.add(ToolkitResourceEntry(
        id: 'virtual-netdisk-alipan',
        kind: 'alipan',
        title: nick.isNotEmpty ? '阿里云盘 · $nick' : '阿里云盘（本机扫码账号）',
        group: '网盘挂载',
      ));
    }
    return result;
  }

  static Future<dynamic> handleStage(
    ToolkitResourceEntry entry, {
    required String stage,
    required String category,
    required String itemId,
    required String title,
    required Map<String, dynamic> step,
    required Dio dio,
    CancelToken? cancelToken,
  }) async {
    final dirId = '${step['dirId'] ?? category}'.trim();
    switch (stage) {
      case 'categories':
        return const [{'label': '根目录', 'value': ''}];
      case 'list':
      case 'browse':
        return NetdiskToolkitService.browse(entry, dio, dirId: dirId, cancelToken: cancelToken);
      case 'play':
        final rawPlay = '${step['url'] ?? ''}'.trim();
        if (rawPlay.startsWith('http://') || rawPlay.startsWith('https://')) {
          if (NetdiskShareResolver.detectProvider(rawPlay) != null) {
            return NetdiskShareResolver.resolveSharePlay(rawPlay, dio, cancelToken: cancelToken);
          }
          return {'url': rawPlay};
        }
        final detail = await NetdiskToolkitService.resolvePlayDetail(
          entry,
          dio,
          itemId: itemId,
          title: title,
          cancelToken: cancelToken,
        );
        final playlists = detail['playlists'] is List ? detail['playlists'] as List : const [];
        if (playlists.isNotEmpty && playlists.first is Map) {
          final eps = playlists.first['episodes'] is List ? playlists.first['episodes'] as List : const [];
          if (eps.isNotEmpty && eps.first is Map) {
            final epUrl = '${eps.first['url'] ?? ''}'.trim();
            if (epUrl.isNotEmpty) return {'url': epUrl, 'title': title};
          }
        }
        return detail;
      case 'detail':
        if (step['badge']?.toString() == '目录' || step['isDir']?.toString() == 'true') {
          final children = await NetdiskToolkitService.browse(entry, dio, dirId: itemId, cancelToken: cancelToken);
          final episodes = children
              .where((c) => c['isDir'] != true && '${c['url'] ?? ''}'.trim().isNotEmpty)
              .map((c) => {
                    'name': '${c['title'] ?? c['id']}',
                    'url': '${c['url'] ?? ''}',
                  })
              .toList();
          return {
            'id': itemId,
            'title': title.isNotEmpty ? title : '目录文件',
            'description': episodes.isEmpty ? '当前目录暂无直接可播文件' : '共 ${episodes.length} 个文件',
            'playlists': episodes.isNotEmpty
                ? [
                    {'name': '目录文件列表', 'episodes': episodes}
                  ]
                : const [],
          };
        }
        return NetdiskToolkitService.resolvePlayDetail(entry, dio, itemId: itemId, title: title, cancelToken: cancelToken);
      default:
        return const [];
    }
  }
}
