import 'dart:convert';
import 'package:flutter/material.dart';
import '../../core/navigation/safe_navigator.dart';
import 'package:flutter/services.dart';
import 'package:flutter_spinkit/flutter_spinkit.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../../domain/models/rule_item_filter.dart';
import '../../domain/models/col_type.dart';
import '../../core/config/app_settings.dart';
import '../../core/dsl/dsl_hiker_interop_helper.dart';
import '../../core/router/subpage_rule_resolver.dart';
import '../../core/engine/js_engine.dart';
import '../../core/engine/hiker_isolate_runner.dart';
import '../../core/engine/hiker_ui_actions.dart';
import '../../core/engine/hiker_ui_action_batcher.dart';
import '../../core/engine/episode_cluster.dart';
import '../../core/player/player_launch_guard.dart';
import '../../core/router/action/page_title_resolver.dart';
import '../../core/router/hiker_action.dart';
import '../../core/router/hiker_media_router.dart';
import '../../core/router/hiker_page_flags.dart';
import '../../core/device/device_profile.dart';
import '../components/desktop_window_controls.dart';
import '../components/col_type_sliver_builder.dart';
import '../components/col_types/interactive_input_tile.dart';
import '../components/hiker_embedded_webview.dart';
import '../components/hiker_rich_text.dart';
import '../components/player/immersive_back_button.dart';
import 'player_page.dart';

/// 海阔视界原生多端自适应子页面容器 (SubpagePage)
///
/// 针对海阔视界规则的 `pages` 数组生态（如动态分类 dtfl、书架 bookshelf、人机验证等）：
/// 1. 脱离生硬的影视详情页套用，原生执行子页面独立 rule 脚本；
/// 2. 自动提取子页面声明的 col_type，采用 60 栅格排版体系与现代流式网格原生渲染；
/// 3. 支持就地分类切换、变量存储、动态 UI 更新 (setResult / updateItem / toast)；
/// 4. 全端自适应适配 PC 宽屏流式排版、平板双栏与 TV 遥控器空间寻焦。
class SubpagePage extends StatefulWidget {
  final HikerRule rule;
  final String subpagePath;
  final String? initialTitle;
  final String? targetUrl;
  final String? inlineRule;
  final RuleItem? parentItem;
  final String? parentHtml;

  const SubpagePage({
    super.key,
    required this.rule,
    required this.subpagePath,
    this.initialTitle,
    this.targetUrl,
    this.inlineRule,
    this.parentItem,
    this.parentHtml,
  });

  @override
  State<SubpagePage> createState() => _SubpagePageState();
}

class _SubpagePageState extends State<SubpagePage> {
  HikerIsolateRunner? _jsEngine;
  HikerRule? _effectiveRule;
  List<RuleItem> _items = [];
  bool _isLoading = true;
  String? _errorMessage;
  String _pageTitle = '';
  String? _subpageColType;
  late String _activeUrl;

  @override
  void initState() {
    super.initState();
    _activeUrl = widget.targetUrl ?? 'hiker://page/${widget.subpagePath}';
    _pageTitle = PageTitleResolver.resolve(
      item: widget.parentItem,
      targetUrl: _activeUrl,
      rule: widget.rule,
      subpagePath: widget.subpagePath,
      fallback: widget.initialTitle ?? widget.subpagePath,
      defaultLabel: '子页面',
    );
    _initSubpage();
  }

  @override
  void dispose() {
    final flags = HikerPageFlags.parse(_activeUrl);
    if (flags.preferLandscape) {
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    }
    HikerUiActionBatcher.disposeFor(this);
    _jsEngine?.dispose();
    super.dispose();
  }

  Future<(HikerRule, String?)> _resolveEffectiveRule() {
    final cleanPath = _activeUrl
        .replaceFirst(RegExp(r'^hiker:\/\/page\/'), '')
        .split('?')[0]
        .split('#')[0]
        .trim();
    return SubpageRuleResolver.resolve(
      activeUrl: _activeUrl,
      cleanPath: cleanPath.isNotEmpty ? cleanPath : widget.subpagePath,
      fallbackRule: _effectiveRule ?? widget.rule,
    );
  }

  /// 提取并执行子页面脚本
  Future<void> _initSubpage() async {
    final flags = HikerPageFlags.parse(_activeUrl);
    if (flags.preferLandscape) {
      SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
    }
    setState(() { _isLoading = true; _errorMessage = null; });

    final (effectiveRule, missingTargetRule) = await _resolveEffectiveRule();
    if (!mounted) return;
    final cleanPath = _activeUrl.replaceFirst(RegExp(r'^hiker:\/\/page\/'), '').split('?')[0].split('#')[0].trim();
    if (effectiveRule.isDeepApp &&
        await DslHikerInteropHelper.tryForwardHikerPageToDeepApp(
          context, targetRule: effectiveRule, subpageUrl: _activeUrl, cleanPath: cleanPath, fallbackTitle: _pageTitle, replaceCurrent: true,
        )) {
      return;
    }
    effectiveRule.nativeJavaCompatibility ??= widget.rule.nativeJavaCompatibility; _effectiveRule = effectiveRule;
    final savedParams = _jsEngine?.pageParams;
    HikerUiActionBatcher.disposeFor(this);
    _jsEngine?.dispose();
    final engine = HikerIsolateRunner.acquire(rule: effectiveRule);
    _jsEngine = engine;

    // 挂载动态 UI 动作与页面刷新回调
    bool hasReceivedUiAction = false;
    engine.onInitialResult = (initialItems) {
      if (mounted) setState(() { _items = initialItems; _isLoading = false; });
    };
    engine.onPageTitleChanged = (title) {
      final clean = PageTitleResolver.sanitize(title);
      if (mounted && clean != null) setState(() => _pageTitle = clean);
    };
    engine.onUiAction = (action) {
      hasReceivedUiAction = true;
      HikerUiActionBatcher.enqueueFor(this, action, (batch) {
        if (mounted) setState(() { _items = HikerUiActions.applyActions(_items, batch); _isLoading = false; });
      });
    };
    engine.onRefresh = () { if (mounted) _initSubpage(); };
    engine.onBack = (bool refresh) { if (mounted) SafeNavigator.safePop(context, refresh); };

    await _executeSubpageRule(engine, effectiveRule, savedParams, missingTargetRule: missingTargetRule, hasReceivedUiActionChecker: () => hasReceivedUiAction);
  }

  Future<void> _executeSubpageRule(HikerIsolateRunner engine, HikerRule effectiveRule, Map<String, dynamic>? savedParams, {String? missingTargetRule, bool Function()? hasReceivedUiActionChecker}) async {
    try {
      final currentUrl = _activeUrl;
      final pageParams = HikerActionDispatcher.extractPageParams(
        widget.parentItem,
        currentUrl,
        savedParams,
      );
      final sandboxUrl = HikerActionDispatcher.resolveSubpageExecutionUrl(
        currentUrl,
        widget.parentItem,
      );

      await engine.initSandbox(
        currentUrl: sandboxUrl,
        page: 1,
        input: sandboxUrl,
        initialHtml: widget.parentHtml,
        initialPageParams: pageParams,
      );

      // 1. 查找子页面配置（优先支持动态内联代码 inlineRule，次之支持纯净化路径与原路径双轨匹配）
      String code = '';
      if (widget.inlineRule != null && widget.inlineRule!.trim().isNotEmpty) {
        code = widget.inlineRule!.trim();
      }

      final cleanPath = widget.subpagePath
          .replaceFirst(RegExp(r'^hiker:\/\/page\/'), '')
          .split('?')[0]
          .split('#')[0]
          .trim();
      final subPageInfo = code.isEmpty
          ? ((await engine.getSubPage(cleanPath)) ?? (await engine.getSubPage(widget.subpagePath)))
          : null;

      if (subPageInfo != null) {
        if (subPageInfo['name'] != null && subPageInfo['name'].toString().isNotEmpty) {
          _pageTitle = subPageInfo['name'].toString();
        }
        _subpageColType = subPageInfo['col_type']?.toString();
        code = subPageInfo['rule']?.toString() ?? '';
      }

      if (code.isEmpty) {
        code = (await engine.getSubPageRule(cleanPath)) ?? (await engine.getSubPageRule(widget.subpagePath)) ?? '';
      }

      // 如果依然为空，尝试匹配模糊路径
      if (code.isEmpty && effectiveRule.pages != null) {
        try {
          final pagesList = jsonDecode(effectiveRule.pages!);
          if (pagesList is List) {
            for (final p in pagesList) {
              if (p is Map &&
                  (p['path'] == cleanPath ||
                      p['name'] == cleanPath ||
                      p['path'] == widget.subpagePath ||
                      p['name'] == widget.subpagePath)) {
                code = p['rule']?.toString() ?? '';
                _pageTitle = p['name']?.toString() ?? _pageTitle;
                _subpageColType = p['col_type']?.toString() ?? _subpageColType;
                break;
              }
            }
          }
        } catch (_) {}
      }

      if (code.isEmpty) {
        if (missingTargetRule != null && missingTargetRule.isNotEmpty) {
          throw Exception('未安装跨规则目标小程序「$missingTargetRule」，无法打开子页面 [$cleanPath]，请先在规则管理或市场中导入该小程序');
        }
        throw Exception('未找到子页面 [$cleanPath] 的执行规则 (rule 为空)');
      }

      // 2. 在沙箱中执行该子页面专属代码 (统一剥离 .js:、js:、*js: 等前缀)
      final cleanCode = HikerJsEngine.cleanJsCodePrefix(code);
      debugPrint('[SubpagePage] 执行子页面规则, code 长度: ${cleanCode.length}, 预览: ${cleanCode.length > 80 ? cleanCode.substring(0, 80) : cleanCode}');
      final resultItems = await engine.executeCode(cleanCode);
      if (!mounted || _jsEngine != engine) return;
      debugPrint('[SubpagePage] 子页面规则执行完成, 产出条目数: ${resultItems.length}');

      if (mounted) {
        setState(() {
          final hasAct = hasReceivedUiActionChecker?.call() ?? false;
          if (!hasAct || _items.isEmpty) _items = resultItems;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted && _jsEngine == engine) setState(() { _errorMessage = e.toString(); _isLoading = false; });
    } finally {
      engine.recycleOrDispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final flags = HikerPageFlags.parse(_activeUrl);
    final isStandaloneWebview = !_isLoading &&
        _errorMessage == null &&
        _items.length == 1 &&
        _items.first.colType == ArticleColType.x5WebviewSingle;
    final body = _buildBody(context);
    return Scaffold(
      appBar: flags.hideAppBar
          ? null
          : AppBar(
              leading: ImmersiveBackButton(onTap: () => Navigator.of(context).maybePop()),
              title: Text(HikerRichText.getPlainText(_pageTitle), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
              actions: [
                if (!flags.noRefresh)
                  IconButton(icon: const Icon(Icons.refresh_rounded), tooltip: '刷新子页面', onPressed: _initSubpage),
                const DesktopWindowControls(),
                const SizedBox(width: 6),
              ],
            ),
      body: ImmersiveBackButton.wrapWithFloatingBack(
        enabled: flags.hideAppBar && !isStandaloneWebview,
        protectBodySafeArea: true,
        onTap: () => Navigator.of(context).maybePop(),
        child: body,
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_isLoading) {
      final theme = Theme.of(context);
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SpinKitFadingCircle(
              color: theme.colorScheme.primary,
              size: 44,
            ),
            const SizedBox(height: 16),
            Text('正在载入子页面...', style: TextStyle(fontSize: 13, color: theme.hintColor)),
          ],
        ),
      );
    }

    if (_errorMessage != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.warning_amber_rounded, color: Colors.amber, size: 48),
              const SizedBox(height: 12),
              Text(
                '子页面执行异常: $_errorMessage',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.amber, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 20),
              FilledButton.tonal(
                onPressed: _initSubpage,
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }

    if (_items.isEmpty) {
      return const Center(
        child: Text('暂无数据', style: TextStyle(color: Colors.grey)),
      );
    }

    // 网页型子页面/小程序对齐：若返回单条 x5_webview_single 或未声明 list 列表排版的 float/100%/full，以沉浸式独立容器渲染
    final isSingleWebview = _items.length == 1 && _items.first.colType == ArticleColType.x5WebviewSingle;
    final isFloatWebview = _items.any((it) =>
        it.colType == ArticleColType.x5WebviewSingle &&
        it.desc != null &&
        !it.desc!.contains('list&&') &&
        (it.desc!.contains('float') ||
            it.desc!.contains('100%') ||
            it.desc!.contains('full')));
    final webItem = isSingleWebview
        ? _items.first
        : _items.cast<RuleItem?>().firstWhere((it) => it?.colType == ArticleColType.x5WebviewSingle, orElse: () => null);
    final webUrl = (webItem?.url ?? '').trim();
    final hasWebSource = webUrl.isNotEmpty ||
        (webItem?.extra['html'] != null && webItem!.extra['html'].toString().trim().isNotEmpty) ||
        (webItem?.extra['js'] != null && webItem!.extra['js'].toString().trim().isNotEmpty);
    if ((isSingleWebview || isFloatWebview) && webItem != null && hasWebSource) {
      return HikerEmbeddedWebview(
        url: webUrl,
        ruleTitle: _pageTitle,
        extra: webItem.extra,
        onMediaDetected: _playDetectedMedia,
        onBackWithRefresh: (refresh) => Navigator.of(context).maybePop(refresh),
      );
    }

    final isExpanded = DeviceProfile.isExpanded(context);
    final isTv = DeviceProfile.isTv(context);
    final hideRuleSearch = AppSettings.instance.isHideRuleSearchInputForRule(_effectiveRule?.title ?? widget.rule.title);
    final displayItems = RuleItemFilter.filterDisplayItems(
      items: _items,
      isRootHome: false,
      hideRuleSearch: hideRuleSearch,
      entry: 'subpage',
      path: widget.subpagePath,
    );

    // 采用与主页同构的 60 栅格虚拟化排版体系，大列表自动走 Sliver 懒加载
    return RefreshIndicator(
      onRefresh: _initSubpage,
      child: ColTypeSliverBuilder.buildPortalScrollView(
        horizontalPadding: isTv ? 24.0 : (isExpanded ? 24.0 : 12.0),
        verticalPadding: 8,
        maxWidth: isTv ? 1680.0 : double.infinity,
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
        items: displayItems,
        onItemTap: _handleSubpageItemTap,
        onPlayMedia: _playDetectedMedia,
      ),
    );
  }

  void _playDetectedMedia(String url) {
    HikerMediaRouter.openDetected(
      context,
      url,
      title: _pageTitle,
      rule: _effectiveRule ?? widget.rule,
      detailUrl: _activeUrl,
    );
  }

  void _handleSubpageItemTap(RuleItem item) {
    final activeRule = _effectiveRule ?? widget.rule;
    final targetUrl = (item.url ?? '').trim();

    // 智能提交联动：在动态子页面 (如验证码输入页) 中，当用户按回车或点输入框右侧确认按钮时，
    // 若输入框自身 URL 为空，先同步 onChange 变量并自动寻找页面中下一个具备有效操作的条目
    if (item.colType == ArticleColType.input && (targetUrl == 'hiker://empty' || targetUrl.isEmpty)) {
      InteractiveInputTile.syncOnChange(
        item.extra['onChange']?.toString(),
        item.input ?? '',
        ruleTitle: activeRule.title,
      );
      final nextActionItem = _items.cast<RuleItem?>().firstWhere(
        (it) {
          if (it == null || it == item) return false;
          final u = (it.url ?? '').trim();
          if (u.isEmpty || u == 'hiker://empty') return false;
          // 排除纯图片刷新
          if (it.colType == ArticleColType.pic1Full || it.colType == ArticleColType.pic1Center) return false;
          return u.contains('@lazyRule=') || u.contains('@rule=') || u.contains('toast://') || u.startsWith('http');
        },
        orElse: () => null,
      );
      if (nextActionItem != null) {
        _handleSubpageItemTap(nextActionItem);
        return;
      }
    }

    HikerActionDispatcher.dispatchClick(
      context: context,
      item: item.copyWith(extra: {...?_jsEngine?.pageParams, ...item.extra}),
      rule: activeRule,
      onVarChanged: (k, v) => HikerIsolateRunner.enqueueVarWrite(k, v, activeRule.title),
      onRefresh: _initSubpage,
      onBack: (refresh) {
        if (mounted) {
          SafeNavigator.safePop(context, refresh);
        }
      },
      onUpdateItems: (items) {
        if (mounted) {
          setState(() {
            _items = items;
          });
        }
      },
      onUiAction: (action) {
        HikerUiActionBatcher.enqueueFor(this, action, (batch) {
          if (mounted) {
            setState(() {
              _items = HikerUiActions.applyActions(_items, batch);
            });
          }
        });
      },
      onPlayVideo: (videoUrl, title) {
        final safeVideoUrl = videoUrl.trim();
        final safeTitle = title.trim().isNotEmpty ? title.trim() : item.title;
        if (HikerMediaRouter.tryDispatchAudio(context, url: safeVideoUrl, title: safeTitle, rule: activeRule, detailUrl: _activeUrl, items: _items, anchorItem: item)) return;
        final fusedUrl = EpisodeCluster.resolveFusedVideoUrl(
          _items,
          item,
          resolvedUrl: safeVideoUrl,
        );
        final playlist = EpisodeCluster.buildPlayerPlaylist(_items, item);
        final pageSeries = PageTitleResolver.sanitize(_pageTitle) ?? '';
        final safeSeriesTitle = (pageSeries.isNotEmpty && pageSeries != '子页面')
            ? pageSeries
            : null;
        final rawItemUrl = (item.url ?? '').trim();
        final pageParamsSnapshot = _jsEngine?.pageParams;
        final effectiveDetailExtra = (pageParamsSnapshot != null && pageParamsSnapshot.isNotEmpty)
            ? Map<String, dynamic>.from(pageParamsSnapshot)
            : null;
        PlayerLaunchGuard.pushVideoPlayerRoute(
          context,
          MaterialPageRoute(
            builder: (_) => PlayerPage(
              videoUrl: fusedUrl.isNotEmpty ? fusedUrl : safeVideoUrl,
              sourceUrl: rawItemUrl.isNotEmpty ? rawItemUrl : null,
              title: safeTitle.isNotEmpty ? safeTitle : '播放',
              seriesTitle: safeSeriesTitle,
              ruleTitle: activeRule.title,
              detailUrl: _activeUrl,
              detailExtra: effectiveDetailExtra,
              episodes: playlist.episodes.isNotEmpty ? playlist.episodes : null,
              initialEpisodeIndex: playlist.initialIndex,
            ),
          ),
        );
      },
      currentUrl: _activeUrl,
      currentHtml: _jsEngine?.preloadedHtml ?? widget.parentHtml,
      currentItems: _items,
    );
  }
}
