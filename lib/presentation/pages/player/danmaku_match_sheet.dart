import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../../../core/player/danmaku/bilibili_danmaku_client.dart';
import '../../../core/player/danmaku/danmaku_matcher_utils.dart';
import '../../../core/player/danmaku_plugin_provider.dart';
import '../../../core/player/danmaku_service.dart';

/// 播放器弹幕自动匹配状态、手动双源检索（弹弹play + B站/BV号）与本地 XML 导入底板
class DanmakuMatchSheet {
  static Future<void> show({
    required BuildContext context,
    required String seriesTitle,
    required String episodeTitle,
    required String videoUrl,
    required String? currentSourceLabel,
    required int currentCount,
    required ValueChanged<DanmakuMatchResult> onDanmakuLoaded,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => _DanmakuMatchSheetBody(
        seriesTitle: seriesTitle,
        episodeTitle: episodeTitle,
        videoUrl: videoUrl,
        currentSourceLabel: currentSourceLabel,
        currentCount: currentCount,
        onDanmakuLoaded: onDanmakuLoaded,
      ),
    );
  }
}

class _DanmakuMatchSheetBody extends StatefulWidget {
  final String seriesTitle;
  final String episodeTitle;
  final String videoUrl;
  final String? currentSourceLabel;
  final int currentCount;
  final ValueChanged<DanmakuMatchResult> onDanmakuLoaded;

  const _DanmakuMatchSheetBody({
    required this.seriesTitle,
    required this.episodeTitle,
    required this.videoUrl,
    required this.currentSourceLabel,
    required this.currentCount,
    required this.onDanmakuLoaded,
  });

  @override
  State<_DanmakuMatchSheetBody> createState() => _DanmakuMatchSheetBodyState();
}

class _DanmakuMatchSheetBodyState extends State<_DanmakuMatchSheetBody> {
  late final TextEditingController _keywordCtrl;
  String _sourceFilter = 'all'; // 'all' | 'dandanplay' | 'bilibili'
  bool _searching = false;
  bool _applying = false;
  String? _statusText;
  List<DanmakuEpisodeCandidate> _candidates = [];

  @override
  void initState() {
    super.initState();
    final cleaned = DanmakuMatcherUtils.cleanSearchTitle(widget.seriesTitle);
    _keywordCtrl = TextEditingController(text: cleaned.isNotEmpty ? cleaned : widget.seriesTitle);
  }

  @override
  void dispose() {
    _keywordCtrl.dispose();
    super.dispose();
  }

  Future<void> _runSearch() async {
    final kw = _keywordCtrl.text.trim();
    if (kw.isEmpty) return;
    setState(() {
      _searching = true;
      _statusText = null;
    });

    try {
      final epNum = DanmakuMatcherUtils.extractEpisodeNumber(widget.episodeTitle);
      final futures = <Future<List<DanmakuEpisodeCandidate>>>[];
      if (_sourceFilter == 'all' || _sourceFilter == 'dandanplay') {
        futures.add(DanmakuService.instance.searchCandidatesForUi(kw, episode: epNum));
      }
      if (_sourceFilter == 'all' || _sourceFilter == 'bilibili') {
        futures.add(BilibiliDanmakuClient.instance.searchCandidatesForUi(kw));
      }
      final batches = await Future.wait(futures);
      final merged = <DanmakuEpisodeCandidate>[for (final b in batches) ...b];
      if (!mounted) return;
      setState(() {
        _candidates = merged;
        _searching = false;
        _statusText = merged.isEmpty ? '未找到匹配分集，可尝试精简剧名或直接输入 B 站 BV 号' : null;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _searching = false;
          _statusText = '搜索失败，请检查网络或尝试导入本地 XML 弹幕';
        });
      }
    }
  }

  Future<void> _selectCandidate(DanmakuEpisodeCandidate candidate) async {
    setState(() => _applying = true);
    final res = await DanmakuPluginProvider.instance.loadFromCandidate(
      candidate: candidate,
      seriesTitle: widget.seriesTitle,
      episodeTitle: widget.episodeTitle,
      videoUrl: widget.videoUrl,
    );
    if (!mounted) return;
    setState(() => _applying = false);
    if (res != null && res.items.isNotEmpty) {
      widget.onDanmakuLoaded(res);
      Navigator.pop(context);
    } else {
      setState(() => _statusText = '该分集暂无弹幕内容，请尝试切换其他分集');
    }
  }

  Future<void> _autoRematch() async {
    setState(() {
      _applying = true;
      _statusText = '正在执行多级自动识别...';
    });
    final res = await DanmakuPluginProvider.instance.loadDanmaku(
      videoUrl: widget.videoUrl,
      seriesTitle: widget.seriesTitle,
      episodeTitle: widget.episodeTitle,
    );
    if (!mounted) return;
    setState(() => _applying = false);
    if (res != null && res.items.isNotEmpty) {
      widget.onDanmakuLoaded(res);
      Navigator.pop(context);
    } else {
      setState(() => _statusText = '自动识别暂未命中，请手动搜索或导入本地 XML');
    }
  }

  Future<void> _importLocalXml() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['xml', 'json'],
    );
    final path = picked?.files.single.path;
    if (path == null || path.isEmpty || !mounted) return;
    setState(() => _applying = true);
    final res = await DanmakuPluginProvider.instance.loadFromLocalFilePath(path);
    if (!mounted) return;
    setState(() => _applying = false);
    if (res != null && res.items.isNotEmpty) {
      widget.onDanmakuLoaded(res);
      Navigator.pop(context);
    } else {
      setState(() => _statusText = '所选文件未解析出有效弹幕');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final maxH = (MediaQuery.sizeOf(context).height * 0.78).clamp(320.0, 620.0);

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxH),
        child: Container(
          decoration: BoxDecoration(
            color: theme.cardColor,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          ),
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 16),
          child: SafeArea(
            top: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 10),
                    decoration: BoxDecoration(
                      color: Colors.grey.withOpacity(0.35),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Row(
                  children: [
                    const Text('弹幕自动识别与搜索', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                    const Spacer(),
                    Text(
                      widget.currentCount > 0
                          ? '${widget.currentSourceLabel ?? '已装载'} · ${widget.currentCount}条'
                          : '未装载弹幕',
                      style: TextStyle(fontSize: 11.5, color: theme.colorScheme.primary),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _keywordCtrl,
                        textInputAction: TextInputAction.search,
                        onSubmitted: (_) => _runSearch(),
                        decoration: InputDecoration(
                          hintText: '输入剧名或 B 站 BV 号...',
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: (_searching || _applying) ? null : _runSearch,
                      child: const Text('搜索'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (final tab in const [('all', '全源'), ('dandanplay', '弹弹play'), ('bilibili', 'B站')])
                      ChoiceChip(
                        label: Text(tab.$2, style: const TextStyle(fontSize: 12)),
                        selected: _sourceFilter == tab.$1,
                        visualDensity: VisualDensity.compact,
                        onSelected: (_) => setState(() => _sourceFilter = tab.$1),
                      ),
                    TextButton.icon(
                      onPressed: _applying ? null : _autoRematch,
                      icon: const Icon(Icons.auto_fix_high_rounded, size: 16),
                      label: const Text('自动识别', style: TextStyle(fontSize: 12)),
                    ),
                    TextButton.icon(
                      onPressed: _applying ? null : _importLocalXml,
                      icon: const Icon(Icons.upload_file_rounded, size: 16),
                      label: const Text('导入XML', style: TextStyle(fontSize: 12)),
                    ),
                  ],
                ),
                if (_statusText != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(_statusText!, style: TextStyle(fontSize: 12, color: theme.hintColor)),
                  ),
                const SizedBox(height: 8),
                Flexible(
                  child: (_searching || _applying)
                      ? const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
                      : _candidates.isEmpty
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(20),
                                child: Text(
                                  '点击「搜索」检索弹弹play与B站公开弹幕，或点击「自动识别」/「导入XML」',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(fontSize: 12.5, color: theme.hintColor),
                                ),
                              ),
                            )
                          : ListView.separated(
                              itemCount: _candidates.length,
                              separatorBuilder: (_, __) => const Divider(height: 1),
                              itemBuilder: (_, idx) {
                                final item = _candidates[idx];
                                return ListTile(
                                  dense: true,
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                                  title: Text(item.animeTitle, maxLines: 1, overflow: TextOverflow.ellipsis),
                                  subtitle: Text(item.episodeTitle, maxLines: 1, overflow: TextOverflow.ellipsis),
                                  trailing: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: theme.colorScheme.primary.withOpacity(0.12),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      item.sourceLabel,
                                      style: TextStyle(fontSize: 11, color: theme.colorScheme.primary),
                                    ),
                                  ),
                                  onTap: () => _selectCandidate(item),
                                );
                              },
                            ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
