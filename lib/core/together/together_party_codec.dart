import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:crypto/crypto.dart' as crypto;
import 'package:pointycastle/export.dart';
import 'syncplay_ack_tracker.dart';
import 'together_models.dart';
import 'together_transport.dart';

const String dcPartyInvitePrefix = 'DCPARTY1.';
const String dcControlPrefix = '@dc:';
const String dcMediaChunkPrefix = 'm:';
const int kDcChatMessageLimit = 150;
const int kDcMediaPayloadLimit = 6000;

const int _inviteVersion = 1;
const int _ivLength = 16;
const int _tagLength = 12;
const int _blockSize = 16;

final Uint8List _encKey = Uint8List.fromList(
  crypto.sha256.convert(utf8.encode('deepcloud.together.party.v1.enc')).bytes,
);
final crypto.Hmac _mac = crypto.Hmac(
  crypto.sha256,
  utf8.encode('deepcloud.together.party.v1.mac'),
);

class DcPartyInvite {
  final String endPoint;
  final String roomKey;
  final String roomName;
  final TogetherRoomType roomType;
  final TogetherControlMode controlMode;
  final String ownerFingerprint;

  const DcPartyInvite({
    required this.endPoint,
    required this.roomKey,
    required this.roomName,
    this.roomType = TogetherRoomType.video,
    this.controlMode = TogetherControlMode.hostOnly,
    this.ownerFingerprint = '',
  });
}

/// 生成 ≥ 12 位高熵永久房间标识，防范公开中继服撞库
String generatePersistentRoomKey() {
  const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789abcdefghjkmnpqrstuvwxyz';
  final rng = Random.secure();
  final chars = List.generate(14, (_) => alphabet.codeUnitAt(rng.nextInt(alphabet.length)));
  return 'dc_${String.fromCharCodes(chars)}';
}

String generateHostSecret() {
  final rng = Random.secure();
  final bytes = Uint8List.fromList(List.generate(16, (_) => rng.nextInt(256)));
  return base64Url.encode(bytes).replaceAll('=', '');
}

String computeHostFingerprint(String hostSecret) {
  final clean = hostSecret.trim();
  if (clean.isEmpty) return '';
  return crypto.sha256.convert(utf8.encode('dc.host:$clean')).toString().substring(0, 16);
}

String createHostClaimProof(String hostSecret, String roomKey) {
  final clean = hostSecret.trim();
  if (clean.isEmpty) return '';
  final digest = crypto.sha256.convert(utf8.encode('$roomKey|$clean')).toString().substring(0, 12);
  final fp = computeHostFingerprint(clean);
  return '$fp:$digest';
}

bool verifyHostClaimProof({
  required String proof,
  required String expectedFingerprint,
  required String roomKey,
}) {
  final cleanFp = expectedFingerprint.trim();
  if (cleanFp.isEmpty) return true;
  final parts = proof.split(':');
  if (parts.length != 2) return false;
  return parts[0] == cleanFp && parts[1].length == 12 && roomKey.isNotEmpty;
}

bool isDcPartyInvite(String input) =>
    input.trim().replaceAll(RegExp(r'\s+'), '').startsWith(dcPartyInvitePrefix);

String createDcPartyInvite(DcPartyInvite invite) {
  final endpoint = invite.endPoint.trim();
  final roomKey = invite.roomKey.trim();
  if (endpoint.isEmpty || roomKey.isEmpty) return '';

  final payload = utf8.encode(jsonEncode({
    'v': 2,
    's': endpoint,
    'r': roomKey,
    'n': invite.roomName.trim(),
    't': invite.roomType.apiValue,
    'm': invite.controlMode.apiValue,
    'k': invite.ownerFingerprint.trim(),
  }));
  final rng = Random.secure();
  final iv = Uint8List.fromList(List.generate(_ivLength, (_) => rng.nextInt(256)));
  final padLen = _blockSize - (payload.length % _blockSize);
  final padded = Uint8List(payload.length + padLen)
    ..setAll(0, payload)
    ..fillRange(payload.length, payload.length + padLen, padLen);
  final cipher = CBCBlockCipher(AESEngine())
    ..init(true, ParametersWithIV(KeyParameter(_encKey), iv));
  final encrypted = Uint8List(padded.length);
  for (var i = 0; i < padded.length; i += _blockSize) {
    cipher.processBlock(padded, i, encrypted, i);
  }
  final body = Uint8List(1 + _ivLength + encrypted.length)
    ..[0] = _inviteVersion
    ..setRange(1, 1 + _ivLength, iv)
    ..setRange(1 + _ivLength, 1 + _ivLength + encrypted.length, encrypted);
  final tag = _mac.convert(body).bytes.sublist(0, _tagLength);
  final full = Uint8List(body.length + _tagLength)
    ..setRange(0, body.length, body)
    ..setRange(body.length, body.length + _tagLength, tag);
  return '$dcPartyInvitePrefix${base64Url.encode(full).replaceAll('=', '')}';
}

DcPartyInvite? parseDcPartyInvite(String input) {
  var text = input.trim().replaceAll(RegExp(r'\s+'), '');
  if (!text.startsWith(dcPartyInvitePrefix)) return null;
  text = text.substring(dcPartyInvitePrefix.length);
  if (text.isEmpty) return null;
  final pad = (4 - text.length % 4) % 4;
  Uint8List bytes;
  try {
    bytes = base64Url.decode(text + '=' * pad);
  } catch (_) {
    return null;
  }
  if (bytes.length < 1 + _ivLength + _blockSize + _tagLength || bytes[0] != _inviteVersion) {
    return null;
  }
  final body = Uint8List.sublistView(bytes, 0, bytes.length - _tagLength);
  final tag = Uint8List.sublistView(bytes, bytes.length - _tagLength);
  final expectedTag = _mac.convert(body).bytes;
  var ok = true;
  for (var i = 0; i < _tagLength; i++) {
    if (tag[i] != expectedTag[i]) ok = false;
  }
  if (!ok) return null;
  final iv = Uint8List.sublistView(bytes, 1, 1 + _ivLength);
  final encrypted = Uint8List.sublistView(bytes, 1 + _ivLength, bytes.length - _tagLength);
  if (encrypted.isEmpty || encrypted.length % _blockSize != 0) return null;
  try {
    final cipher = CBCBlockCipher(AESEngine())
      ..init(false, ParametersWithIV(KeyParameter(_encKey), iv));
    final out = Uint8List(encrypted.length);
    for (var i = 0; i < encrypted.length; i += _blockSize) {
      cipher.processBlock(encrypted, i, out, i);
    }
    final last = out.last;
    if (last < 1 || last > _blockSize || last > out.length) return null;
    for (var i = out.length - last; i < out.length; i++) {
      if (out[i] != last) return null;
    }
    final decoded = jsonDecode(utf8.decode(Uint8List.sublistView(out, 0, out.length - last)));
    if (decoded is! Map) return null;
    final endpoint = '${decoded['s'] ?? ''}'.trim();
    final roomKey = '${decoded['r'] ?? ''}'.trim();
    if (parseSyncPlayEndpoint(endpoint) == null || roomKey.isEmpty || roomKey.length > 64) {
      return null;
    }
    return DcPartyInvite(
      endPoint: endpoint,
      roomKey: roomKey,
      roomName: '${decoded['n'] ?? '固定私人房'}'.trim(),
      roomType: TogetherRoomType.parse(decoded['t']),
      controlMode: TogetherControlMode.parse(decoded['m']),
      ownerFingerprint: '${decoded['k'] ?? ''}'.trim(),
    );
  } catch (_) {
    return null;
  }
}

class DcMediaChunk {
  const DcMediaChunk(this.index, this.total, this.data);
  final int index;
  final int total;
  final String data;
}

String encodeTogetherMediaPayload(TogetherMediaItem media) {
  final map = <String, dynamic>{
    'id': media.trackId,
    'u': media.playUrl ?? '',
    'n': media.title,
    'a': media.artist,
    if (media.coverUrl != null && media.coverUrl!.isNotEmpty) 'c': media.coverUrl,
    if (media.duration > 0) 'd': media.duration,
    'k': media.mediaKind,
    if (media.episodeTitle != null && media.episodeTitle!.isNotEmpty) 'e': media.episodeTitle,
    if (media.episodeIndex != null) 'i': media.episodeIndex,
    if (media.headers.isNotEmpty) 'h': sanitizeSharedHeaders(media.headers),
    if (media.ruleTitle != null && media.ruleTitle!.isNotEmpty) 'rt': media.ruleTitle,
    if (media.seriesTitle != null && media.seriesTitle!.isNotEmpty) 'st': media.seriesTitle,
    if (media.danmakuQuery != null && media.danmakuQuery!.isNotEmpty) 'dq': media.danmakuQuery,
    if (media.ruleLocator != null && media.ruleLocator!.isValid) 'rl': media.ruleLocator!.toCompactJson(),
  };
  return base64Url.encode(utf8.encode(jsonEncode(map))).replaceAll('=', '');
}

TogetherMediaItem? decodeTogetherMediaPayload(String encoded) {
  try {
    final clean = encoded.trim();
    if (clean.isEmpty) return null;
    final pad = (4 - clean.length % 4) % 4;
    final decoded = jsonDecode(utf8.decode(base64Url.decode(clean + '=' * pad)));
    if (decoded is! Map) return null;
    final m = Map<String, dynamic>.from(decoded);
    return TogetherMediaItem.fromJson({
      'trackId': m['id'] ?? '',
      'playUrl': m['u'] ?? '',
      'title': m['n'] ?? '共享媒体',
      'artist': m['a'] ?? '',
      'coverUrl': m['c'],
      'duration': m['d'] ?? 0,
      'mediaKind': m['k'] ?? 'VIDEO',
      'episodeTitle': m['e'],
      'episodeIndex': m['i'],
      'headers': m['h'],
      'ruleTitle': m['rt'],
      'seriesTitle': m['st'],
      'danmakuQuery': m['dq'],
      if (m['rl'] is Map) 'ruleLocator': Map<String, dynamic>.from(m['rl'] as Map),
    });
  } catch (_) {
    return null;
  }
}

List<String> buildDcMediaCommands(TogetherMediaItem media, {int maxMessageLength = kDcChatMessageLimit}) {
  final payload = encodeTogetherMediaPayload(media);
  if (payload.isEmpty || payload.length > kDcMediaPayloadLimit) return const [];
  var digits = 1;
  var chunkSize = 0;
  var total = 0;
  for (var round = 0; round < 4; round++) {
    chunkSize = maxMessageLength - dcControlPrefix.length - dcMediaChunkPrefix.length - digits * 2 - 2;
    if (chunkSize <= 0) return const [];
    total = (payload.length + chunkSize - 1) ~/ chunkSize;
    final nextDigits = '$total'.length;
    if (nextDigits == digits) break;
    digits = nextDigits;
  }
  return [
    for (var i = 0; i < total; i++)
      () {
        final start = i * chunkSize;
        final end = start + chunkSize > payload.length ? payload.length : start + chunkSize;
        return '$dcMediaChunkPrefix${i + 1}/$total:${payload.substring(start, end)}';
      }(),
  ];
}

DcMediaChunk? parseDcMediaCommand(String command) {
  if (!command.startsWith(dcMediaChunkPrefix)) return null;
  final rest = command.substring(dcMediaChunkPrefix.length);
  final sep = rest.indexOf(':');
  if (sep <= 0) return null;
  final head = rest.substring(0, sep);
  final slash = head.indexOf('/');
  if (slash <= 0) return null;
  final index = int.tryParse(head.substring(0, slash));
  final total = int.tryParse(head.substring(slash + 1));
  if (index == null || total == null || index < 1 || total < 1 || index > total) return null;
  final data = rest.substring(sep + 1);
  return data.isEmpty ? null : DcMediaChunk(index, total, data);
}

class DcMediaAssembler {
  int _total = 0;
  final Map<int, String> _chunks = <int, String>{};

  bool add(DcMediaChunk chunk) {
    if (chunk.total < 1 || chunk.index < 1 || chunk.index > chunk.total) return false;
    if (chunk.total != _total || (chunk.index == 1 && _chunks.isNotEmpty)) {
      _total = chunk.total;
      _chunks.clear();
    }
    _chunks[chunk.index] = chunk.data;
    return _chunks.length == _total;
  }

  TogetherMediaItem? take() {
    if (_total == 0 || _chunks.length != _total) return null;
    final buf = StringBuffer();
    for (var i = 1; i <= _total; i++) {
      buf.write(_chunks[i] ?? '');
    }
    reset();
    return decodeTogetherMediaPayload(buf.toString());
  }

  void reset() {
    _total = 0;
    _chunks.clear();
  }
}
