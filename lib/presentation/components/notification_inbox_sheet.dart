import 'package:flutter/material.dart';
import '../../core/auth/cloud_auth_service.dart';
import '../../core/market/notification_inbox_service.dart';
import '../pages/sync/cloud_auth_subpage.dart';

/// 站内信通知中心抽屉（含收件箱列表、单条/全部已读与站内信/邮箱通知偏好开关）
class NotificationInboxSheet extends StatefulWidget {
  final NotificationInboxService? service;

  const NotificationInboxSheet({super.key, this.service});

  static Future<void> show(BuildContext context, {NotificationInboxService? service}) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => FractionallySizedBox(
        heightFactor: 0.78,
        child: NotificationInboxSheet(service: service),
      ),
    );
  }

  @override
  State<NotificationInboxSheet> createState() => _NotificationInboxSheetState();
}

class _NotificationInboxSheetState extends State<NotificationInboxSheet> {
  NotificationInboxService get _service => widget.service ?? NotificationInboxService.instance;

  bool _showPrefs = false;
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;
  List<NotificationInboxItem> _items = [];
  int? _nextCursor;
  bool _hasMore = false;
  List<NotificationPrefItem> _prefs = [];

  @override
  void initState() {
    super.initState();
    _loadInbox();
  }

  Future<void> _loadInbox({bool append = false}) async {
    if (append) {
      if (_loadingMore || !_hasMore || _nextCursor == null) return;
      setState(() => _loadingMore = true);
    } else {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final page = await _service.fetchInbox(cursorId: append ? _nextCursor : null);
      if (!append) _service.fetchBadge().catchError((_) => 0);
      if (!mounted) return;
      setState(() {
        if (append) {
          final seen = _items.map((e) => e.id).toSet();
          _items = [..._items, ...page.items.where((e) => !seen.contains(e.id))];
        } else {
          _items = page.items;
        }
        _nextCursor = page.nextCursor;
        _hasMore = page.hasMore;
      });
    } catch (e) {
      if (mounted && !append) setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadingMore = false;
        });
      }
    }
  }

  Future<void> _loadPrefs() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await _service.fetchPreferences();
      if (mounted) setState(() => _prefs = list);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _markRead(NotificationInboxItem item) async {
    if (!item.isUnread) return;
    try {
      await _service.markRead(item.id);
      if (!mounted) return;
      setState(() {
        _items = _items
            .map((e) => e.id == item.id ? e.copyWith(readAt: DateTime.now().toIso8601String()) : e)
            .toList();
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
        );
      }
    }
  }

  Future<void> _markAllRead() async {
    if (_items.isEmpty) return;
    final cutoffId = _items.map((e) => e.id).reduce((a, b) => a > b ? a : b);
    try {
      await _service.markAllRead(cutoffId);
      if (!mounted) return;
      final nowIso = DateTime.now().toIso8601String();
      setState(() {
        _items = _items.map((e) => e.isUnread ? e.copyWith(readAt: nowIso) : e).toList();
      });
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已全部标记为已读')));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
        );
      }
    }
  }

  Future<void> _togglePref(NotificationPrefItem pref, bool next) async {
    try {
      await _service.updatePreference(
        category: pref.category,
        channelType: pref.channelType,
        enabled: next,
      );
      if (!mounted) return;
      setState(() {
        _prefs = _prefs
            .map((p) => (p.category == pref.category && p.channelType == pref.channelType)
                ? NotificationPrefItem(
                    category: p.category,
                    channelType: p.channelType,
                    enabled: next,
                    locked: p.locked,
                  )
                : p)
            .toList();
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
        );
      }
    }
  }

  static String _catLabel(String raw) => switch (raw.toUpperCase()) {
        'SECURITY' => '安全提醒',
        'SOCIAL' => '社交互动',
        'ANNOUNCEMENT' => '系统公告',
        'WORKFLOW' => '任务流程',
        _ => raw,
      };

  static String _channelLabel(String raw) => raw.toUpperCase() == 'EMAIL' ? '邮箱通知' : '站内信';

  static String _shortTime(String? raw) {
    if (raw == null || raw.isEmpty) return '';
    return raw.replaceFirst('T', ' ').split('.').first;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final loggedIn = CloudAuthService.instance.isLoggedIn;
    final hasUnread = _items.any((e) => e.isUnread);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        children: [
          Row(
            children: [
              Icon(_showPrefs ? Icons.tune_rounded : Icons.notifications_outlined, size: 19, color: cs.primary),
              const SizedBox(width: 8),
              Text(
                _showPrefs ? '通知偏好' : '站内信通知',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              const Spacer(),
              if (!_showPrefs && loggedIn && hasUnread)
                TextButton(onPressed: _markAllRead, child: const Text('全部已读')),
              if (loggedIn)
                IconButton(
                  tooltip: _showPrefs ? '返回站内信' : '通知偏好',
                  icon: Icon(_showPrefs ? Icons.inbox_outlined : Icons.tune_rounded, size: 19),
                  onPressed: () {
                    setState(() => _showPrefs = !_showPrefs);
                    if (_showPrefs) {
                      _loadPrefs();
                    } else {
                      _loadInbox();
                    }
                  },
                ),
              IconButton(
                icon: const Icon(Icons.close_rounded, size: 20),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          const Divider(height: 12),
          Expanded(
            child: !loggedIn
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('登录后即可查看站内信通知', style: TextStyle(color: theme.hintColor)),
                        const SizedBox(height: 10),
                        FilledButton(
                          onPressed: () {
                            Navigator.of(context).pop();
                            Navigator.push(context, MaterialPageRoute(builder: (_) => const CloudAuthSubpage()));
                          },
                          child: const Text('登录云通行证'),
                        ),
                      ],
                    ),
                  )
                : _loading
                    ? const Center(child: CircularProgressIndicator())
                    : _error != null
                        ? Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(_error!, textAlign: TextAlign.center, style: TextStyle(color: cs.error)),
                                const SizedBox(height: 8),
                                TextButton(
                                  onPressed: _showPrefs ? _loadPrefs : _loadInbox,
                                  child: const Text('重试'),
                                ),
                              ],
                            ),
                          )
                        : _showPrefs
                            ? _buildPrefsList(theme, cs)
                            : _buildInboxList(theme, cs),
          ),
        ],
      ),
    );
  }

  Widget _buildInboxList(ThemeData theme, ColorScheme cs) {
    if (_items.isEmpty) {
      return Center(child: Text('暂无站内信通知', style: TextStyle(color: theme.hintColor)));
    }
    return ListView.separated(
      itemCount: _items.length + (_hasMore ? 1 : 0),
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (_, idx) {
        if (idx >= _items.length) {
          return Center(
            child: TextButton(
              onPressed: _loadingMore ? null : () => _loadInbox(append: true),
              child: Text(_loadingMore ? '加载中...' : '加载更多'),
            ),
          );
        }
        final item = _items[idx];
        return ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          onTap: () => _markRead(item),
          leading: Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Icon(
              item.isUnread ? Icons.circle : Icons.circle_outlined,
              size: 10,
              color: item.isUnread ? cs.primary : theme.hintColor.withOpacity(0.45),
            ),
          ),
          title: Row(
            children: [
              Expanded(
                child: Text(
                  item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: item.isUnread ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Text(_catLabel(item.category), style: TextStyle(fontSize: 10.5, color: theme.hintColor)),
            ],
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (item.body.isNotEmpty) ...[
                const SizedBox(height: 3),
                Text(item.body, style: TextStyle(fontSize: 12.5, color: theme.colorScheme.onSurfaceVariant)),
              ],
              const SizedBox(height: 3),
              Text(
                item.actorUsername != null && !item.title.contains(item.actorUsername!)
                    ? '来自 ${item.actorUsername} · ${_shortTime(item.createdAt)}'
                    : _shortTime(item.createdAt),
                style: TextStyle(fontSize: 10.5, color: theme.hintColor),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildPrefsList(ThemeData theme, ColorScheme cs) {
    if (_prefs.isEmpty) {
      return Center(child: Text('暂无可配置的通知偏好', style: TextStyle(color: theme.hintColor)));
    }
    return ListView.separated(
      itemCount: _prefs.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (_, idx) {
        final p = _prefs[idx];
        return SwitchListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          title: Text('${_catLabel(p.category)} · ${_channelLabel(p.channelType)}',
              style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
          subtitle: p.locked
              ? Text('安全类站内信不可关闭', style: TextStyle(fontSize: 11.5, color: theme.hintColor))
              : (p.channelType == 'EMAIL'
                  ? Text('默认关闭，开启后才会发送通知邮件', style: TextStyle(fontSize: 11.5, color: theme.hintColor))
                  : null),
          value: p.enabled,
          onChanged: p.locked ? null : (v) => _togglePref(p, v),
        );
      },
    );
  }
}
