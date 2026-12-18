import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/together/together_models.dart';
import 'package:deepcloud_mobile/core/together/together_playback_coordinator.dart';
import 'package:deepcloud_mobile/core/together/together_room_service.dart';

void main() {
  test('computeCalibration 在 2.5s 防回跳窗口内仅对齐启停不反复 seek', () {
    final held = TogetherPlaybackCoordinator.computeCalibration(
      targetPosMs: 50000,
      currentPosMs: 10000,
      targetPlaying: true,
      currentPlaying: false,
      nowMs: 2000,
      seekHoldUntilMs: 4000,
    );
    expect(held.action, DriftCalibrationAction.none);
    expect(held.seekToMs, isNull);
    expect(held.togglePlaying, isTrue);

    final smallDrift = TogetherPlaybackCoordinator.computeCalibration(
      targetPosMs: 21000,
      currentPosMs: 20100,
      targetPlaying: true,
      currentPlaying: true,
      nowMs: 5000,
      seekHoldUntilMs: 4000,
    );
    expect(smallDrift.action, DriftCalibrationAction.none);
    expect(smallDrift.playbackRate, 1.0);

    final smoothFast = TogetherPlaybackCoordinator.computeCalibration(
      targetPosMs: 23000,
      currentPosMs: 20500,
      targetPlaying: true,
      currentPlaying: true,
      nowMs: 5000,
      seekHoldUntilMs: 4000,
    );
    expect(smoothFast.action, DriftCalibrationAction.rateCatchUp);
    expect(smoothFast.playbackRate, 1.15);

    final hardSeek = TogetherPlaybackCoordinator.computeCalibration(
      targetPosMs: 30000,
      currentPosMs: 20000,
      targetPlaying: true,
      currentPlaying: true,
      nowMs: 5000,
      seekHoldUntilMs: 4000,
    );
    expect(hardSeek.action, DriftCalibrationAction.seek);
    expect(hardSeek.seekToMs, 30000);
    expect(hardSeek.playbackRate, 1.0);
  });

  test('pickShareableMediaUrl 跳过本地回环代理并优先选择上游直链', () {
    expect(
      TogetherPlaybackCoordinator.pickShareableMediaUrl([
        'http://127.0.0.1:8899/proxy.m3u8',
        'https://cdn.example.com/quark/signed.mp4?expires=123',
      ]),
      'https://cdn.example.com/quark/signed.mp4?expires=123',
    );
  });

  test('成员切集原地替换已有视频舞台，不重复压栈 PlayerPage，且成员端处于锁定态', () async {
    final service = TogetherRoomService.forTesting(
      authProvider: () => (
        baseUrl: 'https://cloud.example.com',
        token: 'jwt-member',
        userId: 'u_member',
        nickname: '成员',
        avatar: '',
        isLoggedIn: true,
      ),
    );
    TogetherMediaItem? replacedMedia;
    Duration? replacedPos;
    var openedCount = 0;

    final coordinator = TogetherPlaybackCoordinator.forTesting(
      roomService: service,
      onOpenVideoStage: (_, __) => openedCount++,
    );
    coordinator.ensureStarted();

    final token = coordinator.registerVideoStage(
      isPlaying: () => true,
      currentPositionMs: () => 1000,
      seek: (_) async {},
      play: () async {},
      pause: () async {},
      setRate: (_) async {},
      replaceInPlace: (media, pos) async {
        replacedMedia = media;
        replacedPos = pos;
      },
    );
    addTearDown(() => coordinator.unregisterVideoStage(token));

    service.applyRoomStatePayload({
      'room': {
        'roomId': 'r_v1',
        'roomName': '电影房',
        'ownerId': 'u_host',
        'ownerName': '房主',
        'roomType': 'VIDEO',
        'controlPolicy': 'HOST_ONLY',
        'memberCount': 2,
      },
      'currentTrack': {
        'trackId': 't1',
        'title': '测试电影',
        'playUrl': 'https://cdn.example.com/v1.mp4',
        'mediaKind': 'VIDEO',
      },
      'currentPosition': 15000,
      'isPlaying': true,
      'mediaSeq': 1,
    });
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(coordinator.isMemberControlLocked, isTrue);
    expect(openedCount, 0);
    expect(replacedMedia?.title, '测试电影');
    expect(replacedPos, const Duration(milliseconds: 15000));

    // 暂停跟播后解锁本地播控
    service.setFollowHost(false);
    expect(coordinator.isMemberControlLocked, isFalse);
  });

  test('同一房间按当前 mediaKind 在视频和音频舞台间切换，不受旧 roomType 限制', () async {
    final service = TogetherRoomService.forTesting(
      authProvider: () => (
        baseUrl: 'https://cloud.example.com',
        token: 'jwt-member',
        userId: 'u_member',
        nickname: '成员',
        avatar: '',
        isLoggedIn: true,
      ),
    );
    var videoOpens = 0;
    var audioOpens = 0;
    final coordinator = TogetherPlaybackCoordinator.forTesting(
      roomService: service,
      onOpenVideoStage: (_, __) => videoOpens++,
      onOpenAudioStage: () => audioOpens++,
    );

    service.applyRoomStatePayload({
      'room': {
        'roomId': 'r_cross_media',
        'ownerId': 'u_host',
        'roomType': 'AUDIO'
      },
      'currentTrack': {
        'trackId': 'video_1',
        'title': '视频',
        'playUrl': 'https://cdn.example.com/video.m3u8',
        'mediaKind': 'VIDEO',
      },
      'currentPosition': 12000,
      'isPlaying': true,
      'mediaSeq': 1,
    });
    coordinator.ensureStarted();
    expect(service.currentRoom?.roomId, 'r_cross_media');
    expect(service.currentRoom?.roomType, TogetherRoomType.video);
    await coordinator.openCurrentRoomMedia();
    expect(videoOpens, 1);

    service.applyRoomStatePayload({
      'room': {
        'roomId': 'r_cross_media',
        'ownerId': 'u_host',
        'roomType': 'VIDEO'
      },
      'currentTrack': {
        'trackId': 'audio_1',
        'title': '音频',
        'playUrl': 'https://cdn.example.com/audio.mp3',
        'mediaKind': 'AUDIO',
      },
      'currentPosition': 34000,
      'isPlaying': true,
      'mediaSeq': 2,
    });
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(service.currentRoom?.roomId, 'r_cross_media');
    expect(service.currentRoom?.roomType, TogetherRoomType.audio);
    expect(videoOpens, 1);
    expect(audioOpens, 1);
  });
}
