import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/player/audio_service.dart';
import 'package:deepcloud_mobile/core/router/hiker_action.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_image.dart';
import 'package:deepcloud_mobile/presentation/pages/detail_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart' show MediaKit;
import 'package:media_kit_video/media_kit_video.dart';

Future<T> _waitFor<T>(String label, T? Function() read) async {
  final watch = Stopwatch()..start();
  while (watch.elapsed < const Duration(seconds: 22)) {
    final value = read();
    if (value != null) return value;
    await Future<void>.delayed(const Duration(milliseconds: 60));
  }
  throw StateError('Timed out: $label');
}

T? _find<T>(T? Function(Element) select) {
  T? result;
  void walk(Element element) {
    if (result != null) return;
    result = select(element);
    if (result == null) element.visitChildren(walk);
  }

  final root = WidgetsBinding.instance.rootElement;
  if (root != null) walk(root);
  return result;
}

Element? _text(String text) => _find((element) {
      final widget = element.widget;
      return widget is Text &&
              (widget.data ?? widget.textSpan?.toPlainText()) == text
          ? element
          : null;
    });

Future<void> _tap(String text) async {
  final element = await _waitFor(text, () => _text(text));
  VoidCallback? tap;
  element.visitAncestorElements((ancestor) {
    final widget = ancestor.widget;
    if (widget is InkWell) tap = widget.onTap;
    if (widget is GestureDetector) tap = widget.onTap;
    return tap == null;
  });
  if (tap == null) throw StateError('No click handler for $text');
  tap!();
}

/// Run with the Windows Flutter runner so QuickJS, WebView2 and mpv are registered.
/// HIKER_PLAYBACK_FIXTURES points to generated video.m3u8 (AES-128, key.bin,
/// six one-second .ts files), chapter.wav and image.png.
/// HIKER_PLAYBACK_REPORT points to the output JSONL file.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  AppDatabase.ensureFfiInitialized();
  MediaKit.ensureInitialized();
  final env = Platform.environment;
  final report = File(env['HIKER_PLAYBACK_REPORT']!);
  final fixtures = Directory(env['HIKER_PLAYBACK_FIXTURES']!);
  final navigator = GlobalKey<NavigatorState>();
  runApp(MaterialApp(
    navigatorKey: navigator,
    home: const Scaffold(body: Text('Rule playback host')),
  ));
  await WidgetsBinding.instance.endOfFrame;

  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final base = 'http://127.0.0.1:${server.port}';
  final requests = <String, int>{};
  final accepted = <String, int>{};
  final denied = <String, int>{};
  final ref = '$base/watch';
  const ua = 'HikerPlaybackFixture/1';
  const cookie = 'fixture=allowed';
  final headers = {'Referer': ref, 'User-Agent': ua, 'Cookie': cookie};
  server.listen((request) async {
    final name = request.uri.pathSegments.last;
    requests.update(name, (n) => n + 1, ifAbsent: () => 1);
    final response = request.response;
    if (name == 'watch') {
      response.headers.contentType = ContentType.html;
      response.write('<main>waiting</main><script>setTimeout(() => '
          'document.querySelector("main").textContent = "$base/watch-sniff.html", 250)</script>');
      await response.close();
      return;
    }

    if (name == 'watch-sniff.html') {
      response.headers.contentType = ContentType.html;
      response.write('<video preload="none" src="$base/video.m3u8"></video>');
      await response.close();
      return;
    }

    if (headers.entries
        .any((pair) => request.headers.value(pair.key) != pair.value)) {
      denied.update(name, (n) => n + 1, ifAbsent: () => 1);
      response.statusCode = HttpStatus.forbidden;
      await response.close();
      return;
    }
    accepted.update(name, (n) => n + 1, ifAbsent: () => 1);
    final fileName = name.startsWith('chapter') ? 'chapter.wav' : name;
    final file = File('${fixtures.path}/$fileName');
    final bytes = await file.readAsBytes();
    response.headers.set(
        HttpHeaders.contentTypeHeader,
        switch (name.split('.').last) {
          'm3u8' => 'application/vnd.apple.mpegurl',
          'ts' => 'video/mp2t',
          'wav' => 'audio/wav',
          'png' => 'image/png',
          _ => 'application/octet-stream',
        });
    var start = 0;
    var end = bytes.length - 1;
    final range = RegExp(r'^bytes=(\d+)-(\d*)$')
        .firstMatch(request.headers.value(HttpHeaders.rangeHeader) ?? '');
    if (range != null) {
      start = int.parse(range[1]!);
      end = int.tryParse(range[2]!)?.clamp(start, end) ?? end;
      response.statusCode = HttpStatus.partialContent;
      response.headers.set(
          HttpHeaders.contentRangeHeader, 'bytes $start-$end/${bytes.length}');
    }
    response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    response.contentLength = end - start + 1;
    if (request.method != 'HEAD') response.add(bytes.sublist(start, end + 1));
    await response.close();
  });

  Future<void> record(Map<String, Object?> result) => report.writeAsString(
        '${jsonEncode(result)}\n',
        mode: FileMode.append,
      );

  final audio = AudioService.instance;
  final headerSuffix = ';{Referer@$ref&&User-Agent@$ua&&Cookie@$cookie}';
  final videoAction = '''
    js:
    var watch = '$ref';
    var html = fcbw(watch, {
      timeout: 9000,
      checkJs: "document.querySelector('main').textContent.indexOf('http') === 0"
    });
    var stream = pdfh(html, 'main&&Text');
    return stream ? "video://" + stream + ${jsonEncode(headerSuffix)} : 'toast://WebView did not resolve the stream';
''';
  final selectAction = '''
    js:
    updateItem('status', {title:'Selected ' + MY_PARAMS.episode});
    addItemAfter('status', [{title:'Play protected episode', col_type:'text_1',
      url:'hiker://empty#noLoading#@lazyRule=' + ${jsonEncode(videoAction)} }]);
    return 'hiker://empty';
''';
  final pageScript = '''
    js:
    setPageTitle('Queue ' + MY_PARAMS.show);
    setResult([
      {title:'Waiting for selection', col_type:'text_1', url:'hiker://empty', extra:{id:'status'}},
      {title:'Select episode', col_type:'text_1', extra:{episode:'2'},
        url:'hiker://empty#noLoading#@lazyRule=' + ${jsonEncode(selectAction)}},
      {title:'Return from queue', col_type:'text_1',
        url:"hiker://empty@lazyRule=.js:back(true); return 'hiker://empty';"}
    ]);
''';
  final rule = HikerRule(
    id: 'hiker-native-media-fixture',
    title: 'Playback fixture',
    url: 'hiker://empty',
    pages: jsonEncode([
      {'path': 'queue', 'rule': pageScript}
    ]),
  );
  var succeeded = true;
  Future<void> check(
      String name, Future<Map<String, Object?>> Function() action) async {
    try {
      await record({'case': name, 'ok': true, ...await action()});
    } catch (error, stack) {
      succeeded = false;
      await record(
          {'case': name, 'ok': false, 'error': '$error', 'stack': '$stack'});
    }
  }

  await check('rule-action-to-hls-video', () async {
    final nav = navigator.currentState!;
    await HikerActionDispatcher.dispatchClick(
      context: nav.context,
      item: RuleItem(title: 'Queue', url: 'hiker://page/queue?show=demo'),
      rule: rule,
      onVarChanged: (_, __) {},
      onRefresh: () {},
      onPlayVideo: (_, __) {},
    );
    await _waitFor('page title and query param', () => _text('Queue demo'));
    await _tap('Select episode');
    await _waitFor('JS updateItem', () => _text('Selected 2'));
    await _tap('Play protected episode');
    final video = await _waitFor('real decoded video', () {
      final state = _find((e) => e.widget is Video
          ? (e.widget as Video).controller.player.state
          : null);
      if (state == null ||
          state.position < const Duration(milliseconds: 1400) ||
          (state.width ?? 0) == 0 ||
          state.duration < const Duration(seconds: 5)) return null;
      return state;
    });
    nav.pop();
    await _waitFor('return to episode selection', () {
      final element = _text('Selected 2');
      return element != null && ModalRoute.of(element)?.isCurrent == true
          ? element
          : null;
    });
    await _tap('Return from queue');
    await _waitFor('rule back action', () {
      final element = _text('Rule playback host');
      return element != null && ModalRoute.of(element)?.isCurrent == true
          ? element
          : null;
    });
    if (requests['watch'] != 1 ||
        requests['watch-sniff.html'] != 1 ||
        (accepted['key.bin'] ?? 0) == 0) {
      throw StateError(
          'Expected one WebView page request and a protected key request');
    }
    return {
      'webViewPageRequests': requests['watch'],
      'sniffPageRequests': requests['watch-sniff.html'],
      'positionMs': video.position.inMilliseconds,
      'durationMs': video.duration.inMilliseconds,
      'width': video.width,
      'height': video.height,
      'keyRequests': accepted['key.bin'] ?? 0,
      'acceptedSegments':
          accepted.keys.where((name) => name.endsWith('.ts')).length,
    };
  });

  await check('audio-and-audiobook-next', () async {
    final first = '$base/chapter1.wav$headerSuffix';
    final source =
        jsonEncode({'url': '$base/chapter2.wav', 'headers': headers});
    final second = 'hiker://empty@lazyRule=.js:return JSON.stringify($source);';
    final chapters = jsonEncode([
      {'title': '第1章', 'url': first, 'col_type': 'text_3'},
      {'title': '第2章', 'url': second, 'col_type': 'text_3'},
    ]);
    final audiobook = HikerRule(
      id: 'hiker-native-audio-fixture',
      title: 'Playback fixture 听书',
      url: 'hiker://empty',
      detailFindRule: 'js:setResult($chapters);',
    );
    final db = await AppDatabase.instance.database;
    await db.rawInsert(
      'INSERT OR REPLACE INTO hk_rules (id,title,url) VALUES (?,?,?)',
      [audiobook.id, audiobook.title, audiobook.url],
    );
    final nav = navigator.currentState!;
    unawaited(nav.push<void>(MaterialPageRoute(
        builder: (_) => DetailPage(
              rule: audiobook,
              item: RuleItem(title: 'Protected audiobook'),
              targetUrl: 'hiker://empty',
            ))));
    await _tap('立即收听 第一集');
    final pos1 = await _waitFor(
        'first chapter playback',
        () => audio.position.inMilliseconds > 250
            ? audio.position.inMilliseconds
            : null);
    final next = await _waitFor(
        'next chapter button',
        () => _find((element) {
              final button = element.widget;
              return button is IconButton &&
                      button.icon is Icon &&
                      (button.icon as Icon).icon == Icons.skip_next_rounded
                  ? button
                  : null;
            }));
    next.onPressed!();
    final pos2 = await _waitFor(
        'second chapter playback',
        () => audio.currentIndex == 1 &&
                (accepted['chapter2.wav'] ?? 0) > 0 &&
                audio.position.inMilliseconds > 250
            ? audio.position.inMilliseconds
            : null);
    await audio.stop();
    nav.pop();
    nav.pop();
    return {
      'chapter1Ms': pos1,
      'chapter2Ms': pos2,
      'currentIndex': audio.currentIndex
    };
  });

  await check('protected-image-and-403', () async {
    final service = HikerHttpFileService();
    final url = '$base/image.png';
    try {
      await service.get(url);
      throw StateError('Expected 403');
    } on HttpException {
      if ((denied['image.png'] ?? 0) == 0) rethrow;
    }
    final request = HikerImageUrl.parse('$url$headerSuffix');
    final file = await service.get(request.url, headers: request.headers);
    final bytes = await file.content.expand((part) => part).toList();
    final codec = await ui.instantiateImageCodec(Uint8List.fromList(bytes));
    final frame = await codec.getNextFrame();
    final result = {'width': frame.image.width, 'height': frame.image.height};
    frame.image.dispose();
    codec.dispose();
    return result;
  });
  await record({
    'complete': true,
    'ok': succeeded,
    'requests': requests,
    'accepted': accepted,
    'denied': denied
  });
  await server.close(force: true);
  await ServicesBinding.instance.exitApplication(
    ui.AppExitType.cancelable,
    succeeded ? 0 : 1,
  );
}
