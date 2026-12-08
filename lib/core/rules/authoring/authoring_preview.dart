import 'authoring_report.dart';
import 'authoring_run_store.dart';
import 'rule_content.dart';

class PreviewDispatch {
  final AuthoringRun run;
  final int revision;
  final bool fresh;
  PreviewDispatch(this.run, this.revision, this.fresh);
  Map<String, dynamic> get report => run.report!;
}

/// 发布不是渲染；只接收当前版本宿主的实际 ACK。
class AuthoringPreview {
  static final instance = AuthoringPreview(AuthoringRunStore.instance);
  final AuthoringRunStore store;
  final Map<String, String> _current = {};
  final Map<String, int> _revisions = {};
  AuthoringPreview(this.store);
  PreviewDispatch publish(
      {required String channel,
      required Map<String, dynamic> rule,
      String? requestId,
      int? revision,
      bool hasConsumer = false}) {
    final hash = RuleContent.hash(rule);
    final started = store.begin(requestId, RuleContent.hash({'channel': channel, 'rule': rule}), hash);
    if (!started.fresh) return PreviewDispatch(started.run, (started.run.report?['revision'] as int?) ?? 0, false);
    supersede(channel);
    final rev = revision ?? (_revisions[channel] ?? 0) + 1;
    _revisions[channel] = rev;
    _current[channel] = started.run.runId;
    final report = {
      ...AuthoringReport.identity(rule),
      'runId': started.run.runId,
      'requestId': started.run.requestId,
      'revision': rev,
      'channel': channel,
      'persisted': false,
      'previewing': true,
      'preview': {'phase': 'published', 'hasConsumer': hasConsumer},
      'stages': AuthoringReport.stages({
        'preview': {'status': hasConsumer ? 'running' : 'blocked', if (!hasConsumer) 'code': 'NO_PREVIEW_CONSUMER'}
      }),
      'verification': {'status': 'not_run', 'reason': '预览未认证业务或原生解码'}
    };
    started.run.finish(report);
    return PreviewDispatch(started.run, rev, true);
  }

  void supersede(String channel) {
    final id = _current[channel];
    if (id == null) return;
    final run = store.find(id);
    if (run == null) return;
    final report = {
      ...run.report!,
      'preview': {...run.report!['preview'] as Map, 'phase': 'superseded'},
      'stages': {
        ...run.report!['stages'] as Map,
        'preview': {'status': 'blocked', 'code': 'SUPERSEDED'}
      }
    };
    run.report = report;
  }

  bool ack(String? runId,
      {required int revision,
      required String contentHash,
      required String phase,
      String mode = 'actual',
      String? error}) {
    if (runId == null) return false;
    final run = store.find(runId);
    if (run == null || run.report == null) return false;
    final r = run.report!;
    if (r['revision'] != revision || run.contentHash != contentHash || _current[r['channel']] != runId) return false;
    final previous = (r['preview'] as Map)['phase'];
    if (previous == 'superseded' || previous == 'failed' || previous == 'rendered') return false;
    if (!['received', 'rendered', 'failed'].contains(phase)) return false;
    if (phase == 'rendered' && previous != 'received') return false;
    run.report = {
      ...r,
      'preview': {...r['preview'] as Map, 'phase': phase, 'rendererMode': mode, if (error != null) 'error': error},
      'stages': {
        ...r['stages'] as Map,
        'preview': {
          'status': phase == 'rendered'
              ? 'passed'
              : phase == 'failed'
                  ? 'failed'
                  : 'running'
        }
      }
    };
    return true;
  }
}
