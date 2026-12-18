import 'package:deepcloud_mobile/core/together/together_invite_clipboard_parser.dart';
import 'package:deepcloud_mobile/core/together/together_party_codec.dart';
import 'package:deepcloud_mobile/core/together/together_models.dart';
import 'package:deepcloud_mobile/core/together/together_transport.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('提取完整永久口令并校验其签名', () {
    final token = createDcPartyInvite(DcPartyInvite(
      endPoint: 'syncplay.pl:8996',
      roomKey: generatePersistentRoomKey(),
      roomName: '一起看片',
      roomType: TogetherRoomType.video,
      controlMode: TogetherControlMode.hostOnly,
      ownerFingerprint: computeHostFingerprint(generateHostSecret()),
    ));

    final match = TogetherInviteClipboardParser.extract('加入房间：\n$token\n欢迎一起看');
    expect(match?.inviteCode, token);
    expect(match?.isPersistent, isTrue);
  });

  test('接受单独短码和邀请文本中的短码，忽略普通文本与歧义文本', () {
    expect(
        TogetherInviteClipboardParser.extract('AB12CD')?.inviteCode, 'AB12CD');
    expect(
      TogetherInviteClipboardParser.extract('一起听看房间口令：ab12cd，请复制加入')
          ?.inviteCode,
      'ab12cd',
    );
    expect(TogetherInviteClipboardParser.extract('会议房间编号 ABC123'), isNull);
    expect(
        TogetherInviteClipboardParser.extract('房间口令 AB12CD / CD34EF'), isNull);
  });

  test('拒绝损坏的永久口令', () {
    final token = createDcPartyInvite(DcPartyInvite(
      endPoint: 'syncplay.pl:8996',
      roomKey: generatePersistentRoomKey(),
      roomName: '一起听',
      roomType: TogetherRoomType.audio,
      controlMode: TogetherControlMode.hostOnly,
      ownerFingerprint: computeHostFingerprint(generateHostSecret()),
    ));
    final last = token.substring(token.length - 1);
    final damaged =
        '${token.substring(0, token.length - 1)}${last == 'A' ? 'B' : 'A'}';
    expect(TogetherInviteClipboardParser.extract(damaged), isNull);
  });
}
