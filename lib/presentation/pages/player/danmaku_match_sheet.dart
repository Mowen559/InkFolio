import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../../../core/player/danmaku/danmaku_matcher_utils.dart';
import '../../../core/player/danmaku/dynamic_danmaku_plugin_coordinator.dart';
import '../../../core/player/danmaku_plugin_provider.dart';
import 'danmaku_match_sheet_widgets.dart';

/// 播放器动态弹幕插件选源、多插件手动检索与本地 XML 导入底板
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
      enableDrag: false,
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
  String _selectedProviderId = 'all';
  bool _searching = false;
  bool _applying = false;
  String? _statusText;
  List<DanmakuInjectedPluginInfo> _plugins = [];
  List<DanmakuPluginSearchCandidate> _showCandidates = [];
  List<DanmakuPluginSearchCandidate> _episodeCandidates = [];
  DanmakuPluginSearchCandidate? _expandedParent;

  @override
  void initState() {
    super.initState();
    final cleaned = DanmakuMatcherUtils.cleanSearchTitle(widget.seriesTitle);
    _keywordCtrl = TextEditingController(text: cleaned.isNotEmpty ? cleaned : widget.seriesTitle);
    _plugins = DynamicDanmakuPluginCoordinator.listInjectedProvidersSync();
    _refreshPlugins();
  }

  @override
  void dispose() {
    _keywordCtrl.dispose();
    super.dispose();
  }

  Future<void> _refreshPlugins() async {
    final list = await DanmakuPluginProvider.instance.listInjectedPlugins();
    if (!mounted) return;
    setState(() {
      _plugins = list;
      if (_selectedProviderId != 'all' && !list.any((p) => p.providerId == _selectedProviderId)) {
        _selectedProviderId = 'all';
      }
    });
  }

  Future<void> _runSearch() async {
    final kw = _keywordCtrl.text.trim();
    if (kw.isEmpty) return;
    setState(() {
      _searching = true;
      _statusText = null;
      _expandedParent = null;
      _episodeCandidates = [];
    });

    try {
      final results = await DanmakuPluginProvider.instance.searchPluginCandidates(
        keyword: kw,
        providerIdFilter: _selectedProviderId == 'all' ? null : _selectedProviderId,
        seriesTitle: widget.seriesTitle,
        episodeTitle: widget.episodeTitle,
        videoUrl: widget.videoUrl,
        includeFallbackOnEmpty: _selectedProviderId == 'all',
      );
      if (!mounted) return;
      setState(() {
        _showCandidates = results;
        _statusText = results.isEmpty
            ? '未搜到匹配剧集弹幕，可尝试精简关键词或「导入XML」'
            : null;
      });
    } catch (_) {
      if (mounted) {
        setState(() => _statusText = '插件检索失败，可尝试「自动识别」或导入本地 XML 弹幕');
      }
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  Future<void> _onTapCandidate(DanmakuPluginSearchCandidate candidate) async {
    if (_searching || _applying) return;
    if (candidate.expandable) {
      setState(() {
        _searching = true;
        _statusText = '正在展开「${candidate.title}」分集列表...';
      });
      try {
        final episodes = await DanmakuPluginProvider.instance.expandPluginCandidate(candidate);
        if (!mounted) return;
        setState(() {
          if (episodes.isNotEmpty) {
            _expandedParent = candidate;
            _episodeCandidates = episodes;
            _statusText = null;
          } else {
            _statusText = '未能展开该条目的分集列表，可尝试其他源';
          }
        });
      } catch (_) {
        if (mounted) setState(() => _statusText = '展开分集超时或失败，请尝试其他源');
      } finally {
        if (mounted) setState(() => _searching = false);
      }
      return;
    }

    debugPrint('[DanmakuMatchSheet] 开始装载分集弹幕: ${candidate.sourceLabel} / ${candidate.episodeTitle}');
    setState(() {
      _applying = true;
      _statusText = '正在从「${candidate.sourceLabel}」装载弹幕...';
    });
    try {
      final res = await DanmakuPluginProvider.instance.loadPluginCandidate(
        candidate: candidate,
        seriesTitle: widget.seriesTitle,
        episodeTitle: candidate.episodeTitle.isNotEmpty ? candidate.episodeTitle : widget.episodeTitle,
        videoUrl: widget.videoUrl,
      );
      if (!mounted) return;
      if (res != null && res.items.isNotEmpty) {
        _finishWithSuccess(res);
      } else {
        setState(() => _statusText = '该分集暂无有效弹幕，请尝试其他源或分集');
      }
    } catch (_) {
      if (mounted) setState(() => _statusText = '装载弹幕超时或失败，请尝试其他源');
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  Future<void> _setPreferredPlugin(DanmakuInjectedPluginInfo plugin) async {
    DynamicDanmakuPluginCoordinator.applyPreferredProviderSync(plugin.providerId);
    setState(() {
      _plugins = DynamicDanmakuPluginCoordinator.listInjectedProvidersSync();
      _statusText = '已将「${plugin.displayName}」设为默认优先弹幕源';
    });
    await DanmakuPluginProvider.instance.setPreferredPlugin(plugin.providerId);
  }

  Future<void> _togglePluginEnabled(DanmakuInjectedPluginInfo plugin) async {
    final nextEnabled = !plugin.isEnabled;
    DynamicDanmakuPluginCoordinator.applyPluginEnabledSync(plugin, nextEnabled);
    setState(() => _plugins = DynamicDanmakuPluginCoordinator.listInjectedProvidersSync());
    await DynamicDanmakuPluginCoordinator.setPluginEnabled(plugin, nextEnabled);
  }

  Future<void> _autoRematch() async {
    setState(() {
      _applying = true;
      _statusText = '正在调度弹幕插件执行自动识别...';
    });
    try {
      final res = await DanmakuPluginProvider.instance.loadDanmaku(
        videoUrl: widget.videoUrl,
        seriesTitle: widget.seriesTitle,
        episodeTitle: widget.episodeTitle,
        bypassLocalCache: true,
      );
      if (!mounted) return;
      if (res != null && res.items.isNotEmpty) {
        _finishWithSuccess(res);
      } else {
        setState(() => _statusText = '自动识别暂未命中，请在插件中手动搜索或导入本地 XML');
      }
    } catch (_) {
      if (mounted) setState(() => _statusText = '自动识别超时或失败，请尝试手动搜索');
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  Future<void> _importLocalXml() async {
    try {
      final picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['xml', 'json'],
      );
      final path = picked?.files.single.path;
      if (path == null || path.isEmpty || !mounted) return;
      setState(() => _applying = true);
      final res = await DanmakuPluginProvider.instance.loadFromLocalFilePath(path);
      if (!mounted) return;
      if (res != null && res.items.isNotEmpty) {
        _finishWithSuccess(res);
      } else {
        setState(() => _statusText = '所选文件未解析出有效弹幕');
      }
    } catch (_) {
      if (mounted) setState(() => _statusText = '导入弹幕文件失败');
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  void _finishWithSuccess(DanmakuMatchResult res) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    widget.onDanmakuLoaded(res);
    Navigator.pop(context);
    if (messenger == null) return;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: const Duration(milliseconds: 2600),
        content: Row(
          children: [
            const Icon(Icons.check_circle_rounded, color: Colors.greenAccent, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '已从「${res.sourceLabel}」成功加载 ${res.items.length} 条弹幕',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final size = MediaQuery.sizeOf(context);
    final insetsBottom = MediaQuery.viewInsetsOf(context).bottom;
    final availH = (size.height - insetsBottom).clamp(180.0, size.height);
    final maxH = (availH * 0.85).clamp(180.0, 620.0);
    final activeList = _expandedParent != null ? _episodeCandidates : _showCandidates;

    return Padding(
      padding: EdgeInsets.only(bottom: insetsBottom),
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
            child: LayoutBuilder(
              builder: (_, box) {
                final isTightLandscape = box.maxHeight < 250;
                final header = Column(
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
                        const Expanded(
                          child: Text(
                            '弹幕插件与选源匹配',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            widget.currentCount > 0
                                ? '${widget.currentSourceLabel ?? '已装载'} · ${widget.currentCount}条'
                                : '未装载弹幕',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.right,
                            style: TextStyle(fontSize: 11.5, color: theme.colorScheme.primary),
                          ),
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
                              hintText: '输入剧名搜索弹幕源或默认弹幕库...',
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
                    DanmakuPluginFilterBar(
                      plugins: _plugins,
                      selectedProviderId: _selectedProviderId,
                      applying: _applying || _searching,
                      onSelectProvider: (id) => setState(() => _selectedProviderId = id),
                      onSetPreferred: _setPreferredPlugin,
                      onToggleEnabled: _togglePluginEnabled,
                      onAutoRematch: _autoRematch,
                      onImportXml: _importLocalXml,
                    ),
                    if (_statusText != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(_statusText!, style: TextStyle(fontSize: 12, color: theme.hintColor)),
                      ),
                  ],
                );
                final listArea = (_searching || _applying)
                    ? const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
                    : DanmakuCandidateList(
                        candidates: activeList,
                        expandedParent: _expandedParent,
                        hasPlugins: _plugins.isNotEmpty,
                        scrollableInside: !isTightLandscape,
                        onBackFromExpanded: () => setState(() {
                          _expandedParent = null;
                          _episodeCandidates = [];
                        }),
                        onTapCandidate: _onTapCandidate,
                      );
                if (isTightLandscape) {
                  return SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [header, const SizedBox(height: 8), listArea],
                    ),
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [header, const SizedBox(height: 8), Flexible(child: listArea)],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
