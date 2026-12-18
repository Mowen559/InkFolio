import 'dart:async';

import 'package:deepcloud_mobile/core/auth/cloud_auth_service.dart';
import 'package:deepcloud_mobile/core/bootstrap/app_startup_coordinator.dart';
import 'package:deepcloud_mobile/presentation/components/app_startup_gate.dart';
import 'package:deepcloud_mobile/presentation/components/cloud_login_gate.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final auth = CloudAuthService.instance;

  tearDown(() {
    auth.setSessionForTesting(
      loggedIn: false,
      hasLoggedInOnce: false,
      offlineGuestMode: false,
      sessionHydrated: true,
    );
  });

  testWidgets('holds the login gate until local session restore completes', (
    tester,
  ) async {
    final coordinator = AppStartupCoordinator();
    addTearDown(coordinator.dispose);
    final preparation = Completer<void>();
    auth.setSessionForTesting(loggedIn: false, sessionHydrated: false);
    final initialization = coordinator.initialize(() => preparation.future);

    await tester.pumpWidget(_testApp(coordinator));
    expect(find.text('正在准备本地数据…'), findsOneWidget);
    expect(find.text('home'), findsNothing);
    expect(find.text('登录'), findsNothing);

    auth.setSessionForTesting(
      loggedIn: true,
      hasLoggedInOnce: true,
      sessionHydrated: true,
      notify: true,
    );
    preparation.complete();
    await initialization;
    await tester.pump();

    expect(find.text('home'), findsOneWidget);
    expect(find.text('登录'), findsNothing);
  });

  testWidgets('shows a retry action after startup failure', (tester) async {
    final coordinator = AppStartupCoordinator();
    addTearDown(coordinator.dispose);
    var attempts = 0;
    final initialization = coordinator.initialize(() async {
      attempts++;
      if (attempts == 1) throw StateError('database unavailable');
      auth.setSessionForTesting(
        loggedIn: true,
        hasLoggedInOnce: true,
        sessionHydrated: true,
        notify: true,
      );
    });
    await initialization;

    await tester.pumpWidget(_testApp(coordinator));
    expect(find.text('本地服务未能启动，数据未被更改。'), findsOneWidget);
    await tester.tap(find.text('重新尝试'));
    await tester.pumpAndSettle();

    expect(attempts, 2);
    expect(find.text('home'), findsOneWidget);
  });
}

Widget _testApp(AppStartupCoordinator coordinator) => MaterialApp(
      home: AppStartupGate(
        coordinator: coordinator,
        onRetry: coordinator.retry,
        child: const CloudLoginGate(child: Text('home')),
      ),
    );
