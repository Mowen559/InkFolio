import 'package:flutter/services.dart';
import '../market/rule_clipboard_detector.dart';
import 'together_models.dart';
import 'together_playback_coordinator.dart';
import 'together_room_service.dart';
import 'together_transport.dart';

class TogetherDslBridge {
  static Future<Map<String, dynamic>> executeHostQuery(Map<String, dynamic> step) async {
    final service = TogetherRoomService.instance;
    final coordinator = TogetherPlaybackCoordinator.instance;
    coordinator.ensureStarted();

    final action = '${step['action'] ?? 'snapshot'}'.trim();
    bool ok = true;

    switch (action) {
      case 'snapshot':
        await service.ensureBookmarksLoaded();
        return {'ok': true, ...service.toSnapshotMap()};
      case 'list':
        await service.listRooms();
        break;
      case 'listBookmarks':
        await service.ensureBookmarksLoaded(force: true);
        break;
      case 'create':
        final isPublicLobby = step['publicLobby'] == true;
        final persistentFlag = isPublicLobby ? false : (step['persistent'] == true);
        final created = await service.createRoom(
          roomName: '${step['roomName'] ?? ''}',
          roomType: TogetherRoomType.parse(step['roomType']),
          initialTrack: step['track'] is Map ? Map<String, dynamic>.from(step['track'] as Map) : null,
          persistent: persistentFlag,
          controlMode: TogetherControlMode.parse(step['controlMode']),
        );
        ok = created != null;
        break;
      case 'join':
        final joined = await service.joinRoom('${step['roomId'] ?? ''}');
        ok = joined != null;
        break;
      case 'joinByInvite':
        final rawCode = '${step['inviteCode'] ?? step['code'] ?? ''}';
        final share = service.roomShares.where((s) => s.inviteToken == rawCode.trim()).firstOrNull;
        if (share != null && share.memberCount >= share.maxMembers) {
          service.clearError();
          return {'ok': false, 'error': '房间人数已满（最多 ${share.maxMembers} 人）', ...service.toSnapshotMap()};
        }
        final joined = await service.joinByInvite(rawCode);
        ok = joined != null;
        break;
      case 'enterBookmark':
        final entered = await service.enterBookmark('${step['bookmarkId'] ?? step['roomKey'] ?? ''}');
        ok = entered != null;
        break;
      case 'deleteBookmark':
        await service.deleteBookmark('${step['bookmarkId'] ?? step['roomKey'] ?? ''}');
        break;
      case 'pinBookmark':
        await service.togglePinBookmark('${step['bookmarkId'] ?? step['roomKey'] ?? ''}');
        break;
      case 'renameBookmark':
        await service.renameBookmark(
          '${step['bookmarkId'] ?? step['roomKey'] ?? ''}',
          '${step['roomName'] ?? step['name'] ?? ''}',
        );
        break;
      case 'copyBookmarkInvite':
        final token = '${step['inviteToken'] ?? ''}'.trim();
        ok = token.isNotEmpty;
        if (ok) {
          RuleClipboardDetector.instance.markAsExported(token);
          await Clipboard.setData(ClipboardData(text: token));
        }
        break;
      case 'setRelayEndpoint':
        ok = await service.saveRelayEndpoint(
          '${step['endpoint'] ?? ''}',
          defaultControl: step['controlMode'] != null ? TogetherControlMode.parse(step['controlMode']) : null,
        );
        break;
      case 'retryRuleLocator':
        ok = await service.tryResolveCurrentMediaViaRuleLocator(userTriggered: true);
        break;
      case 'leave':
        await service.leaveRoom();
        break;
      case 'close':
        ok = await service.closeRoom();
        break;
      case 'createInvite':
        final shareText = await service.buildInviteShareText();
        ok = shareText != null && shareText.isNotEmpty;
        if (ok) {
          RuleClipboardDetector.instance.markAsExported(shareText);
          await Clipboard.setData(ClipboardData(text: shareText));
        }
        break;
      case 'publishShare':
        ok = await service.publishRoomShare();
        break;
      case 'revokeShare':
        ok = await service.revokeRoomShare();
        break;
      case 'syncActiveMedia':
        ok = await service.syncActiveMediaToRoom();
        break;
      case 'hostPlayback':
        ok = await service.hostPlayback(
          action: '${step['playbackAction'] ?? step['command'] ?? 'SYNC'}'.toUpperCase(),
          positionMs: (step['positionMs'] as num?)?.toInt(),
          playing: step['playing'] is bool ? step['playing'] as bool : null,
        );
        break;
      case 'next':
        ok = await service.nextTrack();
        break;
      case 'jump':
        ok = await service.jumpToTrack('${step['trackId'] ?? ''}');
        break;
      case 'sendChat':
        ok = await service.sendChat('${step['content'] ?? ''}');
        break;
      case 'toggleFollow':
        final nextFollow = step['follow'] is bool ? step['follow'] as bool : !service.followHost;
        service.setFollowHost(nextFollow);
        break;
      case 'openActiveStage':
        ok = await coordinator.openCurrentRoomMedia();
        break;
      case 'ensureDefault':
        final rawType = '${step['roomType'] ?? ''}'.trim().toUpperCase();
        final pref = rawType == 'VIDEO'
            ? TogetherRoomType.video
            : (rawType == 'AUDIO' ? TogetherRoomType.audio : null);
        final ensured = await service.ensureDefaultRoomAndSync(preferredType: pref);
        ok = ensured != null;
        break;
      case 'kickMember':
        ok = await service.kickMember('${step['memberName'] ?? step['userId'] ?? ''}');
        break;
      case 'setControlMode':
        service.toggleControlMode();
        break;
      case 'clearNotice':
        service.clearError();
        break;
      default:
        return {'ok': false, 'error': '未知 togetherRoom 指令: $action', ...service.toSnapshotMap()};
    }

    return {
      'ok': ok,
      'error': service.lastError ?? '',
      ...service.toSnapshotMap(),
    };
  }
}
