import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/auth/cloud_github_oauth_service.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/cloud_github_login_button.dart';

void main() {
  test('generatePkcePair follows RFC 7636 S256 format', () {
    final pair = CloudGitHubOAuthService.generatePkcePair();
    expect(pair.verifier.length, greaterThanOrEqualTo(43));
    expect(pair.challenge.contains('='), isFalse);
    final expected = base64Url.encode(sha256.convert(ascii.encode(pair.verifier)).bytes).replaceAll('=', '');
    expect(pair.challenge, expected);
  });

  test('tryParseCallbackUri intercepts HTTPS backend and deepcloud scheme callbacks only', () {
    expect(
      CloudGitHubOAuthService.tryParseCallbackUri('https://github.com/login/oauth/authorize?client_id=x'),
      isNull,
    );

    final httpsCb = CloudGitHubOAuthService.tryParseCallbackUri(
      'https://mowen.cc.cd/api/v1/iam/auth/social/github/callback?code=abc&state=xyz',
    );
    expect(httpsCb, isNotNull);
    expect(httpsCb!.hasCode, isTrue);
    expect(httpsCb.code, 'abc');
    expect(httpsCb.state, 'xyz');

    final schemeCb = CloudGitHubOAuthService.tryParseCallbackUri(
      'deepcloud://auth/oidc/callback?provider=github&error=access_denied&error_description=cancelled',
    );
    expect(schemeCb, isNotNull);
    expect(schemeCb!.hasError, isTrue);
    expect(schemeCb.error, 'access_denied');
    expect(schemeCb.errorDescription, 'cancelled');
  });

  testWidgets('CloudGitHubLoginButton renders expected label and key', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CloudGitHubLoginButton(
            onSuccess: (_) {},
            onError: (_) {},
          ),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('cloud_auth_github_login_btn')), findsOneWidget);
    expect(find.byTooltip('使用 GitHub 登录'), findsOneWidget);
    expect(find.byType(CustomPaint), findsWidgets);
  });
}
