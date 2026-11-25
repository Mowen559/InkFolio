import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'txt_content_processor.dart';

/// 跨平台离线小说听书朗读控制器（Android 原生 TextToSpeech + Windows/macOS 系统语音合成）
class TxtTtsController extends ChangeNotifier {
  static const MethodChannel _androidTtsChannel = MethodChannel('deepcloud/tts');

  bool _isSpeaking = false;
  double _speechRate = 1.0;
  List<String> _segments = const [];
  int _segmentIndex = 0;
  int _sessionToken = 0;
  Process? _desktopProcess;
  VoidCallback? onChapterCompleted;

  TxtTtsController() {
    if (!kIsWeb && Platform.isAndroid) {
      _androidTtsChannel.setMethodCallHandler((call) async {
        if (!_isSpeaking) return;
        if (call.method == 'onUtteranceDone' || call.method == 'onUtteranceError') {
          _advanceNextSegment(_sessionToken);
        }
      });
    }
  }

  bool get isSpeaking => _isSpeaking;
  double get speechRate => _speechRate;
  String get currentSegment =>
      (_isSpeaking && _segmentIndex >= 0 && _segmentIndex < _segments.length) ? _segments[_segmentIndex] : '';
  String get progressLabel => _segments.isEmpty ? '' : '${_segmentIndex + 1}/${_segments.length}';

  Future<void> startChapter(TxtChapter chapter) async {
    await stop(notify: false);
    final segs = TxtContentProcessor.splitForTtsSegments(chapter.title, chapter.content);
    if (segs.isEmpty) return;
    _segments = segs;
    _segmentIndex = 0;
    _isSpeaking = true;
    final token = ++_sessionToken;
    notifyListeners();
    await _speakCurrentSegment(token);
  }

  Future<void> cycleRate(TxtChapter? currentChapter) async {
    const rates = [1.0, 1.25, 1.5, 2.0];
    final curIdx = rates.indexOf(_speechRate);
    _speechRate = rates[(curIdx + 1) % rates.length];
    notifyListeners();
    if (_isSpeaking && _segments.isNotEmpty) {
      final resumeIdx = _segmentIndex;
      final savedSegments = _segments;
      await _killCurrentUtterance();
      _segments = savedSegments;
      _segmentIndex = resumeIdx;
      _isSpeaking = true;
      final token = ++_sessionToken;
      notifyListeners();
      await _speakCurrentSegment(token);
    }
  }

  Future<void> stop({bool notify = true}) async {
    _sessionToken++;
    _isSpeaking = false;
    _segments = const [];
    _segmentIndex = 0;
    await _killCurrentUtterance();
    if (notify) notifyListeners();
  }

  Future<void> _killCurrentUtterance() async {
    if (!kIsWeb && Platform.isAndroid) {
      try {
        await _androidTtsChannel.invokeMethod('stop');
      } catch (_) {}
    }
    final proc = _desktopProcess;
    _desktopProcess = null;
    if (proc != null) {
      try {
        proc.kill();
      } catch (_) {}
    }
  }

  Future<void> _speakCurrentSegment(int token) async {
    if (!_isSpeaking || token != _sessionToken || _segmentIndex >= _segments.length) return;
    final text = _segments[_segmentIndex];

    if (!kIsWeb && Platform.isAndroid) {
      try {
        await _androidTtsChannel.invokeMethod('speak', {'text': text, 'rate': _speechRate});
      } catch (_) {
        await stop();
      }
      return;
    }

    if (!kIsWeb && Platform.isWindows) {
      try {
        final encodedText = base64Encode(utf8.encode(text));
        final sapiRate = ((_speechRate - 1.0) * 4).round().clamp(-4, 8);
        final script =
            'Add-Type -AssemblyName System.Speech; '
            '\$s = New-Object System.Speech.Synthesis.SpeechSynthesizer; '
            '\$s.Rate = $sapiRate; '
            '\$t = [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String("$encodedText")); '
            '\$s.Speak(\$t)';
        final proc = await Process.start(
          'powershell',
          ['-NoProfile', '-NonInteractive', '-WindowStyle', 'Hidden', '-Command', script],
        );
        _desktopProcess = proc;
        final code = await proc.exitCode;
        if (identical(_desktopProcess, proc)) _desktopProcess = null;
        if (_isSpeaking && token == _sessionToken && code == 0) {
          _advanceNextSegment(token);
        }
      } catch (_) {
        await stop();
      }
      return;
    }

    if (!kIsWeb && Platform.isMacOS) {
      try {
        final wpm = (185 * _speechRate).round();
        final proc = await Process.start('say', ['-r', '$wpm', text]);
        _desktopProcess = proc;
        final code = await proc.exitCode;
        if (identical(_desktopProcess, proc)) _desktopProcess = null;
        if (_isSpeaking && token == _sessionToken && code == 0) {
          _advanceNextSegment(token);
        }
      } catch (_) {
        await stop();
      }
      return;
    }
  }

  void _advanceNextSegment(int token) {
    if (!_isSpeaking || token != _sessionToken) return;
    if (_segmentIndex + 1 < _segments.length) {
      _segmentIndex++;
      notifyListeners();
      unawaited(_speakCurrentSegment(token));
    } else {
      _isSpeaking = false;
      notifyListeners();
      onChapterCompleted?.call();
    }
  }

  @override
  void dispose() {
    unawaited(stop(notify: false));
    super.dispose();
  }
}
