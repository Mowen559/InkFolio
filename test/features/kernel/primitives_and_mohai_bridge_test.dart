import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_models.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_registry.dart';
import 'package:deepcloud_mobile/core/kernel/primitives/builtin_viewers_registrar.dart';
import 'package:deepcloud_mobile/core/kernel/primitives/headless_media_primitives.dart';
import 'package:deepcloud_mobile/core/kernel/primitives/mohai_bridge_host.dart';

void main() {
  test('BuiltinViewersRegistrar 将内置播放器与阅读器统一登记至 ViewerRegistry', () async {
    final registry = ContributionRegistry.instance..resetAllForTest();
    final opened = <String>[];
    BuiltinViewersRegistrar.registerDefaults(
      registry,
      onVideo: (ctx) async {
        opened.add('video:${ctx.uri}');
        return true;
      },
      onPdf: (ctx) async {
        opened.add('pdf:${ctx.uri}');
        return true;
      },
    );

    final okVideo = await registry.viewers.dispatch(
      const ViewerOpenContext(uri: 'https://cdn.example.org/demo.m3u8', kind: ViewerKind.video),
    );
    final okPdf = await registry.viewers.dispatch(
      const ViewerOpenContext(uri: '/tmp/sample.pdf', kind: ViewerKind.document),
    );

    expect(okVideo, isTrue);
    expect(okPdf, isTrue);
    expect(opened, ['video:https://cdn.example.org/demo.m3u8', 'pdf:/tmp/sample.pdf']);
  });

  test('MohaiBridgeHost 与纯白盒 PDF WebSurface 查看器沙箱隔离、分片读取及句柄释放验证', () async {
    final tempDir = await Directory.systemTemp.createTemp('mohai_pdf_test_');
    final pdfFile = File('${tempDir.path}/whitebox.pdf');
    await pdfFile.writeAsBytes(utf8.encode('%PDF-1.4\n%whitebox-content\n%%EOF'));

    try {
      final reader = IoDocumentStreamReader(uri: pdfFile.path);
      final progressStore = <String, Map<String, dynamic>>{};
      final bridge = MohaiBridgeHost(
        sessionId: 'sess_pdf_1',
        context: ViewerOpenContext(uri: pdfFile.path, ext: 'pdf', kind: ViewerKind.document),
        streamReader: reader,
        readThemeTokens: () => {'--primary': '#3b82f6', 'mode': 'dark'},
        loadProgress: (uri) async => progressStore[uri],
        saveProgress: (uri, p) async => progressStore[uri] = p,
      );

      // 1. 合法会话读取元信息与字节分片
      final metaRes = await bridge.handleMessage({'sessionId': 'sess_pdf_1', 'method': 'mohai.file.getMeta'});
      expect(metaRes['ok'], isTrue);
      expect(metaRes['data']['fileName'], 'whitebox.pdf');

      final chunkRes = await bridge.handleMessage({
        'sessionId': 'sess_pdf_1',
        'method': 'mohai.file.readChunk',
        'params': {'offset': 0, 'length': 8},
      });
      expect(chunkRes['ok'], isTrue);
      expect(utf8.decode(base64Decode(chunkRes['data']['base64'] as String)), '%PDF-1.4');

      // 2. 越权读取其他路径 & 伪造 sessionId 必须被阻断
      final unauthPath = await bridge.handleMessage({
        'sessionId': 'sess_pdf_1',
        'method': 'mohai.file.readChunk',
        'params': {'path': '/etc/passwd', 'offset': 0, 'length': 10},
      });
      expect(unauthPath['ok'], isFalse);
      expect(unauthPath['error'], 'UNAUTHORIZED_RESOURCE_SCOPE');

      final badSess = await bridge.handleMessage({'sessionId': 'evil', 'method': 'mohai.theme.getTokens'});
      expect(badSess['ok'], isFalse);
      expect(badSess['error'], 'INVALID_SESSION_TOKEN');

      // 3. 主题读取与按资源隔离进度存取
      final tokens = await bridge.handleMessage({'sessionId': 'sess_pdf_1', 'method': 'mohai.theme.getTokens'});
      expect(tokens['data']['--primary'], '#3b82f6');
      await bridge.handleMessage({
        'sessionId': 'sess_pdf_1',
        'method': 'mohai.history.saveProgress',
        'params': {'page': 4},
      });
      final prog = await bridge.handleMessage({'sessionId': 'sess_pdf_1', 'method': 'mohai.history.getProgress'});
      expect(prog['data']['page'], 4);

      // 4. 关闭销毁后拒绝继续读流
      await bridge.dispose();
      final afterDispose = await bridge.handleMessage({'sessionId': 'sess_pdf_1', 'method': 'mohai.file.getMeta'});
      expect(afterDispose['ok'], isFalse);
      expect(afterDispose['error'], 'BRIDGE_DISPOSED');
    } finally {
      await tempDir.delete(recursive: true);
    }
  });
}
