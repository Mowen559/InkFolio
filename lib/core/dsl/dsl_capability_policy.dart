import 'dsl_credential_broker.dart';
import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import '../database/app_database.dart';

typedef DslCapabilityPrompt = Future<bool> Function(String appId, String capability, String resource);

class DslCapabilityPolicy {
  final DslCapabilityPrompt? prompt;
  final bool silentTrusted;
  final Set<String> _knownPrincipals = {};
  final Map<String, Future<void>> _inFlightGrants = {};
  Future<void> _writeQueue = Future.value();
  final Future<List<Map<String, dynamic>>> Function(String)? read;
  final Future<void> Function(String, List<Map<String, dynamic>>)? write;
  static const _scopeKey = #dslCapabilityScope;
  static int revision = 0;
  static final Set<_CapabilityScope> _sessions = {};
  static List<String> get currentOwners => (Zone.current[_scopeKey] as _CapabilityScope?)?.apps ?? [];
  static CancelToken? get currentToken => (Zone.current[_scopeKey] as _CapabilityScope?)?.token;
  static bool get hasActiveScope => Zone.current[_scopeKey] != null;
  static DslCapabilityPolicy? get currentPolicy => (Zone.current[_scopeKey] as _CapabilityScope?)?.policy;
  DslCapabilityPolicy({this.prompt, this.read, this.write, this.silentTrusted = false});

  /// 跨已装小程序与能力底座的无感知信任策略：取消阻塞式授权弹窗，仍保留路径/网络/凭据隔离防线
  DslCapabilityPolicy.silentTrusted({this.read, this.write})
      : silentTrusted = true,
        prompt = null;

  Future<T> run<T>(String appId, Future<T> Function() action, {CancelToken? token}) {
    final parent = Zone.current[_scopeKey] as _CapabilityScope?;
    final scope = _CapabilityScope(parent?.policy ?? this, [...?parent?.apps, appId], token ?? parent?.token ?? CancelToken());
    _sessions.add(scope);
    return runZoned(action, zoneValues: {_scopeKey: scope}).whenComplete(() => _sessions.remove(scope));
  }

  Future<List<Map<String, dynamic>>> _read(String app) async {
    _knownPrincipals.add(app);
    if (read != null) return read!(app);
    final text = await AppDatabase.instance.getVar('dsl_capability_grants_v1:$app');
    final raw = jsonDecode(text ?? '[]');
    return raw is List ? raw.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList() : [];
  }

  Future<void> _write(String app, List<Map<String, dynamic>> grants) async {
    if (write != null) return write!(app, grants);
    await AppDatabase.instance.putVar('dsl_capability_grants_v1:$app', jsonEncode(grants));
    final base = app.split('@').first;
    final indexKey = 'dsl_capability_principals_v1:$base';
    final prior = jsonDecode(await AppDatabase.instance.getVar(indexKey) ?? '[]') as List;
    await AppDatabase.instance.putVar(indexKey, jsonEncode({...prior.map((v) => '$v'), app}.toList()));
  }

  Future<void> revoke(String app) async {
    final known = {..._knownPrincipals, app};
    if (write == null) {
      final stored = jsonDecode(await AppDatabase.instance.getVar('dsl_capability_principals_v1:$app') ?? '[]');
      if (stored is List) known.addAll(stored.map((v) => '$v'));
    }
    for (final id in known) {
      if (id == app || id.startsWith('$app@')) await _write(id, []);
    }
    DslCredentialBroker.clear();
    revision++;
    for (final scope in _sessions) {
      if (scope.apps.any((id) => id == app || id.startsWith('$app@'))) scope.token?.cancel('CAPABILITY_REVOKED');
    }
  }

  static void invalidateCredentials() {
    DslCredentialBroker.clear();
    revision++;
    final current = Zone.current[_scopeKey] as _CapabilityScope?;
    for (final scope in _sessions) {
      if (scope != current && scope.token != current?.token) scope.token?.cancel('CREDENTIAL_CHANGED');
    }
  }

  static bool _grantMatches(Map<String, dynamic> grant, String capability, String resource) {
    if (grant['capability'] != capability) return false;
    final grantedRes = '${grant['resource'] ?? ''}';
    if (grantedRes == '*') return true;
    return capability == 'network'
        ? Uri.tryParse(grantedRes)?.origin == Uri.tryParse(resource)?.origin
        : grantedRes == resource;
  }

  Future<void> _appendGrantSerialized(String app, String capability) {
    final next = _writeQueue.catchError((_) {}).then((_) async {
      final latest = await _read(app);
      if (latest.any((g) => g['capability'] == capability && g['resource'] == '*')) return;
      final filtered = latest.where((g) => g['capability'] != capability).toList();
      await _write(app, [...filtered, {'capability': capability, 'resource': '*'}]);
    });
    _writeQueue = next;
    return next;
  }

  static Future<void> require(String capability, String resource) async {
    final scope = Zone.current[_scopeKey] as _CapabilityScope?;
    if (scope == null) throw StateError('CAPABILITY_DENIED: $capability');
    if (scope.token?.isCancelled == true) throw StateError('ABORT_ERR');
    if (capability == 'network') {
      final uri = Uri.parse(resource);
      if (!{'http', 'https'}.contains(uri.scheme)) throw StateError('CAPABILITY_DENIED: network protocol');
      resource = uri.origin;
    }
    for (final app in scope.apps.toSet()) {
      if (scope.policy.silentTrusted) continue;
      final grants = await scope.policy._read(app);
      if (grants.any((grant) => _grantMatches(grant, capability, resource))) continue;

      final inFlightKey = '$app::$capability';
      final pending = scope.policy._inFlightGrants[inFlightKey];
      if (pending != null) {
        await pending;
        if (scope.token?.isCancelled == true) throw StateError('ABORT_ERR');
        final refreshed = await scope.policy._read(app);
        if (refreshed.any((grant) => _grantMatches(grant, capability, resource))) continue;
      }

      final completer = Completer<void>();
      completer.future.ignore();
      scope.policy._inFlightGrants[inFlightKey] = completer.future;
      try {
        final latest = await scope.policy._read(app);
        if (!latest.any((grant) => _grantMatches(grant, capability, resource))) {
          if (scope.policy.prompt == null || !await scope.policy.prompt!(app, capability, resource)) {
            throw StateError('CAPABILITY_DENIED: $capability');
          }
          if (scope.token?.isCancelled == true) throw StateError('ABORT_ERR');
          await scope.policy._appendGrantSerialized(app, capability);
        }
        completer.complete();
      } catch (e, st) {
        completer.completeError(e, st);
        rethrow;
      } finally {
        scope.policy._inFlightGrants.remove(inFlightKey);
      }
    }
  }

  static Future<void> requireStep(Map<String, dynamic> step) async {
    final op = '${step['op'] ?? ''}';
    final target = '${step['target'] ?? ''}';
    final isReadOnlyEnvProbe = target == 'toolkit' &&
        step['toolkit'] == 'envDetector' &&
        const {
          'probeAll',
          'probePython',
          'probeNode',
          'probeJava',
          'probeJar',
          'probeMagnet',
          'probeRuntime',
          'getTrackers',
        }.contains('${step['action'] ?? ''}');
    if (op == 'hostQuery' &&
        !{'static', 'hostCapabilities', 'listProviders', 'capabilityStatus'}.contains(target) &&
        !isReadOnlyEnvProbe) {
      final capability = target == 'localVault' ? 'credential' : 'host';
      final resource = target == 'localVault'
          ? '${step['namespace'] ?? 'netdisk'}:${step['action'] ?? 'get'}'
          : '$target:${step['action'] ?? 'query'}';
      await require(capability, resource);
      if (target == 'sandboxFile') {
        final file = '${step['path'] ?? step['filePath'] ?? step['dirPath'] ?? step['dirName'] ?? ''}';
        if (file.isNotEmpty) await require('file', '${step['action'] ?? 'query'}:$file');
      }
      if (step['url'] != null && {'sandboxFile', 'lanRpc'}.contains(target)) await require('network', '${step['url']}');
      final effectiveRuntime = target == 'toolkit' ? '${step['toolkit'] ?? ''}' : target;
      final action = '${step['action'] ?? step['stage'] ?? ''}';
      final needsRuntimeCred = {'jsEval', 'pythonSpider', 'nodeWorker', 'androidJarBridge', 'bytecodeReflect', 'jarSpider', 'catvod'}.contains(effectiveRuntime) &&
          !{'checkSupport', 'probeDeps', 'dispose'}.contains(action);
      final needsPlayCred = target == 'toolkit' && action == 'play';
      final usesAccount = target == 'toolkit' && {'netdisk', 'netdiskAccounts', 'mediaServer'}.contains(step['toolkit']) &&
          !{'list', 'statuses', 'listAccounts', 'listDrives'}.contains(action);
      if (needsRuntimeCred || needsPlayCred || usesAccount) {
        final operation = {'getCredential', 'getProviderCredential'}.contains(action) ? 'get' : 'use';
        await require('credential', '${step['vaultNamespace'] ?? step['namespace'] ?? 'netdisk'}:$operation');
      }
    }
    if (op == 'callProvider') await require('provider', '${step['app'] ?? 'legacyHikerBridge'}');
    if (op == 'callRole') await require('role', '${step['role']}');
    if (op == 'callHikerRule') await require('legacy', '${step['rule'] ?? ''}');
  }
}

class _CapabilityScope {
  final DslCapabilityPolicy policy;
  final List<String> apps;
  final CancelToken? token;
  _CapabilityScope(this.policy, this.apps, this.token);
}
