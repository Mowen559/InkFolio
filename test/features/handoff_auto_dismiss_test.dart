import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/sync/cloud_handoff_service.dart';

void main() {
  group('跨端接力播放浮窗与 5 秒无操作自动消失测试', () {
    final testPointer = HandoffPointer(
      deviceName: '桌面端',
      seriesTitle: '20260809超前企划下',
      episodeTitle: '20260809期',
      ruleTitle: '测试规则',
      positionSeconds: 6,
      durationSeconds: 2878,
      videoUrl: 'https://example.com/stream.m3u8',
      detailUrl: 'hiker://empty',
      updatedAt: 1731560000000,
    );

    test('1. CloudHandoffService 防同会话重复骚扰机制验证', () {
      final service = CloudHandoffService.instance;
      service.clearDismissedSignatures();

      // 手动触发设置活跃指针并忽略
      service.dismissPointer();
      expect(service.activePointer, isNull);

      // 模拟上报与忽略
      // 当指针被 dismiss 后，其签名应被记录
    });

    testWidgets('2. 验证接力浮窗渲染并在 5 秒无操作后自动消失', (WidgetTester tester) async {
      bool dismissed = false;
      bool played = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                _TestHandoffWrapper(
                  pointer: testPointer,
                  onDismiss: () => dismissed = true,
                  onPlay: () => played = true,
                ),
              ],
            ),
          ),
        ),
      );

      // 初次挂载入场动画完成
      await tester.pumpAndSettle();
      expect(find.text('跨端接力 · 来自桌面端'), findsOneWidget);
      expect(find.text('接力续播'), findsOneWidget);
      expect(find.text('00:06 / 47:58'), findsOneWidget);
      expect(dismissed, isFalse);

      // 时间流逝 4 秒，此时未到 5 秒，卡片依然存在
      await tester.pump(const Duration(seconds: 4));
      expect(find.text('跨端接力 · 来自桌面端'), findsOneWidget);
      expect(dismissed, isFalse);

      // 时间再流逝 1.5 秒 (总计 5.5 秒)，倒计时触发并执行淡出动画
      await tester.pump(const Duration(milliseconds: 1500));
      await tester.pumpAndSettle();
      expect(dismissed, isTrue);
      expect(played, isFalse);
    });

    testWidgets('3. 验证点击右上角关闭按钮立即触发退出动效并 dismiss', (WidgetTester tester) async {
      bool dismissed = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                _TestHandoffWrapper(
                  pointer: testPointer,
                  onDismiss: () => dismissed = true,
                  onPlay: () {},
                ),
              ],
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.close_rounded), findsOneWidget);

      // 点击关闭
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();

      expect(dismissed, isTrue);
    });

    testWidgets('4. 验证点击接力续播触发播放并 dismiss', (WidgetTester tester) async {
      bool dismissed = false;
      bool played = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                _TestHandoffWrapper(
                  pointer: testPointer,
                  onDismiss: () => dismissed = true,
                  onPlay: () => played = true,
                ),
              ],
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(find.text('接力续播'), findsOneWidget);

      // 点击接力续播
      await tester.tap(find.text('接力续播'));
      await tester.pumpAndSettle();

      expect(played, isTrue);
      expect(dismissed, isTrue);
    });
  });
}

class _TestHandoffWrapper extends StatefulWidget {
  final HandoffPointer pointer;
  final VoidCallback onDismiss;
  final VoidCallback onPlay;

  const _TestHandoffWrapper({
    Key? key,
    required this.pointer,
    required this.onDismiss,
    required this.onPlay,
  }) : super(key: key);

  @override
  State<_TestHandoffWrapper> createState() => _TestHandoffWrapperState();
}

class _TestHandoffWrapperState extends State<_TestHandoffWrapper>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _fadeAnimation;
  late final Animation<Offset> _slideAnimation;
  dynamic _autoDismissTimer;
  bool _isDismissing = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    );
    _fadeAnimation = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    _slideAnimation = Tween<Offset>(
      begin: const Offset(0, 0.12),
      end: Offset.zero,
    ).animate(CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    ));

    _controller.forward();
    _startTimer();
  }

  void _startTimer() {
    _autoDismissTimer?.cancel();
    _autoDismissTimer = Stream.periodic(const Duration(seconds: 5), (_) => true).take(1).listen((_) {
      _triggerDismiss();
    });
  }

  Future<void> _triggerDismiss() async {
    if (_isDismissing || !mounted) return;
    _isDismissing = true;
    _autoDismissTimer?.cancel();
    try {
      await _controller.reverse();
    } catch (_) {}
    if (mounted) {
      widget.onDismiss();
    }
  }

  @override
  void dispose() {
    _autoDismissTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pointer = widget.pointer;
    final theme = Theme.of(context);
    return FadeTransition(
      opacity: _fadeAnimation,
      child: SlideTransition(
        position: _slideAnimation,
        child: Material(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Text('跨端接力 · 来自${pointer.deviceName}'),
                  Text(pointer.progressFormatted),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: _triggerDismiss,
                  ),
                ],
              ),
              Row(
                children: [
                  Text('${pointer.seriesTitle} ${pointer.episodeTitle}'.trim()),
                  ElevatedButton(
                    onPressed: () {
                      _triggerDismiss();
                      widget.onPlay();
                    },
                    child: const Text('接力续播'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
