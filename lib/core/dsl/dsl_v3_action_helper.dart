/// Resolves `emitEvent` actions declared inside an isolated `custom:<name>` component
/// into caller-mapped event handlers before invoking `DslActionExecutor`.
class DslV3ActionHelper {
  DslV3ActionHelper._();

  static List<Map<String, dynamic>> resolveEmittedEvents(
    List<Map<String, dynamic>> actions,
    Map<String, List<Map<String, dynamic>>>? compEvents,
  ) {
    if (actions.isEmpty) return const [];
    final out = <Map<String, dynamic>>[];
    for (final act in actions) {
      if (act['type'] == 'emitEvent') {
        final evName = act['event']?.toString() ?? '';
        final mapped = compEvents?[evName];
        if (mapped != null) out.addAll(mapped);
      } else {
        out.add(act);
      }
    }
    return out;
  }
}
