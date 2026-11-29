import 'package:flutter/material.dart';
import 'code_ide_panels.dart';

/// 代码工作台查找与替换工具条（Darcula 风格）
class CodeFindReplaceBar extends StatelessWidget {
  final TextEditingController findController;
  final TextEditingController replaceController;
  final int matchCount;
  final int activeIndex;
  final ValueChanged<String> onQueryChanged;
  final VoidCallback onPrev;
  final VoidCallback onNext;
  final VoidCallback onReplace;
  final VoidCallback onReplaceAll;
  final VoidCallback onClose;

  const CodeFindReplaceBar({
    super.key,
    required this.findController,
    required this.replaceController,
    required this.matchCount,
    required this.activeIndex,
    required this.onQueryChanged,
    required this.onPrev,
    required this.onNext,
    required this.onReplace,
    required this.onReplaceAll,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final countText = matchCount > 0 ? '${activeIndex + 1}/$matchCount' : '0/0';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: const BoxDecoration(
        color: IdeaPalette.panelBg,
        border: Border(bottom: BorderSide(color: IdeaPalette.divider, width: 1)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: _CompactField(
                  key: const ValueKey('workbench_find_input'),
                  controller: findController,
                  hint: '查找文本...',
                  onChanged: onQueryChanged,
                ),
              ),
              const SizedBox(width: 8),
              Text(countText, style: const TextStyle(color: IdeaPalette.textMuted, fontSize: 11)),
              IconButton(
                tooltip: '上一个',
                visualDensity: VisualDensity.compact,
                iconSize: 16,
                color: IdeaPalette.textPrimary,
                onPressed: matchCount > 0 ? onPrev : null,
                icon: const Icon(Icons.keyboard_arrow_up_rounded),
              ),
              IconButton(
                tooltip: '下一个',
                visualDensity: VisualDensity.compact,
                iconSize: 16,
                color: IdeaPalette.textPrimary,
                onPressed: matchCount > 0 ? onNext : null,
                icon: const Icon(Icons.keyboard_arrow_down_rounded),
              ),
              IconButton(
                tooltip: '关闭查找',
                visualDensity: VisualDensity.compact,
                iconSize: 16,
                color: IdeaPalette.textMuted,
                onPressed: onClose,
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Row(
            children: [
              Expanded(
                child: _CompactField(
                  key: const ValueKey('workbench_replace_input'),
                  controller: replaceController,
                  hint: '替换为...',
                ),
              ),
              const SizedBox(width: 6),
              TextButton(
                onPressed: matchCount > 0 ? onReplace : null,
                style: TextButton.styleFrom(
                  foregroundColor: IdeaPalette.accentBlue,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text('替换', style: TextStyle(fontSize: 11.5)),
              ),
              TextButton(
                onPressed: matchCount > 0 ? onReplaceAll : null,
                style: TextButton.styleFrom(
                  foregroundColor: IdeaPalette.accentBlue,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text('全部替换', style: TextStyle(fontSize: 11.5)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CompactField extends StatelessWidget {
  final TextEditingController controller;
  final String hint;
  final ValueChanged<String>? onChanged;

  const _CompactField({
    super.key,
    required this.controller,
    required this.hint,
    this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 28,
      child: TextField(
        controller: controller,
        onChanged: onChanged,
        style: const TextStyle(color: IdeaPalette.textPrimary, fontSize: 12),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: const TextStyle(color: IdeaPalette.textMuted, fontSize: 11.5),
          isDense: true,
          filled: true,
          fillColor: IdeaPalette.frameBg,
          contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(6),
            borderSide: const BorderSide(color: IdeaPalette.border),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(6),
            borderSide: const BorderSide(color: IdeaPalette.border),
          ),
        ),
      ),
    );
  }
}

/// 移动端/桌面端通用快捷符号输入条
class CodeQuickSymbolBar extends StatelessWidget {
  final VoidCallback onIndent;
  final void Function(String snippet, {int cursorBack}) onInsert;

  const CodeQuickSymbolBar({
    super.key,
    required this.onIndent,
    required this.onInsert,
  });

  static const List<({String label, String snippet, int back})> _items = [
    (label: '{}', snippet: '{}', back: 1),
    (label: '()', snippet: '()', back: 1),
    (label: '[]', snippet: '[]', back: 1),
    (label: '""', snippet: '""', back: 1),
    (label: "''", snippet: "''", back: 1),
    (label: '=>', snippet: ' => ', back: 0),
    (label: ';', snippet: ';', back: 0),
    (label: 'log()', snippet: 'console.log()', back: 1),
  ];

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 32,
      decoration: const BoxDecoration(
        color: IdeaPalette.panelBg,
        border: Border(top: BorderSide(color: IdeaPalette.divider, width: 1)),
      ),
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        children: [
          _SymbolChip(label: 'Tab', onTap: onIndent),
          for (final item in _items)
            _SymbolChip(
              label: item.label,
              onTap: () => onInsert(item.snippet, cursorBack: item.back),
            ),
        ],
      ),
    );
  }
}

class _SymbolChip extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const _SymbolChip({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: InkWell(
        borderRadius: BorderRadius.circular(5),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
          decoration: BoxDecoration(
            color: IdeaPalette.frameBg,
            borderRadius: BorderRadius.circular(5),
            border: Border.all(color: IdeaPalette.border, width: 0.8),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: const TextStyle(
              fontFamily: 'monospace',
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: IdeaPalette.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}
