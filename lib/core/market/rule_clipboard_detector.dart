import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../presentation/kit/workspace_kit_preview_sheet.dart';
import '../../presentation/pages/market_page.dart';
import '../kit/workspace_kit_models.dart';
import '../../presentation/pages/rules/clipboard_media_action_dialog.dart';
import '../../presentation/pages/rules/rule_import_conflict_dialog.dart';
import '../../presentation/pages/rules/rule_import_group_selector.dart';
import '../../presentation/pages/rules/rule_import_post_prompt.dart';
import '../config/app_settings.dart';
import '../device/device_profile.dart';
import '../device/tv_edition_profile.dart';
import '../database/app_database.dart';
import '../together/together_invite_clipboard_parser.dart';
import '../together/together_party_codec.dart';
import '../together/together_room_service.dart';
import 'clipboard_media_link_detector.dart';
import 'import/rule_command_classifier.dart';
import 'clipboard_import_cooldown.dart';
import 'cloud_share_drive_service.dart';
import 'cloud_share_import_coordinator.dart';
import 'rule_import_service.dart';
import 'rule_repo_auto_registrar.dart';

part 'clipboard_rule_import_dialog.dart';

/// 剪贴板规则口令嗅探结果
class ClipboardRuleDetection {
  final String rawText;
  final String title;
  final String kindBadge;
  final ClipboardMediaLinkMatch? mediaLink;
  final TogetherInviteClipboardMatch? togetherInvite;

  const ClipboardRuleDetection({
    required this.rawText,
    required this.title,
    required this.kindBadge,
    this.mediaLink,
    this.togetherInvite,
  });
}

/// 全局海阔规则云剪切板检测器 (RuleClipboardDetector)
class RuleClipboardDetector {
  static final RuleClipboardDetector instance =
      RuleClipboardDetector._internal();
  factory RuleClipboardDetector() => instance;
  RuleClipboardDetector._internal();

  String? _lastHandledText;
  String? _lastExportedText;
  String? _lastObservedClipboardText;
  bool _isDialogShowing = false;
  bool _isChecking = false;
  int _suppressDepth = 0;
  Timer? _foregroundTimer;
  Timer? _delayedRetryTimer;
  BuildContext Function()? _foregroundContextProvider;
  bool Function()? _canPromptProvider;

  static const List<Duration> defaultFocusRetryDelays = [
    Duration(milliseconds: 120),
    Duration(milliseconds: 350),
    Duration(milliseconds: 800),
    Duration(milliseconds: 1500),
  ];

  @visibleForTesting
  Future<bool> Function(String inviteCode)? debugJoinTogetherInviteOverride;
  @visibleForTesting
  List<Duration>? debugFocusRetryDelaysOverride;
  @visibleForTesting
  Future<String?> Function()? debugReadClipboardOverride;
  @visibleForTesting
  bool? debugIsDesktopOverride;
  @visibleForTesting
  bool? debugIsAndroidOverride;

  Future<String> _readClipboardText() async {
    if (debugReadClipboardOverride != null) {
      return (await debugReadClipboardOverride!())?.trim() ?? '';
    }
    final clip = await Clipboard.getData(Clipboard.kTextPlain);
    return clip?.text?.trim() ?? '';
  }

  void beginSuppress() => _suppressDepth++;
  void endSuppress() {
    if (_suppressDepth > 0) _suppressDepth--;
  }

  void markAsExported(String text) {
    final clean = text.trim();
    _lastExportedText = clean;
    _lastHandledText = clean;
    _lastObservedClipboardText = clean;
  }

  void resetHistory() {
    _lastHandledText = null;
    _lastExportedText = null;
    _lastObservedClipboardText = null;
  }

  void startForegroundWatch(BuildContext Function() contextProvider, {bool Function()? canPrompt}) {
    if (!TvEditionProfile.enableClipboardWatch) { stopForegroundWatch(); return; }
    _foregroundContextProvider = contextProvider; _canPromptProvider = canPrompt; _restartForegroundTimer();
    final ctx = contextProvider();
    if (ctx.mounted && (_canPromptProvider?.call() ?? true)) unawaited(checkAndPrompt(ctx, retryAfterFocusDelay: true));
  }

  void pauseForegroundWatch() {
    _foregroundTimer?.cancel();
    _foregroundTimer = null;
    _delayedRetryTimer?.cancel();
    _delayedRetryTimer = null;
  }

  void resumeForegroundWatch(BuildContext context) {
    if (!TvEditionProfile.enableClipboardWatch) { stopForegroundWatch(); return; }
    _restartForegroundTimer();
    if (_canPromptProvider?.call() ?? true) unawaited(checkAndPrompt(context, retryAfterFocusDelay: true));
  }

  void stopForegroundWatch() {
    pauseForegroundWatch();
    _foregroundContextProvider = null;
    _canPromptProvider = null;
  }

  static const Duration desktopForegroundPollInterval = Duration(milliseconds: 450);
  static const Duration androidForegroundPollInterval = Duration(milliseconds: 2500);

  void _restartForegroundTimer() {
    _foregroundTimer?.cancel();
    if (!TvEditionProfile.enableClipboardWatch) return;
    final isDesktop = debugIsDesktopOverride ??
        (!kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux));
    final isAndroid =
        debugIsAndroidOverride ?? (!kIsWeb && Platform.isAndroid);
    // iOS 周期读取会频繁触发系统粘贴横幅，保留前台多阶退避补检即可
    if ((!isDesktop && !isAndroid) || _foregroundContextProvider == null) {
      return;
    }
    final interval = isDesktop
        ? desktopForegroundPollInterval
        : androidForegroundPollInterval;
    _foregroundTimer = Timer.periodic(interval, (_) {
      if (DeviceProfile.playerFullscreenNotifier.value) return;
      final ctx = _foregroundContextProvider?.call();
      if (ctx == null || !ctx.mounted) return;
      if (_canPromptProvider != null && !_canPromptProvider!()) return;
      unawaited(_pollForegroundClipboard(ctx));
    });
  }

  Future<void> _pollForegroundClipboard(BuildContext context) async {
    if (_suppressDepth > 0 ||
        _isDialogShowing ||
        _isChecking ||
        !AppSettings.instance.autoDetectClipboard) {
      return;
    }
    try {
      final text = await _readClipboardText();
      if (text.isEmpty) {
        _lastObservedClipboardText = '';
        return;
      }
      if (text == _lastHandledText || text == _lastExportedText) return;
      if (!context.mounted) return;
      await checkAndPrompt(context);
    } catch (_) {}
  }

  Future<ClipboardRuleDetection?> detect() async {
    if (!AppSettings.instance.autoDetectClipboard) return null;

    try {
      final text = await _readClipboardText();
      return await detectText(text);
    } catch (e) {
      debugPrint('[RuleClipboardDetector] 剪贴板读取异常: $e');
      return null;
    }
  }

  /// 对给定剪贴板文本执行识别判定（媒体分享直链不参与 30 分钟跨重启规则冷却）
  Future<ClipboardRuleDetection?> detectText(String rawInput) async {
    final text = rawInput.trim();
    if (text.isEmpty || text.length < 5) {
      _lastObservedClipboardText = text;
      _lastHandledText = null;
      return null;
    }

    if (text != _lastObservedClipboardText) {
      _lastObservedClipboardText = text;
      if (text != _lastHandledText) {
        _lastHandledText = null;
      }
    }

    if (text == _lastHandledText || text == _lastExportedText) {
      return null;
    }

    final togetherInvite = TogetherInviteClipboardParser.extract(text);
    if (togetherInvite != null) {
      if (_isCurrentTogetherInvite(togetherInvite)) {
        return null;
      }
      return ClipboardRuleDetection(
        rawText: text,
        title: togetherInvite.isPersistent ? '永久一起听看房间' : '一起听看房间',
        kindBadge: '一起听看口令',
        togetherInvite: togetherInvite,
      );
    }

    final mediaMatch = ClipboardMediaLinkDetector.detect(text);
    if (mediaMatch != null) {
      return ClipboardRuleDetection(
        rawText: text,
        title: mediaMatch.providerTitle,
        kindBadge:
            mediaMatch.kind == ClipboardMediaLinkKind.magnet ? '磁力链接' : '网盘分享',
        mediaLink: mediaMatch,
      );
    }

    if (await ClipboardImportCooldown.isInCooldown(text)) {
      return null;
    }

    final kit = WorkspaceKitCodec.tryDecode(text);
    if (kit != null) {
      return ClipboardRuleDetection(
        rawText: text,
        title: kit.name,
        kindBadge: '开箱方案',
      );
    }

    final importService = RuleImportService.instance;
    if (importService.isRuleCommand(text) &&
        RuleCommandClassifier.canLocallyResolveClipboardCommand(text)) {
      return ClipboardRuleDetection(
        rawText: text,
        title: importService.extractRuleTitlePreview(text),
        kindBadge: importService.getRuleKindBadge(text),
      );
    }
    return null;
  }

  /// 触发剪贴板扫描并弹出确认导入对话框（导入后询问打开/不打开，不默认跳转）
  Future<void> checkAndPrompt(
    BuildContext context, {
    bool retryAfterFocusDelay = false,
    int focusRetryStep = 0,
  }) async {
    if (_suppressDepth > 0 ||
        _isDialogShowing ||
        _isChecking ||
        !context.mounted) return;
    _isChecking = true;
    ClipboardRuleDetection? detection;
    try {
      detection = await detect();
    } finally {
      _isChecking = false;
    }
    if (detection == null) {
      final delays = debugFocusRetryDelaysOverride ?? defaultFocusRetryDelays;
      // 若读到已处理/已导出的非空文本则停止退避；若因焦点未就绪读到空串或瞬时异常则按阶梯补检
      final lastObs = _lastObservedClipboardText ?? '';
      final settledHandled = lastObs.isNotEmpty &&
          (lastObs == _lastHandledText || lastObs == _lastExportedText);
      if (retryAfterFocusDelay &&
          !settledHandled &&
          focusRetryStep < delays.length &&
          context.mounted) {
        _delayedRetryTimer?.cancel();
        _delayedRetryTimer = Timer(delays[focusRetryStep], () {
          if (!context.mounted) return;
          if (_canPromptProvider != null && !_canPromptProvider!()) return;
          unawaited(checkAndPrompt(
            context,
            retryAfterFocusDelay: true,
            focusRetryStep: focusRetryStep + 1,
          ));
        });
      }
      return;
    }
    _delayedRetryTimer?.cancel();
    _delayedRetryTimer = null;
    if (!context.mounted) return;

    _lastHandledText = detection.rawText;

    if (detection.togetherInvite != null) {
      await _confirmAndJoinTogetherRoom(context, detection.togetherInvite!);
      return;
    }

    // 识别到裸磁力链或网盘分享链接时：弹出直链解析 / 磁力云播快捷确认框（不记入 30 分钟规则冷却，允许反复播放）
    if (detection.mediaLink != null) {
      _isDialogShowing = true;
      try {
        await ClipboardMediaActionDialog.promptAndHandle(
            context, detection.mediaLink!);
      } finally {
        _isDialogShowing = false;
      }
      return;
    }

    final decodedKit = WorkspaceKitCodec.tryDecode(detection.rawText);
    if (decodedKit != null) {
      _isDialogShowing = true;
      try {
        final res = await showWorkspaceKitPreviewDialog(context, decodedKit);
        if (res != null && res.ok) {
          await ClipboardImportCooldown.recordImported(detection.rawText);
        }
      } finally {
        _isDialogShowing = false;
      }
      return;
    }

    // 识别到规则仓库直链时：直接自动登记到规则仓库源并提示，不再弹出普通小程序分组导入框
    if (RuleRepoAutoRegistrar.looksLikeRepoIndexUrl(detection.rawText)) {
      await _autoRegisterClipboardRepo(context, detection.rawText);
      return;
    }

    // 识别到墨海云空间原生分享口令 (dccloud://) 时，优先拉取元数据并支持密码验证或全量备份还原
    if (CloudShareDriveService.parseShareUri(detection.rawText) != null) {
      _isDialogShowing = true;
      try {
        await CloudShareImportCoordinator.tryHandleCloudShareUri(
          context,
          detection.rawText,
          onReloadRules: () async =>
              RuleImportService.changeNotifier.notifyRuleChanged(),
        );
      } finally {
        _isDialogShowing = false;
      }
      return;
    }

    _isDialogShowing = true;

    RuleImportResult? importRes;
    try {
      importRes = await showDialog<RuleImportResult>(
        context: context,
        barrierDismissible: true,
        builder: (_) => _ClipboardImportDialog(detection: detection!),
      );
    } finally {
      _isDialogShowing = false;
    }

    if (importRes != null && importRes.success && context.mounted) {
      await ClipboardImportCooldown.recordImported(detection.rawText);
      if (!context.mounted) return;
      await RuleImportPostPrompt.showAndMaybeOpen(
        context: context,
        importedRules: importRes.rules,
        message: importRes.message,
        warnings: importRes.warnings,
        targetPageUrl: importRes.targetPageUrl,
      );
    }
  }

  bool _isCurrentTogetherInvite(TogetherInviteClipboardMatch invite) {
    final service = TogetherRoomService.instance;
    if (!service.isInRoom) return false;
    final room = service.currentRoom;
    if (room == null) return false;
    if ((room.inviteCode ?? '').isNotEmpty &&
        room.inviteCode!.toUpperCase() == invite.inviteCode.toUpperCase()) {
      return true;
    }
    if (invite.isPersistent) {
      final parsed = parseDcPartyInvite(invite.inviteCode);
      if (parsed != null && parsed.roomKey == room.roomId) {
        return true;
      }
    }
    return false;
  }

  Future<void> _confirmAndJoinTogetherRoom(
    BuildContext context,
    TogetherInviteClipboardMatch invite,
  ) async {
    if (_isCurrentTogetherInvite(invite)) return;
    _isDialogShowing = true;
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('加入一起听看房间'),
          content: Text(
            invite.isPersistent
                ? '检测到永久房间口令。确认后将保存房间书签并进入房间。'
                : '检测到云端房间口令。确认后将连接并加入该房间。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('加入房间'),
            ),
          ],
        ),
      );
      if (confirmed != true || !context.mounted) return;

      final service = TogetherRoomService.instance;
      final joinOverride = debugJoinTogetherInviteOverride;
      final joined = joinOverride != null
          ? await joinOverride(invite.inviteCode)
          : await service.joinByInvite(invite.inviteCode) != null;
      if (!context.mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            !joined
                ? (service.lastError?.trim().isNotEmpty == true
                    ? service.lastError!
                    : '加入房间失败')
                : '已加入一起听看房间',
          ),
        ),
      );
    } finally {
      _isDialogShowing = false;
    }
  }

  Future<void> _autoRegisterClipboardRepo(
      BuildContext context, String rawUrl) async {
    try {
      final inspected =
          await RuleRepoAutoRegistrar.inspectUrlAsRepoIndex(rawUrl);
      final repo = inspected.repo;
      if (repo == null) return;
      final reg = await RuleRepoAutoRegistrar.registerOrActivate(
        url: repo.url,
        name: repo.name,
        description: repo.description,
      );
      RuleImportService.changeNotifier.notifyRuleChanged();
      if (!context.mounted) return;
      final countHint = repo.ruleCount > 0 ? '（含 ${repo.ruleCount} 条规则）' : '';
      final verb = reg.created ? '并自动添加到规则仓库源' : '，已在规则仓库源中置为当前源';
      final messenger = ScaffoldMessenger.of(context);
      messenger.removeCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(
          backgroundColor: Colors.teal.shade700,
          behavior: SnackBarBehavior.floating,
          content: Text('已识别规则仓库「${reg.source.name}」$countHint$verb'),
          action: SnackBarAction(
            label: '规则市场',
            textColor: Colors.white,
            onPressed: () {
              if (!context.mounted) return;
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const MarketPage()),
              );
            },
          ),
        ),
      );
    } catch (e) {
      debugPrint('[RuleClipboardDetector] 自动添加规则仓库失败: $e');
    }
  }
}
