typedef DslActionCallback = void Function(
  List<Map<String, dynamic>> actions, {
  Map<String, dynamic>? item,
  int? index,
  Map<String, dynamic>? event,
});
