import 'package:flutter/material.dart';
import '../../../core/download/download_service.dart';
import '../../components/hiker_rich_text.dart';
import '../../components/tv_focusable_card.dart';
import '../downloads_page.dart';

/// 详情页批量离线缓存底部抽屉组件 (DetailBatchDownloadSheet)
///
/// 专职负责：
/// 1. 展示当前剧集选集离线缓存选择底板；
/// 2. 一键全选/取消全选与反选；
/// 3. 并发加入后台 DownloadService 离线下载队列；
/// 4. 气泡提醒并提供跳转至离线下载管理页面。
class DetailBatchDownloadSheet {
  static void show({
    required BuildContext context,
    required List<Map<String, String>> episodes,
    required String ruleTitle,
    required String seriesTitle,
  }) {
    if (episodes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('暂无可缓存的选集资源')),
      );
      return;
    }

    final selectedIndices = <int>{};

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (sheetContext, setModalState) {
            final isAllSelected = selectedIndices.length == episodes.length;

            return SafeArea(
              child: Container(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(context).size.height * 0.75,
                ),
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 顶栏拖动指示条
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Colors.grey.withOpacity(0.3),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          '离线缓存选集 (已选 ${selectedIndices.length} 集)',
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        TextButton(
                          onPressed: () {
                            setModalState(() {
                              if (isAllSelected) {
                                selectedIndices.clear();
                              } else {
                                selectedIndices.addAll(
                                  List.generate(episodes.length, (i) => i),
                                );
                              }
                            });
                          },
                          child: Text(isAllSelected ? '取消全选' : '全选'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: GridView.builder(
                        itemCount: episodes.length,
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 4,
                          mainAxisSpacing: 10,
                          crossAxisSpacing: 10,
                          childAspectRatio: 2.2,
                        ),
                        itemBuilder: (gridCtx, idx) {
                          final ep = episodes[idx];
                          final isSelected = selectedIndices.contains(idx);

                          return TvFocusable(
                            borderRadius: BorderRadius.circular(10),
                            scaleMultiplier: 1.04,
                            onTap: () {
                              setModalState(() {
                                if (isSelected) {
                                  selectedIndices.remove(idx);
                                } else {
                                  selectedIndices.add(idx);
                                }
                              });
                            },
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 180),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? Theme.of(context).colorScheme.primary
                                    : Theme.of(context)
                                        .colorScheme
                                        .surfaceContainerHighest
                                        .withOpacity(0.5),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: isSelected
                                      ? Theme.of(context).colorScheme.primary
                                      : Theme.of(context)
                                          .dividerColor
                                          .withOpacity(0.2),
                                ),
                              ),
                              child: Text(
                                HikerRichText.getPlainText(
                                    ep['title'] ?? '${idx + 1}'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: isSelected
                                      ? Colors.white
                                      : Theme.of(context)
                                          .textTheme
                                          .bodyMedium
                                          ?.color,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: selectedIndices.isEmpty
                            ? null
                            : () async {
                                final selectedList = selectedIndices.toList()
                                  ..sort();
                                Navigator.of(ctx).pop();

                                for (final idx in selectedList) {
                                  final ep = episodes[idx];
                                  final epTitle = ep['title'] ?? '第${idx + 1}集';
                                  final epUrl = ep['url'] ?? '';
                                  final taskId =
                                      '${ruleTitle}_${seriesTitle}_$epTitle'
                                          .replaceAll(
                                              RegExp(r'[\\/:*?"<>| ]'), '_');

                                  await DownloadService.instance.enqueueTask(
                                    id: taskId,
                                    ruleTitle: ruleTitle,
                                    seriesTitle: seriesTitle,
                                    episodeTitle: epTitle,
                                    videoUrl: epUrl,
                                  );
                                }

                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        '已将 ${selectedList.length} 个选集添加至离线下载队列',
                                      ),
                                      action: SnackBarAction(
                                        label: '查看队列',
                                        onPressed: () {
                                          Navigator.of(context).push(
                                            MaterialPageRoute(
                                              builder: (_) =>
                                                  const DownloadsPage(),
                                            ),
                                          );
                                        },
                                      ),
                                    ),
                                  );
                                }
                              },
                        child: Text(
                          selectedIndices.isEmpty
                              ? '请选择需要缓存的剧集'
                              : '开始下载 (${selectedIndices.length} 集)',
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}
