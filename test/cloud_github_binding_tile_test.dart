import 'package:deepcloud_mobile/core/auth/cloud_auth_service.dart';
import 'package:deepcloud_mobile/core/auth/cloud_github_oauth_service.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/cloud_github_binding_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Widget wrap(Widget child) => MaterialApp(
        home: Scaffold(body: Padding(padding: const EdgeInsets.all(16), child: child)),
      );

  testWidgets('unbound state binds GitHub and updates display', (tester) async {
    await tester.pumpWidget(wrap(
      CloudGitHubBindingTile(
        auth: CloudAuthService.instance,
        loadBindings: () async => const [],
        bindHandler: () async => const SocialBindingInfo(
          provider: 'github',
          email: 'octocat@github.com',
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('GitHub 账号'), findsOneWidget);
    expect(find.textContaining('未绑定'), findsOneWidget);
    expect(find.byKey(const ValueKey('github_binding_bind_btn')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('github_binding_bind_btn')));
    await tester.pumpAndSettle();

    expect(find.text('已绑定 · octocat@github.com'), findsOneWidget);
    expect(find.byKey(const ValueKey('github_binding_unbind_btn')), findsOneWidget);
  });

  testWidgets('bound state requires confirmation before unbinding', (tester) async {
    var unboundCalled = false;
    await tester.pumpWidget(wrap(
      CloudGitHubBindingTile(
        auth: CloudAuthService.instance,
        loadBindings: () async => const [
          SocialBindingInfo(provider: 'github', email: 'dev@example.com'),
        ],
        unbindHandler: () async {
          unboundCalled = true;
        },
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('已绑定 · dev@example.com'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('github_binding_unbind_btn')));
    await tester.pumpAndSettle();

    expect(find.text('解绑 GitHub 账号'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(unboundCalled, isFalse);
    expect(find.text('已绑定 · dev@example.com'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('github_binding_unbind_btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认解绑'));
    await tester.pumpAndSettle();

    expect(unboundCalled, isTrue);
    expect(find.textContaining('未绑定'), findsOneWidget);
  });

  testWidgets('error state displays retry button and recovers', (tester) async {
    var attempts = 0;
    await tester.pumpWidget(wrap(
      CloudGitHubBindingTile(
        auth: CloudAuthService.instance,
        loadBindings: () async {
          attempts++;
          if (attempts == 1) throw Exception('网络超时');
          return const [SocialBindingInfo(provider: 'github', email: 'ok@github.com')];
        },
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('github_binding_retry_btn')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('github_binding_retry_btn')));
    await tester.pumpAndSettle();

    expect(find.text('已绑定 · ok@github.com'), findsOneWidget);
  });
}
