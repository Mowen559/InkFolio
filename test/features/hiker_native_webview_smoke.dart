import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitType;

import 'package:deepcloud_mobile/core/engine/hiker_isolate_runner.dart';
import 'package:deepcloud_mobile/core/player/player_config.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:media_kit/media_kit.dart';
import 'package:flutter/services.dart' show ServicesBinding;
import 'package:flutter/widgets.dart';

import 'hiker_electron_corpus.dart';

/// Run as a Flutter app target so platform view plugins are registered.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SizedBox.shrink());
  final report = File(Platform.environment['HIKER_WEBVIEW_SMOKE_REPORT']!);
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    final marker = request.headers.value('x-hiker-smoke') ?? 'missing';
    request.response.headers.contentType = ContentType.html;
    request.response.write('''
<!doctype html><meta charset="utf-8"><main>initial</main>
<script>setTimeout(() => document.querySelector('main').textContent =
  ${jsonEncode('rendered-$marker')}, 400)</script>
''');
    await request.response.close();
  });
  final worker = HikerIsolateRunner(
    rule: HikerRule(
        id: 'native-webview', title: 'Native smoke', url: 'hiker://empty'),
  );
  try {
    await worker.initSandbox(currentUrl: worker.rule.url);
    final url = 'http://127.0.0.1:${server.port}/fixture';
    final items = await worker.executeCode('''
js:
var html = fcbw(${jsonEncode(url)}, {
  headers: {'X-Hiker-Smoke': 'header'},
  timeout: 10000,
  js: "document.documentElement.dataset.injected = 'yes'",
  checkJs: function() {
    return document.documentElement.dataset.injected === 'yes' &&
      document.querySelector('main').textContent.startsWith('rendered');
  }
});
setResult([{ title: pdfh(html, 'main&&Text') }]);
''');
    final result = items.isEmpty ? '' : items.first.title;
    final passed = result == 'rendered-header' &&
        worker.webViewRequests == 1 &&
        worker.webViewFailures == 0;
    await report.writeAsString('${jsonEncode({
          'nativeWebView': passed,
          'result': result,
          'requests': worker.webViewRequests,
          'failures': worker.webViewFailures,
        })}\n');
    worker.dispose();
    await worker.closed.timeout(const Duration(seconds: 30));
    if (passed) {
      final source = Platform.environment['HIKER_ELECTRON_DB'];
      if (source != null) {
        final playback = Platform.environment['HIKER_CORPUS_PLAYBACK'] == '1';
        if (playback) MediaKit.ensureInitialized();
        await runElectronCorpus(source,
            filterRule: Platform.environment['HIKER_CORPUS_RULE'],
            probeMedia: playback ? _probeMedia : null,
            onResult: (result) async {
          await report.writeAsString('${jsonEncode(result)}\n',
              mode: FileMode.append);
        });
      }
    }
    exitCode = passed ? 0 : 1;
  } catch (error, stack) {
    await report.writeAsString(
        '${jsonEncode({
              'error': error.toString(),
              'stack': stack.toString()
            })}\n',
        mode: FileMode.append);
    exitCode = 1;
  } finally {
    worker.dispose();
    await server.close(force: true);
    await ServicesBinding.instance
        .exitApplication(AppExitType.cancelable, exitCode);
  }
}

Future<Map<String, Object?>> _probeMedia(
  HikerPlaybackEntry stream,
  HikerNavKind kind,
) async {
  final uri = Uri.tryParse(stream.url);
  if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) {
    return {'status': 'unusable-media-url'};
  }
  final player =
      Player(configuration: buildDeepCloudPlayerConfiguration(muted: true));
  try {
    await player
        .open(
          Media(stream.url, httpHeaders: stream.headers),
        )
        .timeout(const Duration(seconds: 10));
    final watch = Stopwatch()..start();
    while (watch.elapsed < const Duration(seconds: 10)) {
      final state = player.state;
      if (state.position > const Duration(milliseconds: 500) &&
          (kind == HikerNavKind.audio || (state.width ?? 0) > 0)) {
        return {
          'status': 'decoded',
          'positionMs': state.position.inMilliseconds,
          'width': state.width,
          'height': state.height,
          'headerNames': stream.headers.keys.toList(),
        };
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return {
      'status': 'media-not-decoded',
      'headerNames': stream.headers.keys.toList()
    };
  } catch (error) {
    return {
      'status': 'media-open-error',
      'errorType': error.runtimeType.toString()
    };
  } finally {
    await player.dispose();
  }
}
