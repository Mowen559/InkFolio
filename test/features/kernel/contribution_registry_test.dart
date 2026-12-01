import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_models.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_registry.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';

void main() {
  final registry = ContributionRegistry.instance;

  setUp(() {
    registry.resetAllForTest();
    registry.viewers.register(const ContributedViewerDescriptor(
      id: 'builtin:video',
      providerId: 'builtin',
      title: '内置视频播放器',
      kind: ViewerKind.video,
      carrier: ViewerCarrier.builtin,
      extensions: ['mp4', 'm3u8'],
    ));
    registry.viewers.register(const ContributedViewerDescriptor(
      id: 'builtin:pdf',
      providerId: 'builtin',
      title: '内置 PDF 阅读器',
      kind: ViewerKind.document,
      carrier: ViewerCarrier.builtin,
      extensions: ['pdf'],
    ));
    registry.viewers.register(const ContributedViewerDescriptor(
      id: 'builtin:system',
      providerId: 'builtin',
      title: '系统默认程序',
      carrier: ViewerCarrier.builtin,
      extensions: ['*'],
    ));
  });

  test('独占型默认仲裁：新装 PDF 小程序绝不静默抢占默认，支持显式切换与卸载回退', () async {
    final pdfApp = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'app': {'id': 'pro-pdf', 'name': '极简 PDF', 'version': 1, 'entryPage': 'home'},
      'contributes': {
        'viewers': [
          {
            'id': 'pdf-web',
            'title': '极简 PDF 阅读器',
            'kind': 'document',
            'carrier': 'web-surface',
            'entryHtml': '<html><body>pdf</body></html>',
            'extensions': ['.pdf'],
            'priority': 200,
          },
        ],
      },
      'pages': {
        'home': {'title': '首页', 'root': {'id': 'r1', 'type': 'Page'}}
      },
    });

    registry.registerDeepApp(pdfApp);

    const ctx = ViewerOpenContext(uri: '/docs/manual.pdf', ext: 'pdf', kind: ViewerKind.document);
    // 新装后默认仍由 builtin:pdf 承载，不静默抢占
    expect(registry.viewers.resolve(ctx)?.id, 'builtin:pdf');
    expect(registry.viewers.candidatesForExtension('pdf').map((e) => e.id), contains('pro-pdf:pdf-web'));

    // 用户显式设为默认后生效
    registry.viewers.setDefaultForExtension('pdf', 'pro-pdf:pdf-web');
    expect(registry.viewers.resolve(ctx)?.id, 'pro-pdf:pdf-web');

    // 卸载该小程序后自动回退内置
    registry.unregisterPackage('pro-pdf');
    expect(registry.viewers.resolve(ctx)?.id, 'builtin:pdf');
  });

  test('旧版 roles/exports 自动归一化为 providers 并支持并存排序/启停与插槽条件过滤', () {
    final danmakuApp = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'app': {'id': 'dm-box', 'name': '弹幕盒', 'version': 1, 'entryPage': 'home'},
      'roles': ['danmaku-provider'],
      'exports': {
        'pipelines': {'fetchDanmaku': {'description': '拉取弹幕'}},
      },
      'pipelines': {
        'fetchDanmaku': {'steps': [{'op': 'hostQuery', 'target': 'appPrefs'}]},
      },
      'contributes': {
        'slots': [
          {'id': 'dm_btn', 'slot': 'player.controlBar', 'label': '弹幕源', 'when': "mediaType == 'video'", 'order': 10},
          {'id': 'pdf_btn', 'slot': 'player.controlBar', 'label': 'PDF', 'when': "mediaType == 'document'", 'order': 20},
        ],
      },
      'pages': {
        'home': {'title': '首页', 'root': {'id': 'r1', 'type': 'Page'}}
      },
    });

    registry.registerDeepApp(danmakuApp);

    final dmProviders = registry.providers.listByRole('danmaku-provider');
    expect(dmProviders.length, 1);
    expect(dmProviders.first.pipeline, 'fetchDanmaku');
    expect(dmProviders.first.fromLegacyRole, isTrue);

    registry.providers.setEnabled(dmProviders.first.uniqueKey, false);
    expect(registry.providers.listByRole('danmaku-provider'), isEmpty);

    final videoSlots = registry.extensions.resolveSlot('player.controlBar', evalContext: {'mediaType': 'video'});
    expect(videoSlots.map((s) => s.id).toList(), ['dm_btn']);
  });
}
