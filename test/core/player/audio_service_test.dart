import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/audio_service.dart';
import 'package:deepcloud_mobile/core/player/hiker_media_action.dart';
import 'package:deepcloud_mobile/core/player/local_media_proxy_service.dart';

void main() {
  group('AudioService 队列管理与模式测试', () {
    late AudioService service;

    setUp(() {
      service = AudioService();
      service.clearQueue();
    });

    test('循环模式顺次轮转 (cycleLoopMode)', () {
      service.setLoopMode(AudioLoopMode.sequence);
      expect(service.loopMode, AudioLoopMode.sequence);

      service.cycleLoopMode();
      expect(service.loopMode, AudioLoopMode.listLoop);

      service.cycleLoopMode();
      expect(service.loopMode, AudioLoopMode.singleLoop);

      service.cycleLoopMode();
      expect(service.loopMode, AudioLoopMode.shuffle);

      service.cycleLoopMode();
      expect(service.loopMode, AudioLoopMode.sequence);
    });

    test('队列操作: addToQueue, playNext 插队, reorderQueue, removeFromQueue', () {
      const t1 = AudioTrack(id: '1', title: '曲目1', url: 'https://example.com/1.mp3');
      const t2 = AudioTrack(id: '2', title: '曲目2', url: 'https://example.com/2.mp3');
      const t3 = AudioTrack(id: '3', title: '曲目3', url: 'https://example.com/3.mp3');

      service.addToQueue(t1);
      service.addToQueue(t2);
      expect(service.playlist.length, 2);
      expect(service.playlist[0].id, '1');
      expect(service.playlist[1].id, '2');

      // 插队：将 t3 插入为下一首
      service.playNext(t3);
      expect(service.playlist.length, 3);
      expect(service.playlist[1].id, '3');

      // 重排：将第 0 首移动到最后
      service.reorderQueue(0, 3);
      expect(service.playlist.map((t) => t.id).toList(), ['3', '2', '1']);

      // 移除指定歌曲
      service.removeFromQueue('2');
      expect(service.playlist.map((t) => t.id).toList(), ['3', '1']);

      // 清空队列
      service.clearQueue();
      expect(service.playlist.isEmpty, isTrue);
    });

    test('歌词同步与偏移微调 (adjustLyricOffset, resetLyricOffset)', () {
      const lrc = '''
[00:01.00]第一行歌词
[00:03.00]第二行歌词
[00:05.00]第三行歌词
''';
      service.setLyric(lrc);
      expect(service.parsedLyrics.length, 3);
      expect(service.lyricOffsetMs, 0);

      service.adjustLyricOffset(500);
      expect(service.lyricOffsetMs, 500);

      service.adjustLyricOffset(-200);
      expect(service.lyricOffsetMs, 300);

      service.resetLyricOffset();
      expect(service.lyricOffsetMs, 0);
    });

    test('听书正倒序与播完本集停止开关', () {
      expect(service.audiobookAscOrder, isTrue);
      service.setAudiobookAscOrder(false);
      expect(service.audiobookAscOrder, isFalse);

      expect(service.stopAfterCurrent, isFalse);
      service.setStopAfterCurrent(true);
      expect(service.stopAfterCurrent, isTrue);
    });

    test('未初始化播放器的 stop 与 seek 不会阻塞且快速返回', () async {
      await service.stop().timeout(const Duration(seconds: 1));
      await service.seek(const Duration(seconds: 5)).timeout(const Duration(seconds: 1));
      expect(service.currentTrack, isNull);
    });

    test('LocalMediaProxyService 并发 start 单飞返回一致端口', () async {
      final proxy = LocalMediaProxyService.instance;
      try {
        final ports = await Future.wait([
          proxy.start(preferredPort: 0),
          proxy.start(preferredPort: 0),
          proxy.start(preferredPort: 0),
        ]);
        expect(ports.toSet().length, 1);
        expect(ports.first, greaterThan(0));
      } finally {
        await proxy.stop();
      }
    });

    test('resolveHikerAudioSource 放行 LX 音源动态 .php 音频代理直链并继续拦截普通网页', () async {
      final lxProxy = await resolveHikerAudioSource(
        'http://audio-proxy.example/wy/wy.php?type=mp3&id=3446326232&level=exhigh',
        ruleTitle: '枕音',
      );
      expect(lxProxy, isNotNull);
      expect(lxProxy!.url, 'http://audio-proxy.example/wy/wy.php?type=mp3&id=3446326232&level=exhigh');

      final audioCtxProxy = await resolveHikerAudioSource(
        'http://audio-proxy.example/api/song.php?id=999',
        ruleTitle: '枕音',
        detailUrl: 'deepapp://zhenyin-music/detail?id=1&mediaType=audio',
      );
      expect(audioCtxProxy, isNotNull);

      final plainPhpPage = await resolveHikerAudioSource(
        'http://site.example/play.php?id=123',
        ruleTitle: '未知站点',
      );
      expect(plainPhpPage, isNull);

      final htmlPage = await resolveHikerAudioSource(
        'http://site.example/song.html?type=mp3',
        ruleTitle: '枕音',
        detailUrl: 'deepapp://zhenyin-music/detail?id=1&mediaType=audio',
      );
      expect(htmlPage, isNull);
    });
  });
}
