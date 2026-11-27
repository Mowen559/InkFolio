import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/sync/lan_sync_service.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/lan_sync_subpage.dart';
import 'package:deepcloud_mobile/presentation/theme/app_theme.dart';

void main() {
  const samplePeer = LanPeerDevice(
    deviceId: 'peer_android_1',
    deviceName: 'localhost (Android)',
    platform: 'android',
    ip: '192.168.31.160',
    port: 19890,
    lastSeenMs: 1700000000000,
  );

  Future<void> pumpAtSize(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const LanSyncSubpage(
          autoScanOnInit: false,
          overrideIsRunning: true,
          overrideServerAddress: 'http://172.18.192.1:19890',
          overridePeers: [samplePeer],
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('LanSyncSubpage 响应式布局与防重叠测试', () {
    testWidgets('360dp 手机窄屏下无溢出、无重叠标签且输入框占满宽度上下堆叠', (tester) async {
      await pumpAtSize(tester, const Size(360, 780));

      expect(tester.takeException(), isNull);
      expect(find.text('本机地址: http://172.18.192.1:19890'), findsOneWidget);
      expect(find.text('localhost (Android)'), findsOneWidget);
      expect(find.text('192.168.31.160:19890'), findsOneWidget);
      expect(find.text('目标设备地址'), findsNothing);

      final fieldRect = tester.getRect(find.byType(TextField));
      final sendBtnFinder = find.ancestor(
        of: find.text('投送规则与历史'),
        matching: find.byWidgetPredicate((w) => w is FilledButton),
      );
      final sendBtnRect = tester.getRect(sendBtnFinder);
      expect(fieldRect.width, greaterThan(280));
      expect(fieldRect.bottom, lessThanOrEqualTo(sendBtnRect.top));
    });

    testWidgets('720dp 宽屏下输入框与投送按钮水平并排', (tester) async {
      await pumpAtSize(tester, const Size(720, 800));

      expect(tester.takeException(), isNull);
      final fieldRect = tester.getRect(find.byType(TextField));
      final sendBtnFinder = find.ancestor(
        of: find.text('投送规则与历史'),
        matching: find.byWidgetPredicate((w) => w is FilledButton),
      );
      final sendBtnRect = tester.getRect(sendBtnFinder);
      expect((fieldRect.center.dy - sendBtnRect.center.dy).abs(), lessThan(8));
      expect(fieldRect.right, lessThanOrEqualTo(sendBtnRect.left));
    });

    testWidgets('点击复制本机地址按钮写入剪贴板', (tester) async {
      String? copiedText;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copiedText = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );

      await pumpAtSize(tester, const Size(360, 780));
      await tester.tap(find.byTooltip('复制本机地址'));
      await tester.pumpAndSettle();

      expect(copiedText, 'http://172.18.192.1:19890');
      expect(find.text('已复制本机局域网地址'), findsOneWidget);
    });
  });
}
