import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../../domain/models/col_type.dart';
import '../../core/engine/js_engine.dart';
import '../../core/engine/hiker_isolate_runner.dart';
import '../../core/engine/hiker_ui_actions.dart';
import '../../core/engine/episode_cluster.dart';
import '../../core/router/hiker_action.dart';
import '../../core/router/hiker_action_parser.dart';
import '../../core/router/hiker_media_router.dart';
import '../../core/database/app_database.dart';
import '../../core/device/device_profile.dart';
import '../../core/player/audio_service.dart';
import '../components/col_type_resolver.dart';
import '../components/hiker_rich_text.dart';
import '../components/hiker_embedded_webview.dart';
import '../../core/browser/hiker_browser_service.dart';
import 'downloads_page.dart';
import 'novel_reader_page.dart';
import 'comic_reader_page.dart';
import 'dart:convert';
import 'txt_reader_page.dart';
import 'detail/detail_batch_download_sheet.dart';
import 'detail/detail_hero_header.dart';
import 'detail/detail_episode_grid.dart';

/// 移动端沉浸式影视二级详情页 (选集矩阵 + 收藏夹 + 换线切换)
class DetailPage extends StatefulWidget {
  final HikerRule rule;
  final RuleItem item;
  final String targetUrl;
  final String? inlineRule;
  final String? autoPlayEpisodeTitle;

  const DetailPage({
    super.key,
    required this.rule,
    required this.item,
    required this.targetUrl,
    this.inlineRule,
    this.autoPlayEpisodeTitle,
  });

  @override
  State<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<DetailPage> {
  List<RuleItem> _detailItems = [];
  List<Map<String, String>> _episodes = [];
  List<ClusteredEpisode> _clusteredEpisodes = [];
  int _maxLineCount = 1;
  bool _hasAutoPlayedFromHistory = false;
  String? _pageTitle;
  bool _isLoading = true;
  bool _isFavorite = false;
  bool _isEpisodesReversed = false;
  String? _errorMessage;
  HikerIsolateRunner? _jsEngine;

  // 选集点击过渡与多路由压栈守卫
  int? _openingEpisodeIndex;
  bool _isOpeningMedia = false;

  late String _cleanTargetUrl;
  String? _effectiveInlineRule;

  @override
  void initState() {
    super.initState();
    _cleanTargetUrl = widget.targetUrl;
    _effectiveInlineRule = widget.inlineRule;
    if (_cleanTargetUrl.contains('@rule=')) {
      final parts = _cleanTargetUrl.split('@rule=');
      _cleanTargetUrl = parts[0].trim();
      if ((_effectiveInlineRule == null || _effectiveInlineRule!.isEmpty) &&
          parts.length > 1) {
        _effectiveInlineRule = parts.sublist(1).join('@rule=').trim();
      }
    }
    _checkFavorite();
    _loadDetail();
  }

  Future<void> _checkFavorite() async {
    final fav = await AppDatabase.instance.isFavorite(_cleanTargetUrl);
    if (mounted) setState(() => _isFavorite = fav);
  }

  Future<void> _toggleFavorite() async {
    if (_isFavorite) {
      await AppDatabase.instance.removeFavorite(_cleanTargetUrl);
      setState(() => _isFavorite = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已从收藏夹移除')),
        );
      }
    } else {
      await AppDatabase.instance.addFavorite(
        id: _cleanTargetUrl,
        ruleTitle: widget.rule.title,
        title: widget.item.title,
        detailUrl: _cleanTargetUrl,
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
    final engine = HikerIsolateRunner(rule: widget.rule);
    _jsEngine = engine;
    engine.onInitialResult = (initialItems) {
      if (mounted && _jsEngine == engine) {
        setState(() {
          _detailItems = initialItems;
          _isLoading = false;
        });
      }
    };
    engine.onUiAction = (action) {
      hasReceivedUiAction = true;
      if (mounted && _jsEngine == engine) {
        setState(() {
          _detailItems = HikerUiActions.applyActions(_detailItems, [action]);
          _isLoading = false;
        });
      }
    };

    final pageParams = HikerActionDispatcher.extractPageParams(
      widget.item,
      _cleanTargetUrl,
    );

    try {
      await engine.initSandbox(
        currentUrl: _cleanTargetUrl,
        page: 1,
        initialPageParams: pageParams,
      );

      if (!mounted || _jsEngine != engine) return;
      String code = '';
      String? dynamicTitle;

      if (_effectiveInlineRule != null &&
          _effectiveInlineRule!.trim().isNotEmpty) {
        code = HikerJsEngine.cleanJsCodePrefix(_effectiveInlineRule!);
      }

      // 海阔视界多页面处理核心：如果当前 URL 是 hiker://page/xxx 子页面，直接提取对应子页面的专属 rule 脚本
      if (code.isEmpty && _cleanTargetUrl.startsWith('hiker://page/')) {
        final path = _cleanTargetUrl
            .replaceFirst(RegExp(r'^hiker:\/\/page\/'), '')
            .split('?')[0]
            .split('#')[0]
            .trim();
        code = (await engine.getSubPageRule(path)) ?? '';
        final subPageInfo = (await engine.getSubPage(path));
        if (subPageInfo != null && subPageInfo['name'] != null) {
          dynamicTitle = subPageInfo['name'].toString();
        }
      }

      if (code.isEmpty) {
        code = widget.rule.detailFindRule ?? '';
      }
      // 海阔视界 Next 模块化子页面二级规则查找链 (erji / 二级 / 详情)
      if (code.isEmpty) {
        code = (await engine.getSubPageRule('erji')) ??
            (await engine.getSubPageRule('二级')) ??
            (await engine.getSubPageRule('detail')) ??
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
                if (pName.contains('二级') ||
                    pName.contains('详情') ||
                    pPath == 'erji' ||
                    pPath == 'detail') {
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
        items = await engine.executeCode(code);
      }

      if (!mounted || _jsEngine != engine) return;
      // 智能提取选集列表 (使用 EpisodeCluster 上下文多线路聚合与收敛)
      final clustered = EpisodeCluster.aggregateAndCollapseEpisodes(items);
      final eps = <Map<String, String>>[];
      int maxLines = 1;

      for (final c in clustered) {
        if (c.lineCount > maxLines) {
          maxLines = c.lineCount;
        }
        final fusedUrl = c.toFusedPlaybackPayload();
        eps.add({
          'title': c.displayTitle,
          'url': fusedUrl,
          'primaryUrl': c.primaryUrl,
          'lineCount': c.lineCount.toString(),
          'backupSources': jsonEncode(
            c.sources.isNotEmpty
                ? c.sources
                    .where((s) => s.url.trim() != c.primaryUrl.trim())
                    .map((s) => s.toJson())
                    .toList()
                : c.backupSources
                    .where((b) => (b.url ?? '').trim() != c.primaryUrl.trim())
                    .map((b) => {'name': b.title, 'url': b.url ?? ''})
                    .toList(),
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
          'title':
              HikerRichText.getPlainText(widget.item.title).trim().isNotEmpty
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
        _clusteredEpisodes = clustered;
        _maxLineCount = maxLines;
        _episodes = eps;
        _isLoading = false;
      });

      // 从历史足迹回溯进入：刷新详情页拿到最新直链后自动续播对应集数
      if (!_hasAutoPlayedFromHistory &&
          widget.autoPlayEpisodeTitle != null &&
          widget.autoPlayEpisodeTitle!.isNotEmpty &&
          eps.isNotEmpty) {
        _hasAutoPlayedFromHistory = true;
        final targetEp =
            HikerRichText.getPlainText(widget.autoPlayEpisodeTitle!).trim();
        var matchIdx = eps.indexWhere(
          (ep) =>
              HikerRichText.getPlainText(ep['title'] ?? '').trim() == targetEp,
        );
        if (matchIdx < 0 && eps.length == 1) {
          matchIdx = 0;
        }
        if (matchIdx >= 0) {
          final matched = eps[matchIdx];
          final epUrl = matched['url'] ?? '';
          if (epUrl.isNotEmpty) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted) return;
              _navigateToMedia(
                url: epUrl,
                title: '${widget.item.title} - ${matched['title'] ?? ''}',
                index: matchIdx,
              );
            });
          }
        }
      }
    } catch (e) {
      if (!mounted || _jsEngine != engine) return;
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

    final rawTitle =
        HikerRichText.getPlainText(_pageTitle ?? widget.item.title).trim();
    // 2. 如果页面标题为明显非影视功能页
    if (rawTitle == '搜索' ||
        rawTitle.contains('设置') ||
        rawTitle.contains('管理') ||
        rawTitle == '我的') {
      return false;
    }

    // 3. 统计选集：必须有选集
    if (_episodes.isEmpty) return false;

    // 4. 如果只有 1 个 episode，但它的标题叫"搜索"、"确定"、"提交"、"设置"或"立即播放"，且无封面图，绝不是剧集
    if (_episodes.length == 1) {
      final epTitle = _episodes.first['title'] ?? '';
      if (epTitle == '搜索' ||
          epTitle == '立即播放' ||
          epTitle == '提交' ||
          epTitle == '确定') {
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
    return col.contains('comic') ||
        title.contains('漫画') ||
        title.contains('comic');
  }

  bool get _isNovel {
    final col = widget.rule.colType.toLowerCase();
    final ruleType = (widget.rule.type ?? '').toLowerCase();
    final title = (widget.rule.title + widget.item.title).toLowerCase();
    return ruleType == 'read' ||
        col.contains('novel') ||
        col.contains('book') ||
        title.contains('小说') ||
        title.contains('阅读');
  }

  bool get _isAudio {
    return HikerMediaRouter.prefersAudio(widget.rule) ||
        RegExp(r'听书|有声书|音乐|电台').hasMatch(widget.item.title);
  }

  void _playFirstEpisode() {
    if (_isOpeningMedia) return;
    if (_episodes.isNotEmpty) {
      _navigateToMedia(
        url: _episodes.first['url']!,
        title: '${widget.item.title} - ${_episodes.first['title']}',
        index: 0,
      );
    } else {
      _navigateToMedia(
        url: _cleanTargetUrl,
        title: widget.item.title,
        index: 0,
      );
    }
  }

  void _navigateToMedia({
    required String url,
    required String title,
    int index = 0,
    bool resolvedVideo = false,
  }) {
    // 防重复连续点击与多路由压栈守卫：彻底杜绝连击导致多次进入播放页面
    if (_isOpeningMedia) return;
    _isOpeningMedia = true;

    // 若通过通用瀑布流点击具体集数（默认 index=0），自动从已聚类选集中匹配真实索引，确保播放器选集高亮与连播精准
    int resolvedIndex = index;
    if (resolvedIndex == 0 && _episodes.isNotEmpty) {
      final byUrl = _episodes
          .indexWhere((ep) => ep['url'] == url || ep['primaryUrl'] == url);
      if (byUrl >= 0) {
        resolvedIndex = byUrl;
      } else {
        final cleanTargetTitle = HikerRichText.getPlainText(title).trim();
        final byTitle = _episodes.indexWhere(
          (ep) =>
              HikerRichText.getPlainText(ep['title'] ?? '').trim() ==
              cleanTargetTitle,
        );
        if (byTitle >= 0) {
          resolvedIndex = byTitle;
        }
      }
    }

    _openingEpisodeIndex = resolvedIndex;
    if (mounted) setState(() {});

    // 4 秒安全超时兜底解锁，避免非预期异常导致界面永久锁死
    Future.delayed(const Duration(seconds: 4), () {
      if (mounted && _isOpeningMedia) {
        setState(() {
          _isOpeningMedia = false;
          _openingEpisodeIndex = null;
        });
      }
    });

    final navigation = resolvedVideo
        ? HikerNavigation(kind: HikerNavKind.video, url: url)
        : HikerActionParser.parseNavigation(url, preferAudio: _isAudio);
    final isEpisode = _episodes.any(
        (episode) => episode['url'] == url || episode['primaryUrl'] == url);
    final isDeferred = const {'lazyRule', 'lazy', 'webLazyRule'}
        .contains(HikerActionParser.parseScriptAction(url)?.marker);
    final playAsAudio = navigation.kind == HikerNavKind.audio ||
        (_isAudio && isEpisode && navigation.kind == HikerNavKind.unknown);
    final isVideoEpisode = isEpisode &&
        !_isAudio &&
        !_isNovel &&
        !_isComic &&
        (navigation.kind == HikerNavKind.browser || isDeferred);
    final isNovel = navigation.kind == HikerNavKind.novel ||
        (navigation.kind == HikerNavKind.unknown && _isNovel && !playAsAudio);
    final isComic = navigation.kind == HikerNavKind.comic ||
        navigation.kind == HikerNavKind.pics ||
        (navigation.kind == HikerNavKind.unknown && _isComic && !playAsAudio);
    // 0. 指令与交互协议智能分流 (如选集内嵌 select://切换画质、toast://提示、copy://复制)
    if (!playAsAudio &&
        !isVideoEpisode &&
        !isNovel &&
        !isComic &&
        navigation.kind != HikerNavKind.video &&
        (isDeferred ||
            url.startsWith('toast://') ||
            url.startsWith('copy://') ||
            url.startsWith('share://') ||
            url.startsWith('input://') ||
            url.startsWith('select://') ||
            url.startsWith('confirm://') ||
            (url.startsWith('hiker://') && !url.startsWith('hiker://video')))) {
      if (mounted) {
        setState(() {
          _isOpeningMedia = false;
          _openingEpisodeIndex = null;
        });
      }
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
              _detailItems =
                  HikerUiActions.applyActions(_detailItems, [action]);
            });
          }
        },
        onPlayVideo: (playUrl, playTitle) => _navigateToMedia(
            url: playUrl, title: playTitle, index: index, resolvedVideo: true),
        currentUrl: _cleanTargetUrl,
      );
      return;
    }

    // 1. Txt 文本阅读器智能分流
    if (navigation.kind == HikerNavKind.txt) {
      if (mounted) {
        setState(() {
          _isOpeningMedia = false;
          _openingEpisodeIndex = null;
        });
      }
      final path = navigation.url;
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => TxtReaderPage(
            title: widget.item.title,
            url: path.startsWith('http') ? path : null,
            filePath: !path.startsWith('http') ? path : null,
            initialText: widget.item.desc,
          ),
        ),
      );
      return;
    }

    // 1. 小说文本阅读器智能分流
    if (isNovel) {
      if (mounted) {
        setState(() {
          _isOpeningMedia = false;
          _openingEpisodeIndex = null;
        });
      }
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => NovelReaderPage(
            bookTitle: widget.item.title,
            chapterTitle:
                isEpisode ? _episodes[resolvedIndex]['title']! : title,
            initialContent: widget.item.desc ?? '正在载入正文...',
            chapters: _readerChapters(url, title, isEpisode),
            initialChapterIndex: isEpisode ? resolvedIndex : 0,
            rule: widget.rule,
            detailUrl: _cleanTargetUrl,
          ),
        ),
      );
      return;
    }

    // 2. 漫画多模阅读器智能分流
    if (isComic) {
      if (mounted) {
        setState(() {
          _isOpeningMedia = false;
          _openingEpisodeIndex = null;
        });
      }
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ComicReaderPage(
            comicTitle: widget.item.title,
            episodeTitle:
                isEpisode ? _episodes[resolvedIndex]['title']! : title,
            images: navigation.picUrls ?? const [],
            episodes: _readerChapters(url, title, isEpisode),
            initialEpisodeIndex: isEpisode ? resolvedIndex : 0,
            rule: widget.rule,
            detailUrl: _cleanTargetUrl,
          ),
        ),
      );
      return;
    }

    // 3. 音频流/听书/音乐智能分流
    if (playAsAudio) {
      if (mounted) {
        setState(() {
          _isOpeningMedia = false;
          _openingEpisodeIndex = null;
        });
      }
      final playlist = [
        for (var i = 0; i < _episodes.length; i++)
          _audioTrack(_episodes[i]['url']!, _episodes[i]['title']!,
              episodeIndex: i),
      ];
      final track =
          isEpisode ? playlist[resolvedIndex] : _audioTrack(url, title);
      HikerMediaRouter.openAudio(context, track, playlist: playlist);
      return;
    }

    // 4. 视频播放器 (默认流媒体通道)
    Navigator.of(context).pushNamed(
      '/player',
      arguments: {
        'videoUrl':
            navigation.kind == HikerNavKind.video ? navigation.url : url,
        'title': title,
        'ruleTitle': widget.rule.title,
        'detailUrl': _cleanTargetUrl,
        'episodes': _episodes,
        'initialEpisodeIndex': resolvedIndex,
      },
    ).then((_) {
      if (mounted) {
        setState(() {
          _isOpeningMedia = false;
          _openingEpisodeIndex = null;
        });
      }
    });
  }

  List<Map<String, dynamic>> _readerChapters(
      String url, String title, bool isEpisode) {
    if (!isEpisode) {
      final item = _detailItems.where((item) => item.url == url).firstOrNull;
      return [
        {'url': url, 'title': title, 'extra': item?.extra ?? widget.item.extra},
      ];
    }
    return [
      for (var i = 0; i < _episodes.length; i++)
        {
          ..._episodes[i],
          if (i < _clusteredEpisodes.length)
            'extra': _clusteredEpisodes[i].primaryItem.extra,
        },
    ];
  }

  void _playDetectedMedia(String url, String title) {
    HikerMediaRouter.openDetected(
      context,
      url,
      title: title,
      rule: widget.rule,
      detailUrl: _cleanTargetUrl,
      onVideo: (url, title) =>
          _navigateToMedia(url: url, title: title, resolvedVideo: true),
    );
  }

  AudioTrack _audioTrack(String url, String title, {int? episodeIndex}) {
    final item =
        episodeIndex != null && episodeIndex < _clusteredEpisodes.length
            ? _clusteredEpisodes[episodeIndex].primaryItem
            : null;
    return AudioTrack(
      id: url,
      title: title,
      artist: widget.item.title,
      url: url,
      coverUrl: widget.item.img,
      ruleTitle: widget.rule.title,
      rule: widget.rule,
      detailUrl: _cleanTargetUrl,
      pageParams: HikerActionDispatcher.extractPageParams(
          item, _cleanTargetUrl, _jsEngine?.pageParams),
    );
  }

  void _openBatchDownloadSheet() {
    DetailBatchDownloadSheet.show(
      context: context,
      episodes: _episodes,
      ruleTitle: widget.rule.title,
      seriesTitle: widget.item.title,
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
        title: Text(
          HikerRichText.getPlainText(_pageTitle ?? widget.item.title),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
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
              String target = _cleanTargetUrl.startsWith('http')
                  ? _cleanTargetUrl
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
                final m = RegExp(r'https?://[a-zA-Z0-9.\-_]+')
                    .firstMatch(widget.rule.findRule ?? '');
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
      body: Stack(
        children: [
          _isLoading
              ? const Center(child: CircularProgressIndicator())
              : _errorMessage != null
                  ? Center(child: Text('详情加载失败: $_errorMessage'))
                  : _buildDetailContent(context),
          if (_isOpeningMedia)
            Positioned(
              bottom: 24,
              left: 20,
              right: 20,
              child: Center(
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0.0, end: 1.0),
                  duration: const Duration(milliseconds: 220),
                  builder: (context, value, child) => Opacity(
                    opacity: value,
                    child: Transform.translate(
                      offset: Offset(0, 10 * (1 - value)),
                      child: child,
                    ),
                  ),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 18, vertical: 11),
                    decoration: BoxDecoration(
                      color: Colors.black.withOpacity(0.88),
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(
                        color: Theme.of(context)
                            .colorScheme
                            .primary
                            .withOpacity(0.55),
                        width: 1.2,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Theme.of(context)
                              .colorScheme
                              .primary
                              .withOpacity(0.28),
                          blurRadius: 16,
                          spreadRadius: 2,
                        ),
                      ],
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.2,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                        ),
                        const SizedBox(width: 10),
                        const Text(
                          '正在解析播放直链，即将起播...',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildDetailContent(BuildContext context) {
    // 网页型子页面/二级页面对齐：若返回单条 x5_webview_single 或声明 float，直接以沉浸式内嵌容器渲染
    final isSingleWebview = _detailItems.length == 1 &&
        _detailItems.first.colType == ArticleColType.x5WebviewSingle;
    final isFloatWebview = _detailItems.any((it) =>
        it.colType == ArticleColType.x5WebviewSingle &&
        it.desc != null &&
        !it.desc!.contains('list&&') &&
        it.desc!.contains('float'));
    final isItemWebview = widget.item.colType == ArticleColType.x5WebviewSingle;

    if (isSingleWebview || isFloatWebview || isItemWebview) {
      final webItem = isSingleWebview
          ? _detailItems.first
          : (_detailItems.firstWhere(
              (it) => it.colType == ArticleColType.x5WebviewSingle,
              orElse: () => widget.item,
            ));
      final targetWebUrl = (webItem.url ?? _cleanTargetUrl).trim();
      if (targetWebUrl.startsWith('http://') ||
          targetWebUrl.startsWith('https://')) {
        return HikerEmbeddedWebview(
          url: targetWebUrl,
          ruleTitle: _pageTitle ?? widget.item.title,
          extra: webItem.extra,
          onMediaDetected: (streamUrl) => _playDetectedMedia(
            streamUrl,
            _pageTitle ?? widget.item.title,
          ),
        );
      }
    }

    final isExpanded = DeviceProfile.isExpanded(context);
    final isTv = DeviceProfile.isTv(context);

    if (_isSeriesDetailMode) {
      return Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: isTv ? 1400 : (isExpanded ? 1100 : double.infinity),
          ),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              // 1. 顶部剧集 Hero 海报与操作横幅
              _buildHeroHeader(context),
              const SizedBox(height: 20),

              // 2. 选集矩阵 (如果解析出剧集)
              DetailEpisodeGrid(
                episodes: _episodes,
                isEpisodesReversed: _isEpisodesReversed,
                maxLineCount: _maxLineCount,
                isNovel: _isNovel,
                isComic: _isComic,
                isAudio: _isAudio,
                isOpeningMedia: _isOpeningMedia,
                openingEpisodeIndex: _openingEpisodeIndex,
                onToggleReversed: () => setState(
                    () => _isEpisodesReversed = !_isEpisodesReversed),
                onOpenBatchDownload: _openBatchDownloadSheet,
                onSelectEpisode: (ep, realIndex) {
                  final cleanTitle =
                      HikerRichText.getPlainText(ep['title'] ?? '${realIndex + 1}');
                  _navigateToMedia(
                    url: ep['url']!,
                    title:
                        '${HikerRichText.getPlainText(widget.item.title)} - $cleanTitle',
                    index: realIndex,
                  );
                },
              ),

              // 3. 其它相关推荐与动态项 (严格遵循 60 栅格流体排版，杜绝单列粗暴拉伸)
              Builder(
                builder: (ctx) {
                  final remainingItems =
                      EpisodeCluster.filterDetailRemainingItems(
                    _detailItems,
                    _clusteredEpisodes,
                  );
                  if (remainingItems.isEmpty) return const SizedBox.shrink();

                  return LayoutBuilder(
                    builder: (lbCtx, constraints) {
                      return StaggeredGrid.count(
                        crossAxisCount: ColTypeResolver.gridCrossAxisCount,
                        mainAxisSpacing: 8,
                        crossAxisSpacing: 8,
                        children: ColTypeResolver.buildFlowTiles(
                          context: context,
                          items: remainingItems,
                          availableWidth: constraints.maxWidth,
                          onItemTap: (it) {
                            HikerActionDispatcher.dispatchClick(
                              context: context,
                              item: it,
                              rule: widget.rule,
                              onVarChanged: (k, v) =>
                                  AppDatabase.instance.putVar(k, v),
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
                                    _detailItems = HikerUiActions.applyActions(
                                        _detailItems, [action]);
                                  });
                                }
                              },
                              onPlayVideo: (url, title) => _navigateToMedia(
                                  url: url, title: title, resolvedVideo: true),
                              currentUrl: _cleanTargetUrl,
                            );
                          },
                          onPlayMedia: (streamUrl) =>
                              _playDetectedMedia(streamUrl, widget.item.title),
                        ),
                      );
                    },
                  );
                },
              ),
            ],
          ),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _loadDetail,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.symmetric(
            horizontal: isExpanded ? 24 : 14, vertical: 10),
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: isTv ? 1680 : double.infinity,
            ),
            child: LayoutBuilder(
              builder: (lbCtx, constraints) {
                return StaggeredGrid.count(
                  crossAxisCount: ColTypeResolver.gridCrossAxisCount,
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  children: ColTypeResolver.buildFlowTiles(
                    context: context,
                    items: _detailItems,
                    availableWidth: constraints.maxWidth,
                    onItemTap: (it) {
                      HikerActionDispatcher.dispatchClick(
                        context: context,
                        item: it,
                        rule: widget.rule,
                        onVarChanged: (k, v) =>
                            AppDatabase.instance.putVar(k, v),
                        onRefresh: _loadDetail,
                        onUpdateItems: (items) {
                          if (mounted) setState(() => _detailItems = items);
                        },
                        onUiAction: (action) {
                          if (mounted) {
                            setState(() {
                              _detailItems = HikerUiActions.applyActions(
                                  _detailItems, [action]);
                            });
                          }
                        },
                        onPlayVideo: (url, title) => _navigateToMedia(
                            url: url, title: title, resolvedVideo: true),
                        currentUrl: _cleanTargetUrl,
                      );
                    },
                    onPlayMedia: (streamUrl) =>
                        _playDetectedMedia(streamUrl, widget.item.title),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeroHeader(BuildContext context) {
    return DetailHeroHeader(
      item: widget.item,
      rule: widget.rule,
      isFavorite: _isFavorite,
      isNovel: _isNovel,
      isComic: _isComic,
      isAudio: _isAudio,
      isOpeningMedia: _isOpeningMedia,
      openingEpisodeIndex: _openingEpisodeIndex,
      episodes: _episodes,
      onToggleFavorite: _toggleFavorite,
      onPlayFirstEpisode: _playFirstEpisode,
    );
  }
}
