import 'package:flutter/material.dart';
import '../../core/toolkits/capability_base_registry.dart';
import '../../domain/models/rule.dart';

/// 能力底座来源标签：明确区分官方声明、市场安装、手动纳管与同步带入，避免非底座应用静默混淆
class CapabilityBaseSourceBadge extends StatelessWidget {
  final CapabilityBaseSnapshot snap;

  const CapabilityBaseSourceBadge({super.key, required this.snap});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final declared = snap.rule == null || CapabilityBaseRegistry.instance.isDeclaredCapability(snap.rule!);
    final (label, color) = switch (snap.source) {
      'declaration' => ('官方声明', cs.primary),
      'market' => ('市场底座', cs.primary),
      'import' => ('导入声明', cs.secondary),
      'sync' => (declared ? '同步带入' : '同步·非声明', declared ? cs.secondary : Colors.orange.shade800),
      'manual' => (declared ? '手动纳管' : '手动·非声明', declared ? cs.tertiary : Colors.orange.shade800),
      _ => (declared ? '已登记' : '非声明底座', declared ? cs.outline : Colors.orange.shade800),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 1.5),
      decoration: BoxDecoration(
        color: color.withOpacity(0.12),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: color.withOpacity(0.3), width: 0.6),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w600, color: color),
      ),
    );
  }
}

/// 手动纳管未声明为能力底座的本地规则时弹出二次确认警示
Future<bool> confirmManualCapabilityRegistration(
  BuildContext context,
  List<HikerRule> nonDeclaredRules,
) async {
  if (nonDeclaredRules.isEmpty) return true;
  final names = nonDeclaredRules.map((r) => '「${r.title}」').take(3).join('、');
  final suffix = nonDeclaredRules.length > 3 ? ' 等 ${nonDeclaredRules.length} 项' : '';
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('确认纳管非声明应用？'),
      content: Text(
        '$names$suffix 未声明为能力底座。\n纳管后它们将从「我的程序」移出，仅在「能力底座」中显示。确认继续？',
        style: const TextStyle(fontSize: 13),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
        FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('确认纳管')),
      ],
    ),
  );
  return ok == true;
}
