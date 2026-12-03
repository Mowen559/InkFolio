import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/platform/ios_widget_snapshot_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    IosWidgetSnapshotBridge.debugIsIosOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('com.deepcloud.mobile/widget_snapshot'), null);
  });

  test('encodeSnapshotPayload caps items to max 3 and truncates long fields', () {
    final longTitle = '标' * 120;
    final entries = List.generate(
      5,
      (i) => WidgetSnapshotEntry(
        id: 'id_$i',
        title: i == 0 ? longTitle : '条目 $i',
        subtitle: '副标题 $i',
        deepLink: 'deepcloud://open/$i',
        updatedAtMs: 1700000000000 + i,
      ),
    );
    final decoded = jsonDecode(IosWidgetSnapshotBridge.encodeSnapshotPayload(entries)) as Map<String, dynamic>;
    final items = decoded['items'] as List;
    expect(items.length, equals(3));
    expect((items.first['title'] as String).length, equals(80));
  });

  test('syncRecentItems is safe no-op on non-iOS platforms', () async {
    IosWidgetSnapshotBridge.debugIsIosOverride = false;
    var invoked = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('com.deepcloud.mobile/widget_snapshot'),
      (call) async {
        invoked = true;
        return null;
      },
    );

    final ok = await IosWidgetSnapshotBridge.syncRecentItems(const [
      WidgetSnapshotEntry(
        id: '1',
        title: '测试',
        subtitle: '简介',
        deepLink: 'deepcloud://home',
        updatedAtMs: 1700000000000,
      ),
    ]);
    expect(ok, isFalse);
    expect(invoked, isFalse);
  });

  test('syncRecentItems sends payload over MethodChannel on iOS', () async {
    IosWidgetSnapshotBridge.debugIsIosOverride = true;
    MethodCall? captured;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('com.deepcloud.mobile/widget_snapshot'),
      (call) async {
        captured = call;
        return null;
      },
    );

    final ok = await IosWidgetSnapshotBridge.syncRecentItems(const [
      WidgetSnapshotEntry(
        id: '1',
        title: '测试条',
        subtitle: '第 1 集',
        deepLink: 'deepcloud://play/1',
        updatedAtMs: 1700000000000,
      ),
    ]);
    expect(ok, isTrue);
    expect(captured?.method, equals('syncSnapshot'));
    final args = captured?.arguments as Map;
    expect(args['payload'].toString(), contains('测试条'));
  });
}
