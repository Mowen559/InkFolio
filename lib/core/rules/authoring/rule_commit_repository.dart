import '../../../domain/models/rule.dart';

class RuleCommit {
  final HikerRule rule;
  final Map<String, dynamic>? packageJson;
  final String? targetId;
  final String? expectedHash;
  final String intent;
  final String key;
  final String signature;
  final Map<String, dynamic> receipt;
  const RuleCommit(
      {required this.rule,
      this.packageJson,
      this.targetId,
      this.expectedHash,
      required this.intent,
      required this.key,
      required this.signature,
      required this.receipt});
}

class CommitOutcome {
  final Map<String, dynamic> receipt;
  final bool fresh;
  const CommitOutcome(this.receipt, this.fresh);
}

abstract class RuleCommitRepository {
  Future<CommitOutcome> commit(RuleCommit input);
  Future<Map<String, dynamic>> lookup(String key);
  Future<HikerRule?> read(String id);
  Future<void> updateReceipt(String key, Map<String, dynamic> receipt);
  Future<void> refresh(HikerRule rule, Map<String, dynamic>? packageJson);
}
