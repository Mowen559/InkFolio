import 'dart:math';

class DslCredentialBroker {
  static final Map<String, ({Set<String> owners, Map<String, dynamic> secret, DateTime expires})> _records = {};
  static final _sensitive = RegExp(r'^(cookie|authorization|secret|credential)$', caseSensitive: false);

  static dynamic protect(dynamic value, List<String> owners) {
    if (value is List) return value.map((v) => protect(v, owners)).toList();
    if (value is! Map) return value;
    final clean = <String, dynamic>{}, secret = <String, dynamic>{};
    for (final entry in value.entries) {
      if (_sensitive.hasMatch('${entry.key}') && entry.value is String && (entry.value as String).isNotEmpty) {
        secret['${entry.key}'] = entry.value;
      } else {
        clean['${entry.key}'] = protect(entry.value, owners);
      }
    }
    if (secret.isNotEmpty) {
      final random = Random.secure();
      final ref = List.generate(24, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
      while (_records.length >= 256) { _records.remove(_records.keys.first); }
      _records[ref] = (owners: owners.toSet(), secret: secret, expires: DateTime.now().add(const Duration(minutes: 5)));
      clean['__credentialRef'] = ref;
    }
    return clean;
  }

  static dynamic resolve(dynamic value, String principal) {
    if (value is List) return value.map((v) => resolve(v, principal)).toList();
    if (value is! Map) return value;
    final out = <String, dynamic>{};
    for (final entry in value.entries) {
      if (entry.key != '__credentialRef') out['${entry.key}'] = resolve(entry.value, principal);
    }
    if (value['__credentialRef'] != null) {
      final record = _records[value['__credentialRef']];
      if (record == null || record.expires.isBefore(DateTime.now()) || !record.owners.contains(principal)) {
        throw StateError('CAPABILITY_DENIED: credential reference');
      }
      out.addAll(record.secret);
    }
    return out;
  }

  static void clear() => _records.clear();
}
