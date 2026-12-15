import 'dart:async';
import 'together_models.dart';

enum TogetherTransportMode {
  syncplay,
  cloud;

  static TogetherTransportMode parse(dynamic raw) {
    final text = raw?.toString().trim().toLowerCase() ?? '';
    return text == 'syncplay' ? TogetherTransportMode.syncplay : TogetherTransportMode.cloud;
  }

  String get apiValue => this == TogetherTransportMode.syncplay ? 'SYNCPLAY' : 'CLOUD';
  String get label => this == TogetherTransportMode.syncplay ? '固定私人房' : '公开大厅房';
}

enum TogetherControlMode {
  hostOnly,
  coControl;

  static TogetherControlMode parse(dynamic raw) {
    final text = raw?.toString().trim().toUpperCase() ?? '';
    return text == 'CO_CONTROL' ? TogetherControlMode.coControl : TogetherControlMode.hostOnly;
  }

  String get apiValue => this == TogetherControlMode.coControl ? 'CO_CONTROL' : 'HOST_ONLY';
  String get label => this == TogetherControlMode.coControl ? '协同共控' : '仅房主控播';
}

class TogetherConnectParams {
  final TogetherRoomInfo room;
  final String nickname;
  final String userId;
  final String endpoint;
  final bool isHost;
  final String hostSecret;
  final String ownerFingerprint;
  final TogetherControlMode controlMode;

  const TogetherConnectParams({
    required this.room,
    required this.nickname,
    required this.userId,
    this.endpoint = '',
    this.isHost = false,
    this.hostSecret = '',
    this.ownerFingerprint = '',
    this.controlMode = TogetherControlMode.hostOnly,
  });
}

sealed class TogetherTransportEvent {
  const TogetherTransportEvent();
}

class TogetherConnectionChangedEvent extends TogetherTransportEvent {
  final bool connected;
  const TogetherConnectionChangedEvent(this.connected);
}

class TogetherRawStompEvent extends TogetherTransportEvent {
  final String destination;
  final Map<String, dynamic> body;
  const TogetherRawStompEvent(this.destination, this.body);
}

class TogetherStateSyncEvent extends TogetherTransportEvent {
  final int positionMs;
  final bool isPlaying;
  final bool doSeek;
  final String senderName;
  final bool fromHost;
  const TogetherStateSyncEvent({
    required this.positionMs,
    required this.isPlaying,
    required this.doSeek,
    required this.senderName,
    required this.fromHost,
  });
}

class TogetherMediaSwitchedEvent extends TogetherTransportEvent {
  final TogetherMediaItem media;
  const TogetherMediaSwitchedEvent(this.media);
}

class TogetherMembersUpdatedEvent extends TogetherTransportEvent {
  final List<TogetherMember> members;
  final String? ownerName;
  const TogetherMembersUpdatedEvent(this.members, {this.ownerName});
}

class TogetherChatReceivedEvent extends TogetherTransportEvent {
  final TogetherChatMessage message;
  const TogetherChatReceivedEvent(this.message);
}

class TogetherTransportClosedEvent extends TogetherTransportEvent {
  final String reason;
  const TogetherTransportClosedEvent(this.reason);
}

class TogetherTransportNoticeEvent extends TogetherTransportEvent {
  final String message;
  final bool isError;
  const TogetherTransportNoticeEvent(this.message, {this.isError = false});
}

/// 端侧协同「一起听/看」中立传输通道接口（统一云端 STOMP 与无状态 Syncplay 中继）
abstract class TogetherTransportAdapter {
  TogetherTransportMode get mode;
  bool get isConnected;
  Stream<TogetherTransportEvent> get events;

  Future<void> connect(TogetherConnectParams params);
  Future<void> disconnect();

  Future<bool> publishPlayback({
    required String action,
    required int positionMs,
    required bool playing,
    bool force = false,
  });

  Future<bool> switchMedia(TogetherMediaItem media, {int positionMs = 0, bool playing = false});
  Future<bool> sendChat(String content);
  Future<bool> kickMember(String targetName);
  Future<void> closeRoom();
}
