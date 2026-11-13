import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../domain/models/col_type.dart';
import '../../domain/models/rule_item.dart';
import '../../domain/models/rule.dart';
import '../browser/hiker_browser_service.dart';
import '../player/audio_service.dart';
import '../engine/js_engine.dart';
import '../engine/hiker_ui_actions.dart';
import 'hiker_action_parser.dart';
import '../../presentation/pages/subpage_page.dart';
import '../../presentation/pages/novel_reader_page.dart';
import '../../presentation/pages/txt_reader_page.dart';
import '../../presentation/pages/comic_reader_page.dart';
import '../../presentation/pages/audio_stage_page.dart';
import '../../presentation/pages/search_page.dart';
import '../database/app_database.dart';
import '../../presentation/components/hiker_rich_text.dart';

/// 海阔选择弹窗结果模型
class HikerSelectResult {
  final String value;
  final int index;
  const HikerSelectResult({required this.value, required this.index});
}

/// 海阔视界自定义协议与用户交互分发总枢 (HikerActionDispatcher)
/// 完整复刻 PC 端同构路由协议：
/// 1. 多动作流水线 (Action Pipeline: toast://xxx;@lazyRule=...) 管道拆分与连续执行
/// 2. 脚本协议 (@lazyRule, @rule, lazyRule=.js:) 安全沙箱求值、UI Actions 动态派发与递归分流
/// 3. 交互式原生协议 (input://, select://, confirm://) 弹窗与回调闭环
/// 4. 二级子页面协议 (hiker://page/{path}) 独立路由与参数继承
/// 5. 影视流媒体、有声听书、漫画图集、小说阅读与 Txt 大文本容器智能分发
class HikerActionDispatcher {
  /// 条目点击总入口
  static Future<void> dispatchClick({
    required BuildContext context,
    required RuleItem item,
    required HikerRule rule,
    required Function(String key, String value) onVarChanged,
    required VoidCallback onRefresh,
    required Function(String videoUrl, String title) onPlayVideo,
    Function(List<RuleItem> items)? onUpdateItems,
    Function(HikerUiAction action)? onUiAction,
    void Function(RuleItem item, String path, String targetUrl)? onForwardSubpage,
    void Function(RuleItem item, String targetUrl)? onForwardDetail,
    void Function(String ruleTitle, String? category)? onSwitchRule,
    String? currentUrl,
    String? currentHtml,
  }) async {
    final rawUrl = (item.url ?? '').trim();
    if (rawUrl.isEmpty || rawUrl == 'hiker://empty') return;

    // 0. 多动作流水线管道切分 (如 "toast://解析中...;@lazyRule=.js:code" 或 "copy://xxx;toast://成功")
    final pipeline = HikerActionParser.splitActionPipeline(rawUrl);
    if (pipeline.length > 1) {
      for (final singleAction in pipeline) {
        if (!context.mounted) break;
        final subItem = item.copyWith(url: singleAction);
        await _dispatchSingleAction(
          context: context,
          item: subItem,
          rule: rule,
          onVarChanged: onVarChanged,
          onRefresh: onRefresh,
          onPlayVideo: onPlayVideo,
          onUpdateItems: onUpdateItems,
          onUiAction: onUiAction,
          onForwardSubpage: onForwardSubpage,
          onForwardDetail: onForwardDetail,
          onSwitchRule: onSwitchRule,
          currentUrl: currentUrl,
          currentHtml: currentHtml,
        );
      }
      return;
    }

    // 单动作调度
    await _dispatchSingleAction(
      context: context,
      item: item,
      rule: rule,
      onVarChanged: onVarChanged,
      onRefresh: onRefresh,
      onPlayVideo: onPlayVideo,
      onUpdateItems: onUpdateItems,
      onUiAction: onUiAction,
      onForwardSubpage: onForwardSubpage,
      onForwardDetail: onForwardDetail,
      onSwitchRule: onSwitchRule,
      currentUrl: currentUrl,
      currentHtml: currentHtml,
    );
  }

  /// 处理单一动作
  static Future<void> _dispatchSingleAction({
    required BuildContext context,
    required RuleItem item,
    required HikerRule rule,
    required Function(String key, String value) onVarChanged,
    required VoidCallback onRefresh,
    required Function(String videoUrl, String title) onPlayVideo,
    Function(List<RuleItem> items)? onUpdateItems,
    Function(HikerUiAction action)? onUiAction,
    void Function(RuleItem item, String path, String targetUrl)? onForwardSubpage,
    void Function(RuleItem item, String targetUrl)? onForwardDetail,
    void Function(String ruleTitle, String? category)? onSwitchRule,
    String? currentUrl,
    String? currentHtml,
  }) async {
    final rawUrl = (item.url ?? '').trim();
    if (rawUrl.isEmpty || rawUrl == 'hiker://empty') return;

    // A. 优先尝试解析为脚本动作 (例如 @lazyRule, @lazy, @rule, input://, select://, confirm://)
    final scriptAction = HikerActionParser.parseScriptAction(rawUrl);
    if (scriptAction != null) {
      await _handleScriptAction(
        context: context,
        action: scriptAction,
        item: item,
        rule: rule,
        onVarChanged: onVarChanged,
        onRefresh: onRefresh,
        onPlayVideo: onPlayVideo,
        onUpdateItems: onUpdateItems,
        onUiAction: onUiAction,
        onForwardSubpage: onForwardSubpage,
        onForwardDetail: onForwardDetail,
        currentUrl: currentUrl ?? rule.url,
        currentHtml: currentHtml,
      );
      return;
    }

    // B. 解析为标准导航动作 (如 toast://, copy://, share://, pics://, hiker://page, video:// 等)
    final nav = HikerActionParser.parseNavigation(rawUrl);
    await _handleNavigationAction(
      context: context,
      nav: nav,
      item: item,
      rule: rule,
      onVarChanged: onVarChanged,
      onRefresh: onRefresh,
      onPlayVideo: onPlayVideo,
      onUpdateItems: onUpdateItems,
      onUiAction: onUiAction,
      onForwardSubpage: onForwardSubpage,
      onForwardDetail: onForwardDetail,
      onSwitchRule: onSwitchRule,
      currentHtml: currentHtml,
    );
  }

  /// 判断链接是否属于多媒体/音视频直链
  static bool isMediaUrl(String rawUrl) {
    final url = rawUrl.trim();
    if (url.isEmpty ||
        url.startsWith('javascript:') ||
        url.startsWith('js:') ||
        url.startsWith('.js:') ||
        url.startsWith('hiker://page') ||
        url.startsWith('web://') ||
        url.startsWith('input://') ||
        url.startsWith('select://') ||
        url.startsWith('confirm://') ||
        url.startsWith('toast://') ||
        url.startsWith('copy://')) {
      return false;
    }
    if (url.contains('#isVideo=true#') ||
        url.startsWith('video://') ||
        url.startsWith('hiker://video')) {
      return true;
    }
    // 剥离可能附加的海阔 Header (如 ;{User-Agent@...} 或 query)
    final pureUrl = url.split(';')[0].split('?')[0].toLowerCase();
    return pureUrl.endsWith('.m3u8') ||
        pureUrl.endsWith('.mp4') ||
        pureUrl.endsWith('.flv') ||
        pureUrl.endsWith('.mkv') ||
        pureUrl.endsWith('.ts') ||
        pureUrl.endsWith('.mp3') ||
        pureUrl.endsWith('.m4a') ||
        pureUrl.endsWith('.aac') ||
        pureUrl.endsWith('.wav');
  }

  /// 处理脚本求值与交互协议
  static Future<void> _handleScriptAction({
    required BuildContext context,
    required HikerScriptAction action,
    required RuleItem item,
    required HikerRule rule,
    required Function(String key, String value) onVarChanged,
    required VoidCallback onRefresh,
    required Function(String videoUrl, String title) onPlayVideo,
    Function(List<RuleItem> items)? onUpdateItems,
    Function(HikerUiAction action)? onUiAction,
    void Function(RuleItem item, String path, String targetUrl)? onForwardSubpage,
    void Function(RuleItem item, String targetUrl)? onForwardDetail,
    required String currentUrl,
    String? currentHtml,
  }) async {
    // 0. @rule= 动态二级子页面协议 (海阔规范核心：创建并导航进入独立二级子页面)
    if (action.marker == 'rule') {
      final targetTitle = item.title.isNotEmpty ? item.title : '动态页面';
      final dynamicUrl = item.url ?? action.baseUrl;
      if (onForwardSubpage != null) {
        onForwardSubpage(item, targetTitle, dynamicUrl);
        return;
      }
      final navFuture = Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => SubpagePage(
            rule: rule,
            subpagePath: targetTitle,
            initialTitle: targetTitle,
            targetUrl: dynamicUrl,
            inlineRule: action.code,
            parentItem: item,
            parentHtml: currentHtml,
          ),
        ),
      );
      navFuture.then((didRefresh) {
        if (didRefresh == true) {
          onRefresh();
        }
      });
      return;
    }

    // 1. input:// 交互协议
    if (action.marker == 'input') {
      final prompt = _extractInteractionPrompt(action.baseUrl, defaultPrompt: '请输入内容');
      final defVal = _extractInteractionDefaultValue(action.baseUrl);
      final userInput = await _showInputDialog(context, title: prompt, initialValue: defVal);
      if (userInput != null) {
        if (!context.mounted) return;
        await _executeScriptAndDispatch(
          context: context,
          code: action.code,
          inputVal: userInput,
          rule: rule,
          item: item,
          currentUrl: currentUrl,
          currentHtml: currentHtml,
          onVarChanged: onVarChanged,
          onRefresh: onRefresh,
          onPlayVideo: onPlayVideo,
          onUpdateItems: onUpdateItems,
          onUiAction: onUiAction,
          onForwardSubpage: onForwardSubpage,
          onForwardDetail: onForwardDetail,
        );
      }
      return;
    }

    // 2. select:// 交互协议
    if (action.marker == 'select') {
      final prompt = _extractInteractionPrompt(action.baseUrl, defaultPrompt: '请选择');
      final options = _extractSelectOptions(action.baseUrl);
      if (options.isNotEmpty) {
        final result = await _showSelectBottomSheet(context, title: prompt, options: options);
        if (result != null) {
          if (!context.mounted) return;
          await _executeScriptAndDispatch(
            context: context,
            code: action.code,
            inputVal: result.value,
            myIndex: result.index,
            rule: rule,
            item: item,
            currentUrl: currentUrl,
            currentHtml: currentHtml,
            onVarChanged: onVarChanged,
            onRefresh: onRefresh,
            onPlayVideo: onPlayVideo,
            onUpdateItems: onUpdateItems,
            onUiAction: onUiAction,
            onForwardSubpage: onForwardSubpage,
            onForwardDetail: onForwardDetail,
          );
        }
      }
      return;
    }

    // 3. confirm:// 交互协议
    if (action.marker == 'confirm') {
      final prompt = _extractInteractionPrompt(action.baseUrl, defaultPrompt: '是否确认执行该操作？');
      final confirmed = await _showConfirmDialog(context, message: prompt);
      if (confirmed == true) {
        if (!context.mounted) return;
        await _executeScriptAndDispatch(
          context: context,
          code: action.code,
          inputVal: 'ok',
          rule: rule,
          item: item,
          currentUrl: currentUrl,
          currentHtml: currentHtml,
          onVarChanged: onVarChanged,
          onRefresh: onRefresh,
          onPlayVideo: onPlayVideo,
          onUpdateItems: onUpdateItems,
          onUiAction: onUiAction,
          onForwardSubpage: onForwardSubpage,
          onForwardDetail: onForwardDetail,
        );
      }
      return;
    }

    // 4. 标准 @lazyRule= / @lazy= / @rule= 纯脚本异步求值 (严格对齐 Android 原生 clearLazyTag 规范)
    String effectiveInput = (item.input != null && item.input!.trim().isNotEmpty)
        ? item.input!.trim()
        : action.baseUrl;
    effectiveInput = effectiveInput.replaceAll('#noLoading#', '').trim();
    if (effectiveInput == 'hiker://empty') {
      effectiveInput = '';
    }

    await _executeScriptAndDispatch(
      context: context,
      code: action.code,
      inputVal: effectiveInput,
      rule: rule,
      item: item,
      currentUrl: currentUrl,
      currentHtml: currentHtml,
      onVarChanged: onVarChanged,
      onRefresh: onRefresh,
      onPlayVideo: onPlayVideo,
      onUpdateItems: onUpdateItems,
      onUiAction: onUiAction,
      onForwardSubpage: onForwardSubpage,
      onForwardDetail: onForwardDetail,
    );
  }

  /// 在 HikerJsEngine 隔离沙箱中执行 JS 代码段，并根据产出结果递归路由
  static Future<void> _executeScriptAndDispatch({
    required BuildContext context,
    required String code,
    required String inputVal,
    int? myIndex,
    required HikerRule rule,
    required RuleItem item,
    required String currentUrl,
    String? currentHtml,
    required Function(String key, String value) onVarChanged,
    required VoidCallback onRefresh,
    required Function(String videoUrl, String title) onPlayVideo,
    Function(List<RuleItem> items)? onUpdateItems,
    Function(HikerUiAction action)? onUiAction,
    void Function(RuleItem item, String path, String targetUrl)? onForwardSubpage,
    void Function(RuleItem item, String targetUrl)? onForwardDetail,
  }) async {
    // 弹出轻量 Loading 状态指示 (如果带有 #noLoading# 则静默执行)
    final showLoading = !item.url.toString().contains('#noLoading#');
    BuildContext? dialogCtx;

    if (showLoading && context.mounted) {
      showDialog(
        context: context,
        barrierDismissible: false,
        barrierColor: Colors.black26,
        builder: (ctx) {
          dialogCtx = ctx;
          return const Center(
            child: SizedBox(
              width: 48,
              height: 48,
              child: CircularProgressIndicator(strokeWidth: 3),
            ),
          );
        },
      );
    }

    final engine = HikerJsEngine(rule: rule);
    engine.onRefresh = onRefresh;
    engine.onVarChanged = onVarChanged;
    engine.onUiAction = onUiAction; // 核心对齐：挂载 UI Action 回调！

    try {
      await engine.initSandbox(
        currentUrl: currentUrl,
        page: 1,
        input: inputVal,
        myIndex: myIndex,
        initialHtml: currentHtml,
      );

      final jsResult = await engine.executeCode('js:$code');

      // 关闭 Loading 浮层
      if (dialogCtx != null && dialogCtx!.mounted) {
        Navigator.of(dialogCtx!).pop();
      }

      // 如果返回了结果条目列表
      if (jsResult.isNotEmpty) {
        // 场景 1：如果返回单项且为指示性或动作 URL
        if (jsResult.length == 1) {
          final firstItem = jsResult.first;
          final targetUrl = (firstItem.url ?? '').trim();
          final targetTitle = firstItem.title.trim();

          // 1.1 Toast 提示
          if (targetTitle.startsWith('toast://') || targetUrl.startsWith('toast://') || targetTitle.startsWith('⚠️')) {
            final toastMsg = targetTitle.startsWith('toast://')
                ? targetTitle.replaceFirst('toast://', '')
                : (targetUrl.startsWith('toast://') ? targetUrl.replaceFirst('toast://', '') : targetTitle);
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(toastMsg)),
              );
            }
            if (targetUrl.isNotEmpty && targetUrl != 'hiker://empty' && !targetUrl.startsWith('toast://')) {
              if (!context.mounted) return;
              await dispatchClick(
                context: context,
                item: firstItem,
                rule: rule,
                onVarChanged: onVarChanged,
                onRefresh: onRefresh,
                onPlayVideo: onPlayVideo,
                onUpdateItems: onUpdateItems,
                onUiAction: onUiAction,
                onForwardSubpage: onForwardSubpage,
                onForwardDetail: onForwardDetail,
                currentUrl: currentUrl,
                currentHtml: currentHtml,
              );
            }
            return;
          }

          // 1.2 复制指令 copy://
          if (targetUrl.startsWith('copy://')) {
            final textToCopy = targetUrl.replaceFirst(RegExp(r'^copy:\/\/'), '');
            await Clipboard.setData(ClipboardData(text: textToCopy));
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('已复制到剪贴板'), duration: Duration(seconds: 2)),
              );
            }
            return;
          }

          // 1.3 视频/多媒体播放直链 (全格式与带 Header 兼容)
          if (isMediaUrl(targetUrl)) {
            String play = targetUrl.replaceFirst('video://', '').replaceAll('#isVideo=true#', '').trim();
            if (play.startsWith('hiker://video')) {
              final u = Uri.tryParse(play.startsWith('http') ? play : 'http://mock$play');
              play = u?.queryParameters['url'] ?? play.replaceFirst('hiker://video', '');
            }
            final rawFirstTitle = firstItem.title.trim();
            final looksLikeRawUrl = rawFirstTitle.isEmpty ||
                rawFirstTitle == targetUrl ||
                rawFirstTitle.startsWith('http://') ||
                rawFirstTitle.startsWith('https://') ||
                rawFirstTitle.startsWith('file://') ||
                rawFirstTitle.startsWith('video://') ||
                rawFirstTitle.startsWith('hiker://');
            final displayTitle = looksLikeRawUrl ? item.title : rawFirstTitle;
            onPlayVideo(play, displayTitle);
            return;
          }

          // 1.4 常规有效 URL 指令 (完整递归向下派发并保持视口流转)
          if (targetUrl.isNotEmpty && targetUrl != 'hiker://empty') {
            if (context.mounted) {
              await dispatchClick(
                context: context,
                item: firstItem,
                rule: rule,
                onVarChanged: onVarChanged,
                onRefresh: onRefresh,
                onPlayVideo: onPlayVideo,
                onUpdateItems: onUpdateItems,
                onUiAction: onUiAction,
                onForwardSubpage: onForwardSubpage,
                onForwardDetail: onForwardDetail,
                currentUrl: currentUrl,
                currentHtml: currentHtml,
              );
            }
            return;
          }
        }

        // 场景 2：返回了多项数据或普通条目列表 (如分类筛选计算结果 setResult(items))
        if (onUpdateItems != null) {
          onUpdateItems(jsResult);
          return;
        }
      }

      // 若脚本产生并派发了 UI Action (如通过 addItemBefore/updateItem 增量修改)，且无全量替换要求，则不触发破坏性的 onRefresh
      if (engine.collectedUiActions.isNotEmpty) {
        return;
      }

      await Future.delayed(const Duration(milliseconds: 80));
      // 兜底刷新当前页面视图
      onRefresh();
    } catch (e) {
      if (dialogCtx != null && dialogCtx!.mounted) {
        Navigator.of(dialogCtx!).pop();
      }
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('脚本执行异常: $e')),
        );
      }
    } finally {
      engine.dispose();
    }
  }

  /// 处理非脚本的标准导航动作
  static Future<void> _handleNavigationAction({
    required BuildContext context,
    required HikerNavigation nav,
    required RuleItem item,
    required HikerRule rule,
    required Function(String key, String value) onVarChanged,
    required VoidCallback onRefresh,
    required Function(String videoUrl, String title) onPlayVideo,
    Function(List<RuleItem> items)? onUpdateItems,
    Function(HikerUiAction action)? onUiAction,
    void Function(RuleItem item, String path, String targetUrl)? onForwardSubpage,
    void Function(RuleItem item, String targetUrl)? onForwardDetail,
    void Function(String ruleTitle, String? category)? onSwitchRule,
    String? currentHtml,
  }) async {
    switch (nav.kind) {
      case HikerNavKind.toast:
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(nav.url), duration: const Duration(seconds: 2)),
        );
        break;

      case HikerNavKind.copy:
        final textToCopy = nav.url.replaceFirst(RegExp(r'^copy:\/\/'), '');
        await Clipboard.setData(ClipboardData(text: textToCopy));
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('已复制到剪贴板'), duration: Duration(seconds: 2)),
          );
        }
        break;

      case HikerNavKind.share:
        final textToShare = nav.url.replaceFirst(RegExp(r'^share:\/\/'), '');
        await Clipboard.setData(ClipboardData(text: textToShare));
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('已复制分享内容: $textToShare'), duration: const Duration(seconds: 2)),
          );
        }
        break;

      case HikerNavKind.pics:
        final picList = nav.picUrls ??
            nav.url
                .replaceFirst(RegExp(r'^pics:\/\/'), '')
                .split('&&')
                .where((s) => s.trim().isNotEmpty)
                .toList();
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => ComicReaderPage(
              comicTitle: item.title.isNotEmpty ? item.title : '图集阅览',
              episodeTitle: '多图浏览',
              images: picList,
              rule: rule,
              detailUrl: nav.url,
            ),
          ),
        );
        break;

      case HikerNavKind.video:
        onPlayVideo(nav.url, item.title);
        break;

      case HikerNavKind.audio:
        AudioService.instance.playTrack(
          AudioTrack(
            id: nav.url,
            title: item.title,
            artist: rule.title,
            url: nav.url,
            coverUrl: item.img,
            ruleTitle: rule.title,
          ),
        );
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => const AudioStagePage(),
            fullscreenDialog: true,
          ),
        );
        break;

      case HikerNavKind.novel:
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => NovelReaderPage(
              bookTitle: item.title,
              chapterTitle: '正文阅读',
              initialContent: item.desc ?? '正在载入内容...',
              rule: rule,
              detailUrl: nav.url,
            ),
          ),
        );
        break;

      case HikerNavKind.txt:
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => TxtReaderPage(
              title: item.title,
              url: nav.url.startsWith('http') ? nav.url : null,
              filePath: !nav.url.startsWith('http') ? nav.url : null,
              initialText: item.desc,
            ),
          ),
        );
        break;

      case HikerNavKind.comic:
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => ComicReaderPage(
              comicTitle: item.title,
              episodeTitle: '图集阅览',
              images: item.img != null ? [item.img!] : [],
              rule: rule,
              detailUrl: nav.url,
            ),
          ),
        );
        break;

      case HikerNavKind.webview:
      case HikerNavKind.browser:
        HikerBrowserService.instance.openInAppBrowser(
          context,
          url: nav.url,
          title: item.title.isNotEmpty ? item.title : '网页浏览',
          onMediaDetected: (stream) => onPlayVideo(stream, item.title),
        );
        break;

      case HikerNavKind.page:
        // 1. 核心支持：hiker://page/fypage 当前主页就地状态更新与分类切换
        if (nav.url.startsWith('hiker://page/fypage')) {
          try {
            final uri = Uri.parse(nav.url.replaceFirst('hiker://page/fypage', 'http://dummy'));
            if (uri.queryParameters.containsKey('tab')) {
              onVarChanged('navtitle', uri.queryParameters['tab']!);
            }
            if (uri.queryParameters.containsKey('c')) {
              onVarChanged('homeCat', uri.queryParameters['c']!);
            }
          } catch (_) {}
          onRefresh();
          return;
        }

        // 2. 原生子页面体系：hiker://page/{path} 提取对应子页面
        final path = nav.url
            .replaceFirst('hiker://page/', '')
            .split('?')[0]
            .split('##')[0]
            .trim();

        // 优先在当前主视口转发 (In-Viewport Forwarding)
        if (onForwardSubpage != null) {
          onForwardSubpage(item, path, nav.url);
          return;
        }

        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => SubpagePage(
              rule: rule,
              subpagePath: path,
              initialTitle: item.title.isNotEmpty ? item.title : null,
              targetUrl: nav.url,
              parentItem: item,
              parentHtml: currentHtml,
            ),
          ),
        );
        break;

      case HikerNavKind.back:
        Navigator.maybePop(context);
        break;

      case HikerNavKind.search:
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => SearchPage(
              initialKeyword: nav.keyword,
            ),
          ),
        );
        break;

      case HikerNavKind.rule:
      case HikerNavKind.rulePayload:
      case HikerNavKind.ruleToken:
        final targetRuleTitle = nav.ruleTitle ?? '';
        if (targetRuleTitle.isNotEmpty) {
          if (onSwitchRule != null) {
            onSwitchRule(targetRuleTitle, nav.filterValue);
          } else {
            AppDatabase.instance.getRuleByTitle(targetRuleTitle).then((target) {
              if (target != null && context.mounted) {
                AppDatabase.instance.setActiveRuleId(target.id);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('已切换至规则: ${target.title}')),
                );
                onRefresh();
              }
            });
          }
        }
        break;

      case HikerNavKind.unknown:
      default:
        // 核心防御 1：输入框组件与纯非影视占位条目决不可进入详情页
        if (item.colType == ArticleColType.input ||
            item.colType == ArticleColType.blankBlock ||
            item.colType == ArticleColType.line ||
            item.colType == ArticleColType.lineBlank) {
          debugPrint('[HikerAction] 忽略组件型条目的未知导航跳转: ${item.colType} -> ${nav.url}');
          return;
        }

        // 核心防御 2：若 URL 本身为纯 JS 脚本片段或空值，坚决阻断进入详情页
        final cleanNavUrl = nav.url.trim();
        final looksLikeJs = cleanNavUrl.startsWith('(') ||
            cleanNavUrl.startsWith('js:') ||
            cleanNavUrl.startsWith('.js:') ||
            cleanNavUrl.contains('\n') ||
            RegExp(r'^(?:function|async\s+function|var|let|const|return|putMyVar|clearMyVar|refreshPage)\b')
                .hasMatch(cleanNavUrl);
        if (cleanNavUrl.isEmpty || cleanNavUrl == 'hiker://empty' || looksLikeJs) {
          debugPrint('[HikerAction] 拦截纯 JS 或非法 URL 进入详情页: $cleanNavUrl');
          return;
        }

        final isWebpageCol = item.colType == ArticleColType.x5WebviewSingle;
        final isHttpUrl = nav.url.startsWith('http://') || nav.url.startsWith('https://');
        final hasDetailRule = rule.hasDetailRule || (item.url?.contains('##') ?? false);

        // A. 明确属于网页型小程序或非影视纯网页：启动内置多功能浏览器容器，杜绝生硬套用影视详情壳
        if (isWebpageCol || (isHttpUrl && !hasDetailRule)) {
          HikerBrowserService.instance.openInAppBrowser(
            context,
            url: nav.url,
            title: item.title.isNotEmpty ? item.title : '网页应用',
            onMediaDetected: (stream) => onPlayVideo(stream, item.title),
          );
          return;
        }

        // B. 真正的影视二级详情页：优先主视口转发 (In-Viewport Forwarding)
        if (onForwardDetail != null) {
          onForwardDetail(item, nav.url);
          return;
        }

        Navigator.of(context).pushNamed(
          '/detail',
          arguments: {
            'rule': rule,
            'item': item,
            'targetUrl': nav.url,
          },
        );
        break;
    }
  }

  // =========================================================================
  // --- 交互式弹窗辅助实现 (Dialogs & BottomSheets) ---
  // =========================================================================

  static String _extractInteractionPrompt(String baseUrl, {required String defaultPrompt}) {
    try {
      final clean = baseUrl.replaceFirst(RegExp(r'^(?:input|select|confirm):\/\/'), '');
      final queryIdx = clean.indexOf('?');
      final promptPart = queryIdx != -1 ? clean.substring(0, queryIdx) : clean;
      final dec = Uri.decodeComponent(promptPart).trim();
      return dec.isNotEmpty ? dec : defaultPrompt;
    } catch (_) {
      return defaultPrompt;
    }
  }

  static String _extractInteractionDefaultValue(String baseUrl) {
    try {
      final queryIdx = baseUrl.indexOf('?');
      if (queryIdx == -1) return '';
      final valPart = baseUrl.substring(queryIdx + 1);
      return Uri.decodeComponent(valPart).trim();
    } catch (_) {
      return '';
    }
  }

  static List<String> _extractSelectOptions(String baseUrl) {
    try {
      final queryIdx = baseUrl.indexOf('?');
      if (queryIdx == -1) return [];
      final optsPart = baseUrl.substring(queryIdx + 1);
      final decodedOpts = Uri.decodeComponent(optsPart);
      return decodedOpts.split(',').where((s) => s.trim().isNotEmpty).toList();
    } catch (_) {
      return [];
    }
  }

  static Future<String?> _showInputDialog(
    BuildContext context, {
    required String title,
    String initialValue = '',
  }) async {
    final textController = TextEditingController(text: initialValue);
    return await showDialog<String>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          content: TextField(
            controller: textController,
            autofocus: true,
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              hintText: '请输入...',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(null),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(textController.text.trim()),
              child: const Text('确定'),
            ),
          ],
        );
      },
    );
  }

  static Future<HikerSelectResult?> _showSelectBottomSheet(
    BuildContext context, {
    required String title,
    required List<String> options,
  }) async {
    return await showModalBottomSheet<HikerSelectResult>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        final theme = Theme.of(ctx);
        return SafeArea(
          child: Container(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(ctx).size.height * 0.65,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.of(ctx).pop(null),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: ListView.separated(
                    itemCount: options.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (_, index) {
                      final opt = options[index];
                      final isSelected = HikerRichText.isHighlighted(opt);
                      return ListTile(
                        title: HikerRichText(
                          text: opt,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                            color: isSelected ? theme.colorScheme.primary : null,
                          ),
                        ),
                        trailing: isSelected ? Icon(Icons.check_circle_rounded, color: theme.colorScheme.primary, size: 20) : null,
                        onTap: () => Navigator.of(ctx).pop(HikerSelectResult(value: opt, index: index)),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  static Future<bool?> _showConfirmDialog(
    BuildContext context, {
    required String message,
  }) async {
    return await showDialog<bool>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: const Text('提示', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('确认'),
            ),
          ],
        );
      },
    );
  }
}
