import 'package:flutter/material.dart';
import '../../../core/download/download_media_classifier.dart';
import '../../components/compact_filter_dropdown.dart';
import 'download_task_card.dart';

/// 离线缓存顶部单行搜索与媒体品类筛选工具栏
class DownloadsSearchFilterBar extends StatelessWidget {
  final bool embedded;
  final DownloadMediaType? selectedType;
  final List<Map<String, dynamic>> allTasks;
  final DownloadMediaType Function(Map<String, dynamic> task) typeResolver;
  final ValueChanged<String> onSearchChanged;
  final ValueChanged<DownloadMediaType?> onSelectType;

  const DownloadsSearchFilterBar({
    super.key,
    required this.embedded,
    required this.selectedType,
    required this.allTasks,
    required this.typeResolver,
    required this.onSearchChanged,
    required this.onSelectType,
  });

  @override
  Widget build(BuildContext context) {
    const types = [
      DownloadMediaType.video,
      DownloadMediaType.music,
      DownloadMediaType.audiobook,
      DownloadMediaType.novel,
      DownloadMediaType.image,
    ];
    final options = <CompactFilterOption<DownloadMediaType?>>[
      (value: null, label: '全部', count: allTasks.length, icon: Icons.apps_rounded),
      for (final type in types)
        (
          value: type,
          label: type.label,
          count: allTasks.where((t) => typeResolver(t) == type).length,
          icon: DownloadTaskCard.iconForType(type),
        ),
    ];

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: embedded ? 10 : 14, vertical: 4),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 380;
          return Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 36,
                  child: TextField(
                    textAlignVertical: TextAlignVertical.center,
                    style: const TextStyle(fontSize: 12.5),
                    decoration: InputDecoration(
                      hintText: '搜索作品名称、章节或来源规则...',
                      hintStyle: TextStyle(fontSize: 12, color: Theme.of(context).hintColor),
                      prefixIcon: const Icon(Icons.search, size: 17),
                      prefixIconConstraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onChanged: (v) => onSearchChanged(v.trim()),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: compact ? 108 : 156),
                child: CompactFilterDropdown<DownloadMediaType?>(
                  buttonKey: const ValueKey('downloads_type_dropdown'),
                  selectedValue: selectedType,
                  options: options,
                  prefix: '品类',
                  showPrefix: !compact,
                  showCount: !compact,
                  height: 36,
                  icon: Icons.category_outlined,
                  tooltip: '按媒体品类筛选离线缓存',
                  onSelected: onSelectType,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
