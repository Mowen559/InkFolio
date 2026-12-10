import 'dsl_credential_broker.dart';
import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import '../database/app_database.dart';

typedef DslCapabilityPrompt = Future<bool> Function(String appId, String capability, String resource);

class DslCapabilityPolicy {
  final DslCapabilityPrompt? prompt;
  final Set<String> _knownPrincipals = {};
  final Future<List<Map<String, dynamic>>> Function(String)? read;
  final Future<void> Function(String, List<Map<String, dynamic>>)? write;
  static const _scopeKey = #dslCapabilityScope;
  static int revision = 0;
  static final Set<_CapabilityScope> _sessions = {};
  static List<String> get currentOwners => (Zone.current[_scopeKey] as _CapabilityScope?)?.apps ?? [];
  static CancelToken? get currentToken => (Zone.current[_scopeKey] as _CapabilityScope?)?.token;
  static bool get hasActiveScope => Zone.current[_scopeKey] != null;
  static DslCapabilityPolicy? get currentPolicy => (Zone.current[_scopeKey] as _CapabilityScope?)?.policy;
  DslCapabilityPolicy({this.prompt, this.read, this.write});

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
      final grants = await scope.policy._read(app);
      final allowed = grants.any((grant) => grant['capability'] == capability &&
          (capability == 'network'
              ? Uri.tryParse('${grant['resource']}')?.origin == Uri.tryParse(resource)?.origin
              : grant['resource'] == resource));
      if (allowed) continue;
      if (scope.policy.prompt == null || !await scope.policy.prompt!(app, capability, resource)) {
        throw StateError('CAPABILITY_DENIED: $capability');
      }
      if (scope.token?.isCancelled == true) throw StateError('ABORT_ERR');
      await scope.policy._write(app, [...grants, {'capability': capability, 'resource': resource}]);
    }
  }

  static Future<void> requireStep(Map<String, dynamic> step) async {
    final op = '${step['op'] ?? ''}';
    final target = '${step['target'] ?? ''}';
    if (op == 'hostQuery' && !{'static', 'hostCapabilities', 'listProviders', 'capabilityStatus'}.contains(target)) {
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
