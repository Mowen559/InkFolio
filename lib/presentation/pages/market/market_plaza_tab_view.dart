import 'package:flutter/material.dart';
import '../../../core/auth/cloud_auth_service.dart';
import '../../../core/market/community_plaza_service.dart';
import '../../../core/market/ink_wallet_service.dart';
import '../../../domain/models/rule.dart';
import '../../components/compact_filter_dropdown.dart';
import '../sync/cloud_auth_subpage.dart';
import 'market_plaza_card.dart';
import 'plaza_publish_dialog.dart';
import 'plaza_rule_detail_sheet.dart';

/// 规则分享主视图：支持「全部公开 / 我的分享 / 别人的分享」切换、墨水签到、短口令上传与直接导入
class MarketPlazaTabView extends StatefulWidget {
  final bool embedded;
  final ValueChanged<HikerRule>? onOpenRule;

  const MarketPlazaTabView({super.key, this.embedded = false, this.onOpenRule});

  @override
  State<MarketPlazaTabView> createState() => _MarketPlazaTabViewState();
}

class _MarketPlazaTabViewState extends State<MarketPlazaTabView> {
  final _searchCtrl = TextEditingController();
  String _scope = 'all'; // all | mine | others
  String _category = '全部';
  String _sort = 'latest';
  bool _onlyFollowing = false;
  bool _loading = true;
  int? _importingId;
  List<PlazaRuleCard> _cards = [];
  InkSummary? _inkSummary;

  static const Map<String, String> _catToApi = {
    '全部': 'all',
    '影视': 'video',
    '音频': 'audio',
    '漫画': 'comic',
    '工具': 'tool',
    '采集': 'crawler',
  };

  @override
  void initState() {
    super.initState();
    CloudAuthService.instance.addListener(_onAuthChanged);
    InkWalletService.instance.addListener(_onInkChanged);
    _loadAll();
  }

  @override
  void dispose() {
    CloudAuthService.instance.removeListener(_onAuthChanged);
    InkWalletService.instance.removeListener(_onInkChanged);
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onAuthChanged() {
    if (!mounted) return;
    if (CloudAuthService.instance.isOfflineOnlyMode) {
      if (_scope == 'mine') _scope = 'all';
      _onlyFollowing = false;
    }
    _loadAll();
  }

  void _onInkChanged() {
    if (mounted) setState(() => _inkSummary = InkWalletService.instance.cachedSummary);
  }

  bool _isMineCard(PlazaRuleCard c) {
    if (c.ownedByMe) return true;
    final uid = CloudAuthService.instance.userId;
    final uname = CloudAuthService.instance.username;
    return (uid != null && uid == '${c.ownerUserId}') || (uname != null && uname == c.ownerUsername);
  }

  Future<void> _loadAll() async {
    setState(() => _loading = true);
    try {
      final ink = await InkWalletService.instance.fetchMySummary();
      final kw = _searchCtrl.text.trim();
      List<PlazaRuleCard> nextCards = [];
      if (_scope == 'mine' && !CloudAuthService.instance.isLoggedIn) {
        nextCards = const [];
      } else {
        final res = await CommunityPlazaService.instance.fetchPlaza(
          scope: _scope,
          category: _catToApi[_category],
          keyword: kw,
          sort: _sort,
          onlyFollowing: _onlyFollowing && _scope != 'mine',
        );
        nextCards = res.records;
      }
      if (mounted) {
        setState(() {
          _inkSummary = ink;
          _cards = nextCards;
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openPublish() async {
    if (!CloudAuthService.instance.isLoggedIn) {
      Navigator.push(context, MaterialPageRoute(builder: (_) => const CloudAuthSubpage()));
      return;
    }
    final outcome = await PlazaPublishDialog.show(context);
    if (outcome == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(outcome.rewardNotice)));
    await _loadAll();
  }

  Future<void> _quickCheckIn() async {
    if (!CloudAuthService.instance.isLoggedIn) {
      Navigator.push(context, MaterialPageRoute(builder: (_) => const CloudAuthSubpage()));
      return;
    }
    try {
      final res = await InkWalletService.instance.dailyCheckIn();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(res.justCheckedIn ? '签到成功 +${res.rewardAmount} 墨水' : '今日已签到（余额 ${res.balance}）')),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
      }
    }
  }

  Future<void> _handleQuickImport(PlazaRuleCard card) async {
    setState(() => _importingId = card.id);
    try {
      final ok = await quickImportPlazaCard(
        context,
        card,
        isMine: _isMineCard(card),
        onOpenRule: widget.onOpenRule,
      );
      if (ok && mounted) await _loadAll();
    } finally {
      if (mounted) setState(() => _importingId = null);
    }
  }

  Widget _buildInkActionChip(ColorScheme cs, bool isDark, bool loggedIn) {
    final text = loggedIn
        ? (_inkSummary?.checkedInToday == true ? '${_inkSummary?.balance ?? 0}墨水·已签' : '${_inkSummary?.balance ?? 0}墨水·签到')
        : '登录领墨水';
    return InkWell(
      onTap: _quickCheckIn,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 9),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest.withOpacity(isDark ? 0.45 : 0.65),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: cs.outlineVariant.withOpacity(0.55)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.water_drop_rounded, size: 13.5, color: cs.primary),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildScopeSegmentedBar(ColorScheme cs, bool isDark, {required bool offlineOnly}) {
    final segments = [
      (id: 'all', label: '全部公开'),
      if (!offlineOnly) (id: 'mine', label: '我的分享'),
      (id: 'others', label: '别人的分享'),
    ];
    return Container(
      height: 30,
      padding: const EdgeInsets.all(2.5),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withOpacity(isDark ? 0.35 : 0.6),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          for (final seg in segments)
            Expanded(
              child: InkWell(
                onTap: () {
                  if (_scope == seg.id) return;
                  setState(() => _scope = seg.id);
                  _loadAll();
                },
                borderRadius: BorderRadius.circular(8),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  alignment: Alignment.center,
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  decoration: BoxDecoration(
                    color: _scope == seg.id ? cs.primaryContainer : Colors.transparent,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    seg.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: _scope == seg.id ? FontWeight.w700 : FontWeight.w500,
                      color: _scope == seg.id ? cs.onPrimaryContainer : cs.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildFollowingToggle(ColorScheme cs, bool isDark) {
    return Tooltip(
      message: '仅看关注作者',
      child: InkWell(
        onTap: () {
          setState(() => _onlyFollowing = !_onlyFollowing);
          _loadAll();
        },
        borderRadius: BorderRadius.circular(8),
        child: Container(
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 7),
          decoration: BoxDecoration(
            color: _onlyFollowing ? cs.primaryContainer : cs.surfaceContainerHighest.withOpacity(isDark ? 0.36 : 0.56),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: _onlyFollowing
                  ? cs.primary.withOpacity(0.5)
                  : (isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06)),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                _onlyFollowing ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                size: 13,
                color: _onlyFollowing ? cs.primary : cs.onSurfaceVariant,
              ),
              const SizedBox(width: 3),
              Flexible(
                child: Text(
                  '仅看关注',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: _onlyFollowing ? FontWeight.w700 : FontWeight.w500,
                    color: _onlyFollowing ? cs.onPrimaryContainer : cs.onSurface,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final auth = CloudAuthService.instance;
    final loggedIn = auth.isLoggedIn;
    final offlineOnly = auth.isOfflineOnlyMode;
    final effectiveScope = (offlineOnly && _scope == 'mine') ? 'all' : _scope;

    return Column(
      children: [
        if (widget.embedded)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 4, 2),
            child: Row(
              children: [
                Icon(Icons.share_outlined, size: 16, color: cs.primary),
                const SizedBox(width: 5),
                const Expanded(
                  child: Text('规则分享', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
                ),
                IconButton(
                  icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
                  tooltip: '口令导入',
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                  padding: EdgeInsets.zero,
                  onPressed: () => showPullShareCodeDialog(context, onImported: _loadAll, onOpenRule: widget.onOpenRule),
                ),
                IconButton(
                  icon: const Icon(Icons.refresh, size: 18),
                  tooltip: '刷新',
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                  padding: EdgeInsets.zero,
                  onPressed: _loadAll,
                ),
              ],
            ),
          ),
        Padding(
          padding: EdgeInsets.fromLTRB(widget.embedded ? 8 : 16, 4, widget.embedded ? 8 : 16, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!offlineOnly) ...[
                Row(
                  children: [
                    Flexible(child: _buildInkActionChip(cs, isDark, loggedIn)),
                    const SizedBox(width: 6),
                    Expanded(
                      child: SizedBox(
                        height: 30,
                        child: FilledButton.tonalIcon(
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            minimumSize: const Size(0, 30),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: _openPublish,
                          icon: const Icon(Icons.upload_rounded, size: 14),
                          label: const Text('传口令 +1墨水', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11)),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
              ],
              _buildScopeSegmentedBar(cs, isDark, offlineOnly: offlineOnly),
              const SizedBox(height: 6),
              SizedBox(
                height: 34,
                child: TextField(
                  controller: _searchCtrl,
                  style: const TextStyle(fontSize: 12),
                  onSubmitted: (_) => _loadAll(),
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: '搜索分享规则或作者...',
                    hintStyle: const TextStyle(fontSize: 12),
                    prefixIcon: const Icon(Icons.search, size: 16),
                    prefixIconConstraints: const BoxConstraints(minWidth: 32, maxHeight: 34),
                    suffixIcon: _searchCtrl.text.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.close_rounded, size: 15),
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(minWidth: 28, minHeight: 34),
                            onPressed: () {
                              _searchCtrl.clear();
                              _loadAll();
                            },
                          )
                        : null,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    isDense: true,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Flexible(
                    child: CompactFilterDropdown<String>(
                      prefix: '分类',
                      showPrefix: !widget.embedded,
                      height: 28,
                      selectedValue: _category,
                      options: _catToApi.keys
                          .map<CompactFilterOption<String>>((k) => (value: k, label: k, count: null, icon: null))
                          .toList(),
                      onSelected: (v) {
                        setState(() => _category = v);
                        _loadAll();
                      },
                    ),
                  ),
                  if (_scope != 'mine') ...[
                    const SizedBox(width: 5),
                    Flexible(
                      child: CompactFilterDropdown<String>(
                        prefix: '排序',
                        showPrefix: !widget.embedded,
                        height: 28,
                        icon: Icons.sort_rounded,
                        selectedValue: _sort,
                        options: const [
                          (value: 'latest', label: '最新', count: null, icon: null),
                          (value: 'hot', label: '最热', count: null, icon: null),
                          (value: 'likes', label: '最多赞', count: null, icon: null),
                        ],
                        onSelected: (v) {
                          setState(() => _sort = v);
                          _loadAll();
                        },
                      ),
                    ),
                    const SizedBox(width: 5),
                    if (!offlineOnly) Flexible(child: _buildFollowingToggle(cs, isDark)),
                  ],
                ],
              ),
            ],
          ),
        ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : effectiveScope == 'mine' && !loggedIn
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('登录后即可查看与导入我的规则分享（不占用个人云空间）', style: TextStyle(fontSize: 12.5, color: theme.hintColor)),
                          const SizedBox(height: 10),
                          FilledButton(
                            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CloudAuthSubpage())).then((_) => _loadAll()),
                            child: const Text('登录云通行证'),
                          ),
                        ],
                      ),
                    )
                  : _cards.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Text(
                              effectiveScope == 'mine'
                                  ? '暂无你的云端分享，点击「传口令 +1墨水」即可上传'
                                  : (offlineOnly ? '暂无公开分享规则，点击右上角扫一扫可按口令导入' : '暂无公开分享规则，点击上方传口令即可首发领 +1 墨水'),
                              textAlign: TextAlign.center,
                              style: TextStyle(color: theme.hintColor),
                            ),
                          ),
                        )
                      : ListView.separated(
                          padding: EdgeInsets.symmetric(horizontal: widget.embedded ? 8 : 16, vertical: 8),
                          itemCount: _cards.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 8),
                          itemBuilder: (_, idx) {
                            final card = _cards[idx];
                            final mine = _isMineCard(card);
                            return MarketPlazaCard(
                              card: card,
                              isMine: mine,
                              importing: _importingId == card.id,
                              onTapCard: () => PlazaRuleDetailSheet.show(
                                context,
                                card,
                                _loadAll,
                                onOpenRule: widget.onOpenRule,
                              ),
                              onQuickImport: () => _handleQuickImport(card),
                            );
                          },
                        ),
        ),
      ],
    );
  }
}
