import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../../domain/models/col_type.dart';
import '../../core/engine/js_engine.dart';
import '../../core/engine/hiker_ui_actions.dart';
import '../../core/engine/episode_cluster.dart';
import '../../core/router/hiker_action.dart';
import '../../core/database/app_database.dart';
import '../../core/download/download_service.dart';
import '../../core/player/audio_service.dart';
import '../components/col_type_resolver.dart';
import '../components/hiker_rich_text.dart';
import '../components/hiker_embedded_webview.dart';
import '../../core/browser/hiker_browser_service.dart';
import '../components/tv_focusable_card.dart';
import 'downloads_page.dart';
import 'novel_reader_page.dart';
import 'comic_reader_page.dart';
import 'audio_stage_page.dart';
import 'dart:convert';
import 'txt_reader_page.dart';

/// 移动端沉浸式影视二级详情页 (选集矩阵 + 收藏夹 + 换线切换)
class DetailPage extends StatefulWidget {
  final HikerRule rule;
  final RuleItem item;
  final String targetUrl;

  const DetailPage({
    super.key,
    required this.rule,
    required this.item,
    required this.targetUrl,
  });

  @override
  State<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<DetailPage> {
  List<RuleItem> _detailItems = [];
  List<Map<String, String>> _episodes = [];
  String? _pageTitle;
  bool _isLoading = true;
  bool _isFavorite = false;
  String? _errorMessage;
  HikerJsEngine? _jsEngine;

  @override
  void initState() {
    super.initState();
    _checkFavorite();
    _loadDetail();
  }

  Future<void> _checkFavorite() async {
    final fav = await AppDatabase.instance.isFavorite(widget.targetUrl);
    if (mounted) setState(() => _isFavorite = fav);
  }

  Future<void> _toggleFavorite() async {
    if (_isFavorite) {
      await AppDatabase.instance.removeFavorite(widget.targetUrl);
      setState(() => _isFavorite = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已从收藏夹移除')),
        );
      }
    } else {
      await AppDatabase.instance.addFavorite(
        id: widget.targetUrl,
        ruleTitle: widget.rule.title,
        title: widget.item.title,
        detailUrl: widget.targetUrl,
        picUrl: widget.item.img,
      );
      setState(() => _isFavorite = true);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('❤️ 已成功加入收藏夹')),
        );
      }
    }
  }

  Future<void> _loadDetail() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    bool hasReceivedUiAction = false;
    _jsEngine?.dispose();
    _jsEngine = HikerJsEngine(rule: widget.rule);
    _jsEngine!.onInitialResult = (initialItems) {
      if (mounted) {
        setState(() {
          _detailItems = initialItems;
          _isLoading = false;
        });
      }
    };
    _jsEngine!.onUiAction = (action) {
      hasReceivedUiAction = true;
      if (mounted) {
        setState(() {
          _detailItems = HikerUiActions.applyActions(_detailItems, [action]);
          _isLoading = false;
        });
      }
    };

    try {
      await _jsEngine!.initSandbox(
        currentUrl: widget.targetUrl,
        page: 1,
      );

      String code = '';
      String? dynamicTitle;

      // 海阔视界多页面处理核心：如果当前 URL 是 hiker://page/xxx 子页面，直接提取对应子页面的专属 rule 脚本
      if (widget.targetUrl.startsWith('hiker://page/')) {
        final path = widget.targetUrl
            .replaceFirst('hiker://page/', '')
            .split('?')[0]
            .split('##')[0]
            .trim();
        code = _jsEngine!.getSubPageRule(path) ?? '';
        final subPageInfo = _jsEngine!.getSubPage(path);
        if (subPageInfo != null && subPageInfo['name'] != null) {
          dynamicTitle = subPageInfo['name'].toString();
        }
      }

      if (code.isEmpty) {
        code = widget.rule.detailFindRule ?? '';
      }
      // 海阔视界 Next 模块化子页面二级规则查找链 (erji / 二级 / 详情)
      if (code.isEmpty) {
        code = _jsEngine!.getSubPageRule('erji') ??
               _jsEngine!.getSubPageRule('二级') ??
               _jsEngine!.getSubPageRule('detail') ??
               '';
      }
      if (code.isEmpty && widget.rule.pages != null) {
        try {
          final pagesList = jsonDecode(widget.rule.pages!);
          if (pagesList is List) {
            for (final p in pagesList) {
              if (p is Map) {
                final pName = p['name']?.toString() ?? '';
                final pPath = p['path']?.toString() ?? '';
                if (pName.contains('二级') || pName.contains('详情') || pPath == 'erji' || pPath == 'detail') {
                  code = p['rule']?.toString() ?? '';
                  if (code.isNotEmpty) break;
                }
              }
            }
          }
        } catch (_) {}
      }

      List<RuleItem> items = [];
      if (code.isNotEmpty) {
        items = await _jsEngine!.executeCode(code);
      }

      // 智能提取选集列表 (使用 EpisodeCluster 局域聚集与多线路聚合)
      final List<RuleItem> rawEpItems = [];
      for (final it in items) {
        if (EpisodeCluster.isPlayableEpisode(it)) {
          final t = HikerRichText.getPlainText(it.title).trim();
          if (t.isNotEmpty &&
              t != '搜索' &&
              t != '确定' &&
              t != '提交' &&
              t != '重置' &&
              t != '清空' &&
              t != '刷新' &&
              t != '设置') {
            rawEpItems.add(it);
          }
        }
      }

      final clustered = EpisodeCluster.aggregateAndCollapseEpisodes(rawEpItems);
      final eps = <Map<String, String>>[];
      for (final c in clustered) {
        eps.add({
          'title': c.displayTitle,
          'url': c.primaryUrl,
          'backupSources': jsonEncode(
            c.backupSources.map((b) => {'title': b.title, 'url': b.url ?? ''}).toList(),
          ),
        });
      }

      // 仅当父条目明确为流媒体直链且具有影视卡片特征时，才兜底单集
      final hasDirectMedia = widget.item.url != null &&
          (widget.item.url!.contains('.m3u8') ||
           widget.item.url!.contains('.mp4') ||
           widget.item.url!.contains('#isVideo=true#') ||
           widget.item.url!.startsWith('video://'));
      if (eps.isEmpty && hasDirectMedia) {
        eps.add({
          'title': HikerRichText.getPlainText(widget.item.title).trim().isNotEmpty
              ? HikerRichText.getPlainText(widget.item.title).trim()
              : '立即播放',
          'url': widget.item.url!,
        });
      }

      setState(() {
        if (dynamicTitle != null && dynamicTitle.isNotEmpty) {
          _pageTitle = dynamicTitle;
        }
        if (!hasReceivedUiAction || _detailItems.isEmpty) {
          _detailItems = items.isNotEmpty ? items : [widget.item];
        }
        _episodes = eps;
        _isLoading = false;
      });
    } catch (e) {
      setState(() {
        _errorMessage = e.toString();
        _isLoading = false;
      });
    }
  }

  bool get _isSeriesDetailMode {
    // 1. 如果包含输入框组件，绝对不是影视详情选集页
    if (_detailItems.any((it) => it.colType == ArticleColType.input)) {
      return false;
    }

    final rawTitle = HikerRichText.getPlainText(_pageTitle ?? widget.item.title).trim();
    // 2. 如果页面标题为明显非影视功能页
    if (rawTitle == '搜索' || rawTitle.contains('设置') || rawTitle.contains('管理') || rawTitle == '我的') {
      return false;
    }

    // 3. 统计选集：必须有选集
    if (_episodes.isEmpty) return false;

    // 4. 如果只有 1 个 episode，但它的标题叫"搜索"、"确定"、"提交"、"设置"或"立即播放"，且无封面图，绝不是剧集
    if (_episodes.length == 1) {
      final epTitle = _episodes.first['title'] ?? '';
      if (epTitle == '搜索' || epTitle == '立即播放' || epTitle == '提交' || epTitle == '确定') {
        return false;
      }
      final hasCover = widget.item.img != null &&
          widget.item.img!.isNotEmpty &&
          !widget.item.img!.startsWith('hiker://');
      return hasCover;
    }

    return true;
  }

  bool get _isComic {
    final col = widget.rule.colType.toLowerCase();
    final title = (widget.rule.title + widget.item.title).toLowerCase();
    return col.contains('comic') || title.contains('漫画') || title.contains('comic');
  }

  bool get _isNovel {
    final col = widget.rule.colType.toLowerCase();
    final ruleType = (widget.rule.type ?? '').toLowerCase();
    final title = (widget.rule.title + widget.item.title).toLowerCase();
    return ruleType == 'read' || col.contains('novel') || col.contains('book') || title.contains('小说') || title.contains('阅读');
  }

  bool get _isAudio {
    final col = widget.rule.colType.toLowerCase();
    final title = (widget.rule.title + widget.item.title).toLowerCase();
    return col.contains('audio') || col.contains('music') || title.contains('听书') || title.contains('音乐') || title.contains('电台');
  }

  void _playFirstEpisode() {
    if (_episodes.isNotEmpty) {
      _navigateToMedia(
        url: _episodes.first['url']!,
        title: '${widget.item.title} - ${_episodes.first['title']}',
        index: 0,
      );
    } else {
      _navigateToMedia(
        url: widget.targetUrl,
        title: widget.item.title,
        index: 0,
      );
    }
  }

  void _navigateToMedia({required String url, required String title, int index = 0}) {
    // 0. 指令与交互协议智能分流 (如选集内嵌 select://切换画质、toast://提示、copy://复制)
    if (url.startsWith('toast://') ||
        url.startsWith('copy://') ||
        url.startsWith('share://') ||
        url.startsWith('input://') ||
        url.startsWith('select://') ||
        url.startsWith('confirm://') ||
        (url.startsWith('hiker://') && !url.startsWith('hiker://video'))) {
      HikerActionDispatcher.dispatchClick(
        context: context,
        item: RuleItem(title: title, url: url),
        rule: widget.rule,
        onVarChanged: (k, v) => AppDatabase.instance.putVar(k, v),
        onRefresh: _loadDetail,
        onUpdateItems: (items) {
          if (mounted) setState(() => _detailItems = items);
        },
        onUiAction: (action) {
          if (mounted) {
            setState(() {
              _detailItems = HikerUiActions.applyActions(_detailItems, [action]);
            });
          }
        },
        onPlayVideo: (playUrl, playTitle) => _navigateToMedia(url: playUrl, title: playTitle, index: index),
        currentUrl: widget.targetUrl,
      );
      return;
    }

    // 1. Txt 文本阅读器智能分流
    if (url.startsWith('txt://') || url.toLowerCase().split('?')[0].endsWith('.txt')) {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => TxtReaderPage(
            title: widget.item.title,
            url: url.startsWith('http') ? url : null,
            filePath: !url.startsWith('http') ? url : null,
            initialText: widget.item.desc,
          ),
        ),
      );
      return;
    }

    // 1. 小说文本阅读器智能分流
    if (_isNovel || url.startsWith('read://')) {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => NovelReaderPage(
            bookTitle: widget.item.title,
            chapterTitle: _episodes.isNotEmpty ? _episodes[index]['title']! : title,
            initialContent: widget.item.desc ?? '正在载入正文...',
            chapters: _episodes,
            initialChapterIndex: index,
            rule: widget.rule,
            detailUrl: widget.targetUrl,
          ),
        ),
      );
      return;
    }

    // 2. 漫画多模阅读器智能分流
    if (_isComic || url.startsWith('comic://')) {
      final List<String> imgs = [];
      for (final it in _detailItems) {
        if (it.img != null && it.img!.isNotEmpty) imgs.add(it.img!);
      }
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ComicReaderPage(
            comicTitle: widget.item.title,
            episodeTitle: _episodes.isNotEmpty ? _episodes[index]['title']! : title,
            images: imgs,
            episodes: _episodes,
            initialEpisodeIndex: index,
            rule: widget.rule,
            detailUrl: widget.targetUrl,
          ),
        ),
      );
      return;
    }

    // 3. 音频流/听书/音乐智能分流
    if (_isAudio || url.contains('.mp3') || url.contains('.flac') || url.contains('.m4a')) {
      final track = AudioTrack(
        id: url,
        title: _episodes.isNotEmpty ? _episodes[index]['title']! : title,
        artist: widget.item.title,
        url: url,
        coverUrl: widget.item.img,
        ruleTitle: widget.rule.title,
        detailUrl: widget.targetUrl,
      );
      final playlist = _episodes.map((ep) => AudioTrack(
        id: ep['url']!,
        title: ep['title']!,
        artist: widget.item.title,
        url: ep['url']!,
        coverUrl: widget.item.img,
        ruleTitle: widget.rule.title,
        detailUrl: widget.targetUrl,
      )).toList();

      AudioService.instance.playTrack(track, playlist: playlist);
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => const AudioStagePage(),
          fullscreenDialog: true,
        ),
      );
      return;
    }

    // 4. 视频播放器 (默认流媒体通道)
    Navigator.of(context).pushNamed(
      '/player',
      arguments: {
        'videoUrl': url,
        'title': title,
        'ruleTitle': widget.rule.title,
        'detailUrl': widget.targetUrl,
        'episodes': _episodes,
        'initialEpisodeIndex': index,
      },
    );
  }

  void _openBatchDownloadSheet() {
    if (_episodes.isEmpty) {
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
            final isAllSelected = selectedIndices.length == _episodes.length;

            return SafeArea(
              child: Container(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(context).size.height * 0.75,
                ),
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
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
                                  List.generate(_episodes.length, (i) => i),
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
                        itemCount: _episodes.length,
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 4,
                          mainAxisSpacing: 10,
                          crossAxisSpacing: 10,
                          childAspectRatio: 2.2,
                        ),
                        itemBuilder: (gridCtx, idx) {
                          final ep = _episodes[idx];
                          final isSelected = selectedIndices.contains(idx);

                          return InkWell(
                            borderRadius: BorderRadius.circular(10),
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
                                        .surfaceVariant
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
                                HikerRichText.getPlainText(ep['title'] ?? '${idx + 1}'),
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
                                  final ep = _episodes[idx];
                                  final epTitle = ep['title'] ?? '第${idx + 1}集';
                                  final epUrl = ep['url'] ?? '';
                                  final taskId =
                                      '${widget.rule.title}_${widget.item.title}_$epTitle'
                                          .replaceAll(
                                              RegExp(r'[\\/:*?"<>| ]'), '_');

                                  await DownloadService.instance.enqueueTask(
                                    id: taskId,
                                    ruleTitle: widget.rule.title,
                                    seriesTitle: widget.item.title,
                                    episodeTitle: epTitle,
                                    videoUrl: epUrl,
                                  );
                                }

                                if (mounted) {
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

  @override
  void dispose() {
    _jsEngine?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_pageTitle ?? widget.item.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            icon: const Icon(Icons.download_for_offline_outlined),
            tooltip: '离线管理',
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const DownloadsPage()),
              );
            },
          ),
          IconButton(
            icon: Icon(
              _isFavorite ? Icons.favorite : Icons.favorite_border,
              color: _isFavorite ? Colors.red : null,
            ),
            tooltip: _isFavorite ? '取消收藏' : '加入收藏',
            onPressed: _toggleFavorite,
          ),
          IconButton(
            icon: const Icon(Icons.security_outlined),
            tooltip: '网页过盾验证',
            onPressed: () {
              String target = widget.targetUrl.startsWith('http')
                  ? widget.targetUrl
                  : (widget.rule.url.startsWith('http') ? widget.rule.url : '');
              if (target.contains('##')) {
                final parts = target.split('##');
                for (final p in parts) {
                  if (p.startsWith('http://') || p.startsWith('https://')) {
                    target = p;
                    break;
                  }
                }
              }
              if (!target.startsWith('http')) {
                final m = RegExp(r'https?://[a-zA-Z0-9.\-_]+').firstMatch(widget.rule.findRule ?? '');
                if (m != null) target = m.group(0)!;
              }
              if (target.startsWith('http')) {
                HikerBrowserService.instance.openCaptchaModal(
                  context,
                  url: target,
                  ruleTitle: widget.rule.title,
                  onVerified: _loadDetail,
                );
              }
            },
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: '刷新',
            onPressed: _loadDetail,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _errorMessage != null
              ? Center(child: Text('详情加载失败: $_errorMessage'))
              : _buildDetailContent(context),
    );
  }

  Widget _buildDetailContent(BuildContext context) {
    final theme = Theme.of(context);

    // 网页型子页面/二级页面对齐：若返回单条 x5_webview_single 或声明 float，直接以沉浸式内嵌容器渲染
    final isSingleWebview = _detailItems.length == 1 &&
        _detailItems.first.colType == ArticleColType.x5WebviewSingle;
    final isFloatWebview = _detailItems.any((it) =>
        it.colType == ArticleColType.x5WebviewSingle &&
        (it.desc?.contains('float') ?? false));
    final isItemWebview =
        widget.item.colType == ArticleColType.x5WebviewSingle;

    if (isSingleWebview || isFloatWebview || isItemWebview) {
      final webItem = isSingleWebview
          ? _detailItems.first
          : (_detailItems.firstWhere(
              (it) => it.colType == ArticleColType.x5WebviewSingle,
              orElse: () => widget.item,
            ));
      final targetWebUrl = (webItem.url ?? widget.targetUrl).trim();
      if (targetWebUrl.startsWith('http://') ||
          targetWebUrl.startsWith('https://')) {
        return HikerEmbeddedWebview(
          url: targetWebUrl,
          ruleTitle: _pageTitle ?? widget.item.title,
          extra: webItem.extra,
          onMediaDetected: (streamUrl) => _navigateToMedia(
            url: streamUrl,
            title: _pageTitle ?? widget.item.title,
          ),
        );
      }
    }

    if (_isSeriesDetailMode) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // 1. 顶部剧集 Hero 海报与操作横幅
          _buildHeroHeader(context),
          const SizedBox(height: 20),

          // 2. 选集矩阵 (如果解析出剧集)
          if (_episodes.isNotEmpty) ...[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Icon(
                      _isNovel
                          ? Icons.menu_book
                          : (_isComic
                              ? Icons.auto_stories
                              : (_isAudio
                                  ? Icons.queue_music
                                  : Icons.playlist_play)),
                      color: Colors.indigo,
                      size: 24,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      _isNovel
                          ? '章节目录 (共 ${_episodes.length} 章)'
                          : (_isComic
                              ? '选集话数 (共 ${_episodes.length} 话)'
                              : (_isAudio
                                  ? '曲目列表 (共 ${_episodes.length} 首)'
                                  : '选集播放 (共 ${_episodes.length} 集)')),
                      style: const TextStyle(
                          fontSize: 17, fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
                TextButton.icon(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  icon: const Icon(Icons.download_rounded, size: 18),
                  label: const Text('离线缓存'),
                  onPressed: _openBatchDownloadSheet,
                ),
              ],
            ),
            const SizedBox(height: 12),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 4,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 2.2,
              ),
              itemCount: _episodes.length,
              itemBuilder: (ctx, idx) {
                final ep = _episodes[idx];
                final epTitle = ep['title'] ?? '${idx + 1}';
                final cleanTitle = HikerRichText.getPlainText(epTitle);
                final isHighlighted = HikerRichText.isHighlighted(epTitle);
                return TvFocusable(
                  onTap: () => _navigateToMedia(
                    url: ep['url']!,
                    title: '${widget.item.title} - $cleanTitle',
                    index: idx,
                  ),
                  child: Container(
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: isHighlighted
                          ? theme.colorScheme.primary
                          : theme.colorScheme.primaryContainer.withOpacity(0.5),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: isHighlighted
                            ? theme.colorScheme.primary
                            : theme.colorScheme.primary.withOpacity(0.2),
                      ),
                    ),
                    child: Text(
                      cleanTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: isHighlighted ? Colors.white : theme.colorScheme.primary,
                      ),
                    ),
                  ),
                );
              },
            ),
            const Divider(height: 36),
          ],

          // 3. 其它相关推荐与动态项 (严格遵循 60 栅格流体排版，杜绝单列粗暴拉伸)
          Builder(
            builder: (ctx) {
              final remainingItems = _detailItems
                  .where((it) =>
                      it.colType != ArticleColType.flexButton &&
                      it.colType != ArticleColType.scrollButton)
                  .toList();
              if (remainingItems.isEmpty) return const SizedBox.shrink();

              return StaggeredGrid.count(
                crossAxisCount: 60,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                children: ColTypeResolver.buildFlowTiles(
                  context: context,
                  items: remainingItems,
                  onItemTap: (it) {
                    HikerActionDispatcher.dispatchClick(
                      context: context,
                      item: it,
                      rule: widget.rule,
                      onVarChanged: (k, v) => AppDatabase.instance.putVar(k, v),
                      onRefresh: _loadDetail,
                      onUpdateItems: (items) {
                        if (mounted) {
                          setState(() {
                            _detailItems = items;
                          });
                        }
                      },
                      onUiAction: (action) {
                        if (mounted) {
                          setState(() {
                            _detailItems = HikerUiActions.applyActions(_detailItems, [action]);
                          });
                        }
                      },
                      onPlayVideo: (url, title) => _navigateToMedia(url: url, title: title),
                      currentUrl: widget.targetUrl,
                    );
                  },
                  onPlayMedia: (streamUrl) => _navigateToMedia(url: streamUrl, title: widget.item.title),
                ),
              );
            },
          ),
        ],
      );
    }

    return RefreshIndicator(
      onRefresh: _loadDetail,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: StaggeredGrid.count(
          crossAxisCount: 60,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          children: ColTypeResolver.buildFlowTiles(
            context: context,
            items: _detailItems,
            onItemTap: (it) {
              HikerActionDispatcher.dispatchClick(
                context: context,
                item: it,
                rule: widget.rule,
                onVarChanged: (k, v) => AppDatabase.instance.putVar(k, v),
                onRefresh: _loadDetail,
                onUpdateItems: (items) {
                  if (mounted) setState(() => _detailItems = items);
                },
                onUiAction: (action) {
                  if (mounted) {
                    setState(() {
                      _detailItems = HikerUiActions.applyActions(_detailItems, [action]);
                    });
                  }
                },
                onPlayVideo: (url, title) => _navigateToMedia(url: url, title: title),
                currentUrl: widget.targetUrl,
              );
            },
            onPlayMedia: (streamUrl) => _navigateToMedia(url: streamUrl, title: widget.item.title),
          ),
        ),
      ),
    );
  }

  Widget _buildHeroHeader(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceVariant.withOpacity(0.4),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 封面图
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(
                  width: 105,
                  height: 145,
                  child: widget.item.img != null && widget.item.img!.isNotEmpty
                      ? CachedNetworkImage(
                          imageUrl: widget.item.img!,
                          fit: BoxFit.cover,
                          errorWidget: (_, __, ___) => Container(color: Colors.grey.withOpacity(0.2)),
                        )
                      : Container(color: Colors.grey.withOpacity(0.2)),
                ),
              ),
              const SizedBox(width: 16),
              // 标题、来源与简介
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.item.title,
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primaryContainer,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        widget.rule.title,
                        style: TextStyle(fontSize: 11, color: theme.colorScheme.primary),
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (widget.item.desc != null && widget.item.desc!.isNotEmpty)
                      Text(
                        widget.item.desc!,
                        style: TextStyle(fontSize: 12, color: theme.hintColor),
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          // 播放主行动按钮行
          Row(
            children: [
              Expanded(
                child: TvFocusable(
                  onTap: _playFirstEpisode,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    icon: Icon(
                      _isNovel
                          ? Icons.menu_book
                          : (_isComic
                              ? Icons.auto_stories
                              : (_isAudio ? Icons.headphones : Icons.play_arrow)),
                    ),
                    label: Text(
                      _isNovel
                          ? (_episodes.isNotEmpty ? '立即阅读 第一章' : '立即开始阅读')
                          : (_isComic
                              ? (_episodes.isNotEmpty ? '立即阅览 第一话' : '立即开始阅览')
                              : (_isAudio
                                  ? (_episodes.isNotEmpty ? '立即收听 第一集' : '立即开始收听')
                                  : (_episodes.isNotEmpty ? '立即播放 第一集' : '立即开始播放'))),
                    ),
                    onPressed: _playFirstEpisode,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              TvFocusable(
                onTap: _toggleFavorite,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
                  ),
                  icon: Icon(
                    _isFavorite ? Icons.favorite : Icons.favorite_border,
                    color: _isFavorite ? Colors.red : null,
                  ),
                  label: Text(_isFavorite ? '已收藏' : '收藏'),
                  onPressed: _toggleFavorite,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
