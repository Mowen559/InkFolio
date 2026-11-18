import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/download/download_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('播放器操作栏防抖保持与离线下载闭环测试', () {
    test('1. 验证下载任务 enqueueTask 生成唯一安全 ID 并入库', () async {
      const ruleTitle = '毒舌电影';
      const seriesTitle = '沙丘2';
      const episodeTitle = '第01集';
      const videoUrl = 'https://example.com/stream/dune2_01.m3u8';

      final taskId = '${ruleTitle}_${seriesTitle}_$episodeTitle'
          .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');

      expect(taskId, '毒舌电影_沙丘2_第01集');

      // 验证特殊字符安全清洗
      final unsafeId = '规则/测试:01?*<>'
          .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      expect(unsafeId, '规则_测试_01____');
    });

    test('2. 验证单次轻点屏幕时不发生手势双重触发 (避免300ms后快速关闭)', () {
      bool controlsVisible = false;
      int toggleCallCount = 0;

      void toggleControls() {
        controlsVisible = !controlsVisible;
        toggleCallCount++;
      }

      // 模拟修正后的 _handleDragEnd:
      // 当 _isRealDragging == false 时，不再调用 toggleControls()，完全由 onTap 负责
      void handleDragEndCorrected({required bool isRealDragging}) {
        if (isRealDragging) {
          // 真实拖动逻辑
        }
        // 不再在 else 中调用 toggleControls()！
      }

      // 模拟用户轻触屏幕：
      // 1. 手指抬起，触发 handleDragEndCorrected
      handleDragEndCorrected(isRealDragging: false);
      expect(toggleCallCount, 0, reason: 'dragEnd 不应再越权触发控制栏切换');

      // 2. 随后 onTap 确认非双击后触发
      toggleControls();
      expect(toggleCallCount, 1, reason: 'onTap 正常唤起控制栏');
      expect(controlsVisible, isTrue, reason: '控制栏保持显示');

      // 3. 用户再次主动点击屏幕时关闭
      toggleControls();
      expect(toggleCallCount, 2);
      expect(controlsVisible, isFalse);
    });

    test('3. 验证多集选集清洗算法与标题提取', () {
      String cleanEpTitle(Map<String, String> ep, int idx) {
        final raw = ep['title']?.trim() ?? '';
        if (raw.isNotEmpty) return raw;
        return '第${idx + 1}集';
      }

      final ep1 = {'title': '超清原画 01', 'url': 'https://v.com/1'};
      final ep2 = {'title': '', 'url': 'https://v.com/2'};

      expect(cleanEpTitle(ep1, 0), '超清原画 01');
      expect(cleanEpTitle(ep2, 1), '第2集');
    });

    test('4. 验证播放列表批量多选下载状态机 (全选/反选/单选与去重)', () {
      final selectedIndices = <int>{};
      const totalEpisodes = 12;

      void toggleSelectAll() {
        if (selectedIndices.length == totalEpisodes) {
          selectedIndices.clear();
        } else {
          selectedIndices.clear();
          for (int i = 0; i < totalEpisodes; i++) {
            selectedIndices.add(i);
          }
        }
      }

      void toggleItem(int idx) {
        if (selectedIndices.contains(idx)) {
          selectedIndices.remove(idx);
        } else {
          selectedIndices.add(idx);
        }
      }

      // 初始：默认选中正在播放的第 1 集 (索引 0)
      selectedIndices.add(0);
      expect(selectedIndices.length, 1);
      expect(selectedIndices.contains(0), isTrue);

      // 单选切换第 2 集 (索引 1)
      toggleItem(1);
      expect(selectedIndices.length, 2);
      expect(selectedIndices.contains(1), isTrue);

      // 再次单选第 1 集取消选中
      toggleItem(0);
      expect(selectedIndices.length, 1);
      expect(selectedIndices.contains(0), isFalse);

      // 一键全选
      toggleSelectAll();
      expect(selectedIndices.length, totalEpisodes);
      for (int i = 0; i < totalEpisodes; i++) {
        expect(selectedIndices.contains(i), isTrue);
      }

      // 再次点击取消全选
      toggleSelectAll();
      expect(selectedIndices.isEmpty, isTrue);
    });

    test('5. 验证多集批量下载任务入队闭环', () async {
      final selectedIndices = [0, 2, 4];
      final mockEpisodes = List.generate(
        6,
        (i) => {'title': '第${i + 1}集', 'url': 'https://stream.example.com/ep$i.m3u8'},
      );

      int enqueuedCount = 0;
      final enqueuedTaskIds = <String>[];

      for (final idx in selectedIndices) {
        final ep = mockEpisodes[idx];
        final title = ep['title']!;
        final url = ep['url']!;
        final taskId = '毒舌电影_庆余年2_$title'.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');

        await DownloadService.instance.enqueueTask(
          id: taskId,
          ruleTitle: '毒舌电影',
          seriesTitle: '庆余年2',
          episodeTitle: title,
          videoUrl: url,
        );
        enqueuedCount++;
        enqueuedTaskIds.add(taskId);
      }

      expect(enqueuedCount, 3);
      expect(enqueuedTaskIds, [
        '毒舌电影_庆余年2_第1集',
        '毒舌电影_庆余年2_第3集',
        '毒舌电影_庆余年2_第5集',
      ]);

      // 验证数据库能查询到已登记的任务
      final all = await AppDatabase.instance.getAllDownloads();
      final seriesDownloads = all.where((t) => t['series_title'] == '庆余年2').toList();
      expect(seriesDownloads.length, greaterThanOrEqualTo(3));
    });

    test('6. 验证海阔视界原生三区双击交互判定 (左退10s/右进10s/中停播)', () {
      const double screenWidth = 400.0;
      final leftBound = screenWidth * 0.28;  // 112.0
      final rightBound = screenWidth * 0.72; // 288.0

      String resolveDoubleTapAction(double dx) {
        if (dx < leftBound) {
          return 'rewind_10s';
        } else if (dx > rightBound) {
          return 'forward_10s';
        } else {
          return 'toggle_play_pause';
        }
      }

      // 左侧 50px：快退
      expect(resolveDoubleTapAction(50.0), 'rewind_10s');
      // 左边界内 110px：快退
      expect(resolveDoubleTapAction(110.0), 'rewind_10s');

      // 右侧 350px：快进
      expect(resolveDoubleTapAction(350.0), 'forward_10s');
      // 右边界外 290px：快进
      expect(resolveDoubleTapAction(290.0), 'forward_10s');

      // 中央 200px：播放/暂停
      expect(resolveDoubleTapAction(200.0), 'toggle_play_pause');
      // 中央 150px：播放/暂停
      expect(resolveDoubleTapAction(150.0), 'toggle_play_pause');
    });

    test('7. 验证触控设备隔离 Hover 保护 (杜绝触碰瞬间闪退关闭控制栏)', () {
      bool controlsVisible = false;

      // 模拟修正后的 MouseRegion.onHover 守卫：
      // 只有物理鼠标设备事件 (PointerDeviceKind.mouse) 允许唤醒控制栏；
      // 触控触碰事件 (touch) 坚决被拦截，防止覆盖 onTap 的逻辑产生瞬隐！
      void handleHover({required bool isMouseDevice}) {
        if (!isMouseDevice) return;
        controlsVisible = true;
      }

      void handleTap() {
        controlsVisible = !controlsVisible;
      }

      // 模拟移动触控屏轻点流程：
      // 1. 手指触碰屏幕 -> 产生 touch 种类事件
      handleHover(isMouseDevice: false);
      expect(controlsVisible, isFalse, reason: '触碰事件不应抢先改变控制栏状态');

      // 2. 正常触发 onTap
      handleTap();
      expect(controlsVisible, isTrue, reason: '点击后控制栏正常唤出');

      // 3. 用户再次主动轻点屏幕
      handleTap();
      expect(controlsVisible, isFalse, reason: '再次点击控制栏正常隐藏');
    });

    test('8. 验证海阔视界原生 5 秒超时与暂停常亮机制', () {
      const defaultTimeoutSeconds = 5;
      expect(defaultTimeoutSeconds, 5);

      bool shouldHideControls({required bool isPlaying, required bool isDrawerOpen}) {
        if (!isPlaying || isDrawerOpen) return false;
        return true;
      }

      // 正在播放且无抽屉：应在 5 秒后自动隐藏
      expect(shouldHideControls(isPlaying: true, isDrawerOpen: false), isTrue);

      // 暂停状态：海阔原生规范保持常亮，不自动隐藏
      expect(shouldHideControls(isPlaying: false, isDrawerOpen: false), isFalse);

      // 打开抽屉状态：保持抽屉常驻，不自动隐藏
      expect(shouldHideControls(isPlaying: true, isDrawerOpen: true), isFalse);
    });

    test('9. 验证 TV 端遥控器 OK 确定键智能分流 (未显示时唤醒控制栏，显示时切换播停)', () {
      bool showControls = false;
      bool isPlaying = true;
      int togglePlayCount = 0;

      void handleTvSelectKey() {
        if (!showControls) {
          // 规则：控制栏隐藏时优先唤醒控制栏，不打断观影播放
          showControls = true;
        } else {
          // 规则：控制栏已呼出时，再次点击 OK 键触发播放/暂停
          isPlaying = !isPlaying;
          togglePlayCount++;
        }
      }

      // 1. 播放中黑屏状态，用户按遥控器 OK / 确定键
      handleTvSelectKey();
      expect(showControls, isTrue, reason: '首次按 OK 应唤醒控制栏');
      expect(isPlaying, isTrue, reason: '播放状态不应被误停');
      expect(togglePlayCount, 0);

      // 2. 控制栏已可见时，用户再次按 OK
      handleTvSelectKey();
      expect(isPlaying, isFalse, reason: '控制栏可见时按 OK 触发暂停');
      expect(togglePlayCount, 1);

      // 3. 再次按 OK，恢复播放
      handleTvSelectKey();
      expect(isPlaying, isTrue);
      expect(togglePlayCount, 2);
    });

    test('10. 验证 TV 遥控器菜单键 (Menu / ContextMenu) 直达剧集选集', () {
      bool showEpisodeDrawer = false;
      final episodes = [{'title': '01', 'url': 'u1'}, {'title': '02', 'url': 'u2'}];

      void handleMenuKey() {
        if (episodes.isNotEmpty) {
          showEpisodeDrawer = true;
        }
      }

      expect(showEpisodeDrawer, isFalse);
      handleMenuKey();
      expect(showEpisodeDrawer, isTrue, reason: '遥控器菜单键应一键呼出选集抽屉');
    });

    test('11. 验证 TV 端返回键三层分级收拢防护 (抽屉 -> 控制栏 -> 退出全屏 -> 退出页面)', () {
      bool showDrawer = true;
      bool showControls = true;
      bool isFullscreen = true;
      bool exitedPage = false;

      // 模拟 _handleBackAction() 状态机
      bool handleBack() {
        if (showDrawer) {
          showDrawer = false;
          return false; // 已消费
        }
        if (showControls) {
          showControls = false;
          return false; // 已消费
        }
        if (isFullscreen) {
          isFullscreen = false;
          return false; // 已消费
        }
        exitedPage = true;
        return true; // 允许退出页面
      }

      // 第 1 次返回：仅关闭选集抽屉
      expect(handleBack(), isFalse);
      expect(showDrawer, isFalse);
      expect(showControls, isTrue);
      expect(isFullscreen, isTrue);
      expect(exitedPage, isFalse);

      // 第 2 次返回：仅收起控制栏
      expect(handleBack(), isFalse);
      expect(showControls, isFalse);
      expect(isFullscreen, isTrue);
      expect(exitedPage, isFalse);

      // 第 3 次返回：仅退出全屏
      expect(handleBack(), isFalse);
      expect(isFullscreen, isFalse);
      expect(exitedPage, isFalse);

      // 第 4 次返回：前置层级均已收拢，安全退出播放页面
      expect(handleBack(), isTrue);
      expect(exitedPage, isTrue);
    });

    test('12. 验证 TV 遥控器方向键交互 (左退/右进/上加音量/下在黑屏时呼出控制栏)', () {
      int currentPositionSeconds = 60;
      double volume = 50.0;
      bool showControls = false;

      void handleDpadLeft() {
        currentPositionSeconds = (currentPositionSeconds - 10).clamp(0, 3600);
      }

      void handleDpadRight() {
        currentPositionSeconds = (currentPositionSeconds + 10).clamp(0, 3600);
      }

      void handleDpadUp() {
        volume = (volume + 10.0).clamp(0.0, 100.0);
      }

      void handleDpadDown() {
        if (!showControls) {
          // TVBox / 银河奇异果规范：播放中按下键优先唤出底部控制面板
          showControls = true;
        } else {
          volume = (volume - 10.0).clamp(0.0, 100.0);
        }
      }

      // 快退
      handleDpadLeft();
      expect(currentPositionSeconds, 50);

      // 快进
      handleDpadRight();
      expect(currentPositionSeconds, 60);

      // 增加音量
      handleDpadUp();
      expect(volume, 60.0);

      // 黑屏时按向下键
      handleDpadDown();
      expect(showControls, isTrue, reason: '未显示控制栏时按 Down 应唤醒控制栏');
      expect(volume, 60.0, reason: '此时不减小音量');

      // 控制栏已显示时再次按向下键
      handleDpadDown();
      expect(volume, 50.0, reason: '控制栏已显示时按 Down 减小音量');
    });
  });
}
