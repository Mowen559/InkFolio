import 'package:deepcloud_mobile/core/auth/cloud_invite_quota_service.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/cloud_invite_list_items.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('expired invite code with remaining uses shows 已过期 instead of 可用', (tester) async {
    const expired = InviteCodeEntry(
      id: 1,
      code: 'CVUG422P',
      adminIssued: true,
      maxUses: 50,
      usedCount: 41,
      grantStorageBytes: 0,
      inviterRewardBytes: 0,
      status: 1,
      expireAt: '2026-12-05T16:47:08',
    );
    expect(isInviteCodeExpired(expired, now: DateTime(2026, 12, 23)), isTrue);
    expect(isInviteCodeAvailable(expired, now: DateTime(2026, 12, 23)), isFalse);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InviteCodeRow(code: expired, onCopy: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('已过期'), findsOneWidget);
    expect(find.text('可用'), findsNothing);
    expect(find.text('已于 2026-12-05 过期'), findsOneWidget);
  });
}
