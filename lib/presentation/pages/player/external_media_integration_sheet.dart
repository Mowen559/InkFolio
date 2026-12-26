import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/network/http_client.dart';
import '../../../core/player/external_media_config.dart';
import '../../../core/sync/trakt_auth_service.dart';
import '../../../core/sync/trakt_models.dart';
import '../../../core/sync/trakt_outbox_store.dart';
import '../../../core/sync/trakt_sync_coordinator.dart';
import '../../../core/toolkits/tmdb_toolkit_service.dart';
import 'external_media_advanced_section.dart';

/// Optional settings sheet for user-supplied TMDB skip matching & Trakt outbox sync.
/// Zero built-in tokens/IDs; disabled by default.
class ExternalMediaIntegrationSheet extends StatefulWidget {
  const ExternalMediaIntegrationSheet({super.key});

  static Future<void> show(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => const ExternalMediaIntegrationSheet(),
    );
  }

  @override
  State<ExternalMediaIntegrationSheet> createState() => _ExternalMediaIntegrationSheetState();
}

class _ExternalMediaIntegrationSheetState extends State<ExternalMediaIntegrationSheet> {
  final _tmdbTokenCtrl = TextEditingController();
  final _tmdbUrlCtrl = TextEditingController();
  final _traktClientCtrl = TextEditingController();
  final _traktUrlCtrl = TextEditingController();
  final _theIntroDbUrlCtrl = TextEditingController();
  final _introDbAppUrlCtrl = TextEditingController();
  final _traktTokenCtrl = TextEditingController();
  final _outboxStore = TraktOutboxStore();
  final _authService = TraktAuthService();
  late final TraktSyncCoordinator _coordinator;

  ExternalMediaIntegrationConfig _config = const ExternalMediaIntegrationConfig();
  TraktSession? _session;
  TraktDeviceCode? _deviceCode;
  Timer? _pollTimer;
  int _pendingCount = 0;
  String? _statusMsg;
  bool _loading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _coordinator = TraktSyncCoordinator(store: _outboxStore);
    _load();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _tmdbTokenCtrl.dispose();
    _tmdbUrlCtrl.dispose();
    _traktClientCtrl.dispose();
    _traktUrlCtrl.dispose();
    _theIntroDbUrlCtrl.dispose();
    _introDbAppUrlCtrl.dispose();
    _traktTokenCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final cfg = await ExternalMediaConfigStore.load();
    final tmdbCfg = await TmdbToolkitService.loadConfig();
    final mergedTmdbKey = tmdbCfg.isConfigured ? tmdbCfg.apiKey : cfg.tmdbReadAccessToken;
    final mergedTmdbUrl = tmdbCfg.effectiveApiBase;
    final session = await _outboxStore.loadSession();
    var count = 0;
    String? err;
    try {
      count = (await _outboxStore.readAll()).length;
    } on TraktSyncException catch (e) {
      err = e.message;
    }
    if (!mounted) return;
    setState(() {
      _config = cfg.copyWith(tmdbReadAccessToken: mergedTmdbKey, tmdbApiBaseUrl: mergedTmdbUrl);
      _tmdbTokenCtrl.text = mergedTmdbKey;
      _tmdbUrlCtrl.text = mergedTmdbUrl;
      _traktClientCtrl.text = cfg.traktClientId;
      _traktUrlCtrl.text = cfg.effectiveTraktApiBaseUrl;
      _theIntroDbUrlCtrl.text = cfg.effectiveTheIntroDbBaseUrl;
      _introDbAppUrlCtrl.text = cfg.effectiveIntroDbAppBaseUrl;
      _session = session;
      _pendingCount = count;
      _statusMsg = err;
      _loading = false;
    });
  }

  String? _safeUrl(TextEditingController ctrl, String fallback) =>
      ExternalMediaIntegrationConfig.normalizeEndpointUrl(ctrl.text, fallback: fallback);

  ExternalMediaIntegrationConfig? _buildValidatedConfig() {
    final tmdbUrl = _safeUrl(_tmdbUrlCtrl, ExternalMediaIntegrationConfig.defaultTmdbApiBaseUrl);
    final traktUrl = _safeUrl(_traktUrlCtrl, ExternalMediaIntegrationConfig.defaultTraktApiBaseUrl);
    final intro1 = _safeUrl(_theIntroDbUrlCtrl, ExternalMediaIntegrationConfig.defaultTheIntroDbBaseUrl);
    final intro2 = _safeUrl(_introDbAppUrlCtrl, ExternalMediaIntegrationConfig.defaultIntroDbAppBaseUrl);
    if (tmdbUrl == null || traktUrl == null || intro1 == null || intro2 == null) {
      setState(() => _statusMsg = '保存失败：远程反代地址必须使用 https://（仅本机环回允许 http://）');
      return null;
    }
    return _config.copyWith(
      tmdbReadAccessToken: _tmdbTokenCtrl.text.trim(),
      tmdbApiBaseUrl: tmdbUrl,
      traktClientId: _traktClientCtrl.text.trim(),
      traktApiBaseUrl: traktUrl,
      theIntroDbBaseUrl: intro1,
      introDbAppBaseUrl: intro2,
    );
  }

  Future<void> _saveConfig() async {
    final next = _buildValidatedConfig();
    if (next == null) return;
    await ExternalMediaConfigStore.save(next);
    final oldTmdb = await TmdbToolkitService.loadConfig();
    await TmdbToolkitService.saveConfig(TmdbConfig(
      apiKey: next.tmdbReadAccessToken,
      apiProxy: next.effectiveTmdbApiBaseUrl,
      imageProxy: oldTmdb.imageProxy,
      language: oldTmdb.language,
    ));
    if (!mounted) return;
    setState(() {
      _config = next;
      _statusMsg = '配置已保存（已与「剧集追更服务」及「TMDB 刮削」底座同步）';
    });
  }

  void _resetAdvancedDefaults() {
    setState(() {
      _tmdbUrlCtrl.text = ExternalMediaIntegrationConfig.defaultTmdbApiBaseUrl;
      _traktUrlCtrl.text = ExternalMediaIntegrationConfig.defaultTraktApiBaseUrl;
      _theIntroDbUrlCtrl.text = ExternalMediaIntegrationConfig.defaultTheIntroDbBaseUrl;
      _introDbAppUrlCtrl.text = ExternalMediaIntegrationConfig.defaultIntroDbAppBaseUrl;
      _config = _config.copyWith(
        tmdbApiBaseUrl: ExternalMediaIntegrationConfig.defaultTmdbApiBaseUrl,
        traktApiBaseUrl: ExternalMediaIntegrationConfig.defaultTraktApiBaseUrl,
        theIntroDbBaseUrl: ExternalMediaIntegrationConfig.defaultTheIntroDbBaseUrl,
        introDbAppBaseUrl: ExternalMediaIntegrationConfig.defaultIntroDbAppBaseUrl,
        watchedThresholdPercent: ExternalMediaIntegrationConfig.defaultWatchedThresholdPercent,
        minDurationSeconds: ExternalMediaIntegrationConfig.defaultMinDurationSeconds,
        countdownSeconds: ExternalMediaIntegrationConfig.defaultCountdownSeconds,
      );
      _statusMsg = '已恢复默认端点与规则参数（点击保存生效）';
    });
  }

  Future<void> _testTmdb() async {
    setState(() => _busy = true);
    final url = _safeUrl(_tmdbUrlCtrl, ExternalMediaIntegrationConfig.defaultTmdbApiBaseUrl);
    if (url == null) {
      setState(() { _busy = false; _statusMsg = 'TMDB API 地址不合法：远程反代须使用 https://'; });
      return;
    }
    bool ok = false;
    try {
      await TmdbToolkitService.requestEndpoint(
        AppHttpClient.instance.directDio,
        '/configuration',
        overrideConfig: TmdbConfig(apiKey: _tmdbTokenCtrl.text.trim(), apiProxy: url),
      );
      ok = true;
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _busy = false;
      _statusMsg = ok ? 'TMDB 连接测试成功' : 'TMDB 连接失败，请检查 Read Access Token';
    });
  }

  Future<void> _startDeviceLogin() async {
    final cid = _traktClientCtrl.text.trim();
    if (cid.isEmpty) {
      setState(() => _statusMsg = '请先填写您自己的 Trakt Client ID');
      return;
    }
    setState(() => _busy = true);
    try {
      final code = await _authService.requestDeviceCode(
        clientId: cid,
        apiBaseUrl: _config.traktApiBaseUrl,
      );
      if (!mounted) return;
      setState(() {
        _deviceCode = code;
        _statusMsg = '请访问 ${code.verificationUrl} 输入授权码：${code.userCode}';
        _busy = false;
      });
      _pollTimer?.cancel();
      _pollTimer = Timer.periodic(
        Duration(seconds: code.intervalSeconds.clamp(3, 15)),
        (_) => _pollOnce(cid, code),
      );
    } on TraktSyncException catch (e) {
      if (mounted) setState(() { _busy = false; _statusMsg = e.message; });
    }
  }

  Future<void> _pollOnce(String cid, TraktDeviceCode code) async {
    try {
      final session = await _authService.pollDeviceToken(
        clientId: cid,
        deviceCode: code.deviceCode,
        apiBaseUrl: _config.traktApiBaseUrl,
      );
      if (session == null) return;
      _pollTimer?.cancel();
      await _outboxStore.saveSession(session);
      if (!mounted) return;
      setState(() {
        _session = session;
        _deviceCode = null;
        _statusMsg = 'Trakt 授权成功${session.username.isNotEmpty ? '：${session.username}' : ''}';
      });
    } on TraktSyncException catch (e) {
      _pollTimer?.cancel();
      if (mounted) setState(() { _deviceCode = null; _statusMsg = e.message; });
    }
  }

  Future<void> _importManualToken() async {
    final token = _traktTokenCtrl.text.trim();
    if (token.isEmpty) return;
    final session = TraktSession(accessToken: token);
    await _outboxStore.saveSession(session);
    _traktTokenCtrl.clear();
    if (!mounted) return;
    setState(() {
      _session = session;
      _statusMsg = '已保存手动导入的 Trakt 访问令牌';
    });
  }

  Future<void> _flushOutbox() async {
    setState(() => _busy = true);
    final res = await _coordinator.flushOutbox(_config.copyWith(traktClientId: _traktClientCtrl.text.trim()));
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (res.pendingCount >= 0) _pendingCount = res.pendingCount;
      _statusMsg = res.error ?? '同步完成：已提交 ${res.syncedCount} 条，剩余 $_pendingCount 条';
    });
  }

  Future<void> _disconnectTrakt() async {
    _pollTimer?.cancel();
    await _coordinator.disconnect();
    if (!mounted) return;
    setState(() {
      _session = null;
      _deviceCode = null;
      _pendingCount = 0;
      _statusMsg = '已断开 Trakt 并清理令牌与待同步队列（本机观看历史已保留）';
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const SizedBox(height: 200, child: Center(child: CircularProgressIndicator()));
    }
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('外部元数据与追更同步', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(
              '全部能力默认关闭且零内置凭据。启用在线匹配会将影视编号、季集与时长发送给所选第三方服务。',
              style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor),
            ),
            if (_statusMsg != null) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(_statusMsg!, style: const TextStyle(fontSize: 12)),
              ),
            ],
            const SizedBox(height: 12),
            _buildTmdbSection(),
            const Divider(height: 24),
            _buildTraktSection(),
            const Divider(height: 16),
            ExternalMediaAdvancedSection(
              tmdbUrlCtrl: _tmdbUrlCtrl,
              traktUrlCtrl: _traktUrlCtrl,
              theIntroDbUrlCtrl: _theIntroDbUrlCtrl,
              introDbAppUrlCtrl: _introDbAppUrlCtrl,
              watchedPercent: _config.watchedThresholdPercent,
              minDurationSeconds: _config.minDurationSeconds,
              countdownSeconds: _config.countdownSeconds,
              onWatchedPercentChanged: (v) => setState(() => _config = _config.copyWith(watchedThresholdPercent: v)),
              onMinDurationChanged: (v) => setState(() => _config = _config.copyWith(minDurationSeconds: v)),
              onCountdownChanged: (v) => setState(() => _config = _config.copyWith(countdownSeconds: v)),
              onResetDefaults: _resetAdvancedDefaults,
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _busy ? null : _saveConfig,
                child: const Text('保存配置'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTmdbSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('TMDB 在线片头片尾匹配'),
          subtitle: const Text('本地手动记忆永远优先；在线命中时显示 5 秒可取消倒计时'),
          value: _config.tmdbSkipEnabled,
          onChanged: (v) => setState(() => _config = _config.copyWith(tmdbSkipEnabled: v)),
        ),
        TextField(
          controller: _tmdbTokenCtrl,
          obscureText: true,
          decoration: const InputDecoration(
            labelText: 'TMDB Read Access Token（自填）',
            border: OutlineInputBorder(),
            isDense: true,
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          children: [
            FilterChip(
              label: const Text('TheIntroDB'),
              selected: _config.enableTheIntroDb,
              onSelected: (v) => setState(() => _config = _config.copyWith(enableTheIntroDb: v)),
            ),
            FilterChip(
              label: const Text('IntroDB.app'),
              selected: _config.enableIntroDbApp,
              onSelected: (v) => setState(() => _config = _config.copyWith(enableIntroDbApp: v)),
            ),
            OutlinedButton(
              onPressed: _busy ? null : _testTmdb,
              child: const Text('测试连接'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildTraktSection() {
    final connected = _session?.isValid == true;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Trakt 离线同步队列（85% 自动已看）'),
          subtitle: Text(connected ? '已连接${_session!.username.isNotEmpty ? " · ${_session!.username}" : ""} · 待同步 $_pendingCount 条' : '未连接 · 待同步 $_pendingCount 条'),
          value: _config.traktEnabled,
          onChanged: (v) => setState(() => _config = _config.copyWith(traktEnabled: v)),
        ),
        TextField(
          controller: _traktClientCtrl,
          decoration: const InputDecoration(
            labelText: 'Trakt Client ID（自填，无需 Secret）',
            border: OutlineInputBorder(),
            isDense: true,
          ),
        ),
        const SizedBox(height: 8),
        if (_deviceCode != null)
          TextButton.icon(
            onPressed: () => Clipboard.setData(ClipboardData(text: _deviceCode!.userCode)),
            icon: const Icon(Icons.copy, size: 16),
            label: Text('复制授权码 ${_deviceCode!.userCode}（${_deviceCode!.verificationUrl}）'),
          ),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            if (!connected)
              FilledButton.tonal(
                onPressed: _busy ? null : _startDeviceLogin,
                child: const Text('设备码授权'),
              ),
            OutlinedButton(
              onPressed: _busy ? null : _flushOutbox,
              child: Text('立即同步 ($_pendingCount)'),
            ),
            if (connected)
              TextButton(
                onPressed: _busy ? null : _disconnectTrakt,
                child: const Text('断开连接'),
              ),
          ],
        ),
        if (!connected) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _traktTokenCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: '或手动导入 Access Token',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(onPressed: _importManualToken, child: const Text('导入')),
            ],
          ),
        ],
      ],
    );
  }
}
