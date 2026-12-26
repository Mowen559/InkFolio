import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/browser/browser_app_launcher.dart';
import '../../core/network/http_client.dart';
import '../../core/toolkits/tmdb_toolkit_service.dart';

/// TMDB 刮削器凭据配置与手动搜片匹配弹窗
class TmdbMatchAndSettingsSheet {
  TmdbMatchAndSettingsSheet._();

  static const String tmdbApiApplyUrl = 'https://www.themoviedb.org/settings/api';

  static Future<bool> showSettingsDialog(BuildContext context) async {
    final current = await TmdbToolkitService.loadConfig();
    if (!context.mounted) return false;
    final keyCtrl = TextEditingController(text: current.apiKey);
    final apiProxyCtrl = TextEditingController(text: current.apiProxy);
    final imgProxyCtrl = TextEditingController(text: current.imageProxy);
    final langCtrl = TextEditingController(text: current.language);
    String? testStatus;
    bool testing = false;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Text('TMDB 刮削器与凭据设置', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    '此工具包支持独立搜片刮削、本地剧集文件名解析，并自动赋能所有 Forward / CapyPlayer 组件中的 Widget.tmdb 调用。所有凭据仅保存于本地，绝不内置或上传任何 API Key。',
                    style: TextStyle(fontSize: 12.5, height: 1.4),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Theme.of(ctx).colorScheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: Theme.of(ctx).colorScheme.outlineVariant.withOpacity(0.5),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.help_outline_rounded, size: 15),
                            const SizedBox(width: 6),
                            const Expanded(
                              child: Text('如何免费获取 TMDB 密钥', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
                            ),
                            TextButton.icon(
                              style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                              onPressed: () {
                                Clipboard.setData(const ClipboardData(text: tmdbApiApplyUrl));
                                ScaffoldMessenger.of(ctx).showSnackBar(
                                  const SnackBar(content: Text('已复制 TMDB 申请地址')),
                                );
                              },
                              icon: const Icon(Icons.copy_rounded, size: 14),
                              label: const Text('复制地址', style: TextStyle(fontSize: 11.5)),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          '1. 注册并登录 themoviedb.org 账号（完成邮箱验证）；\n'
                          '2. 打开设置 → API → 点击申请 Developer 密钥；\n'
                          '3. 用途选个人学习/非商业，填写任意本地应用名即可秒批；\n'
                          '4. 复制「API 密钥 (v3)」或「API 读访问令牌 (v4)」粘贴到下方并测试连通。',
                          style: TextStyle(fontSize: 11.5, height: 1.45),
                        ),
                        const SizedBox(height: 6),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
                          onPressed: () => BrowserAppLauncher.openUrl(ctx, tmdbApiApplyUrl),
                          icon: const Icon(Icons.open_in_new_rounded, size: 15),
                          label: const Text('去 TMDB 官网申请密钥', style: TextStyle(fontSize: 12)),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: keyCtrl,
                    decoration: InputDecoration(
                      labelText: 'TMDB API Key (v3) 或 v4 Read Token',
                      hintText: '在 themoviedb.org 申请个人 Key 后填入',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: apiProxyCtrl,
                    decoration: InputDecoration(
                      labelText: 'API 反代域名（可选，留空直连默认协议）',
                      hintText: TmdbConfig.defaultApiBase,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: imgProxyCtrl,
                    decoration: InputDecoration(
                      labelText: '海报图片反代域名（可选）',
                      hintText: TmdbConfig.defaultImageBase,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: langCtrl,
                    decoration: InputDecoration(
                      labelText: '首选元数据语言',
                      hintText: 'zh-CN / en-US',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      OutlinedButton.icon(
                        onPressed: testing
                            ? null
                            : () async {
                                setLocal(() {
                                  testing = true;
                                  testStatus = '正在检测 TMDB 连通性...';
                                });
                                try {
                                  final probeCfg = TmdbConfig(
                                    apiKey: keyCtrl.text.trim(),
                                    apiProxy: apiProxyCtrl.text.trim(),
                                    imageProxy: imgProxyCtrl.text.trim(),
                                    language: langCtrl.text.trim().isEmpty ? 'zh-CN' : langCtrl.text.trim(),
                                  );
                                  final data = await TmdbToolkitService.requestEndpoint(
                                    AppHttpClient.instance.dio,
                                    '/trending/all/day',
                                    overrideConfig: probeCfg,
                                  );
                                  final list = data is Map && data['results'] is List ? data['results'] as List : const [];
                                  setLocal(() => testStatus = '✅ 连通成功，获取今日趋势 ${list.length} 条');
                                } catch (e) {
                                  setLocal(() => testStatus = '❌ $e');
                                } finally {
                                  setLocal(() => testing = false);
                                }
                              },
                        icon: const Icon(Icons.bolt_rounded, size: 16),
                        label: const Text('测试连通'),
                      ),
                      const SizedBox(width: 10),
                      if (testStatus != null)
                        Expanded(
                          child: Text(
                            testStatus!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
            FilledButton(
              onPressed: () async {
                await TmdbToolkitService.saveConfig(TmdbConfig(
                  apiKey: keyCtrl.text.trim(),
                  apiProxy: apiProxyCtrl.text.trim(),
                  imageProxy: imgProxyCtrl.text.trim(),
                  language: langCtrl.text.trim().isEmpty ? 'zh-CN' : langCtrl.text.trim(),
                ));
                if (ctx.mounted) Navigator.of(ctx).pop(true);
              },
              child: const Text('保存配置'),
            ),
          ],
        ),
      ),
    );
    keyCtrl.dispose();
    apiProxyCtrl.dispose();
    imgProxyCtrl.dispose();
    langCtrl.dispose();
    return saved == true;
  }

  /// 手动关键词刮削 / TMDB 匹配校对面板
  static Future<Map<String, dynamic>?> showManualMatchDialog(
    BuildContext context, {
    String initialQuery = '',
  }) async {
    final ctrl = TextEditingController(text: initialQuery);
    List<Map<String, dynamic>> hits = const [];
    bool loading = false;
    String? errMsg;

    final picked = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          Future<void> runSearch() async {
            final q = ctrl.text.trim();
            if (q.isEmpty) return;
            setLocal(() {
              loading = true;
              errMsg = null;
            });
            try {
              final outcome = await TmdbToolkitService.scrapeFilename(AppHttpClient.instance.dio, q);
              if (outcome['configured'] != true) {
                setLocal(() => errMsg = '尚未配置 TMDB API Key，请先点击右上角「配置 Key」');
                return;
              }
              final cands = outcome['candidates'] is List
                  ? (outcome['candidates'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
                  : const <Map<String, dynamic>>[];
              setLocal(() => hits = cands);
            } catch (e) {
              setLocal(() => errMsg = '$e');
            } finally {
              setLocal(() => loading = false);
            }
          }

          return AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            title: Row(
              children: [
                const Expanded(child: Text('TMDB 手动刮削与匹配', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700))),
                TextButton.icon(
                  onPressed: () async {
                    await showSettingsDialog(ctx);
                  },
                  icon: const Icon(Icons.key_rounded, size: 16),
                  label: const Text('配置 Key'),
                ),
              ],
            ),
            content: SizedBox(
              width: 480,
              height: 420,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: ctrl,
                          onSubmitted: (_) => runSearch(),
                          decoration: InputDecoration(
                            labelText: '片名或视频文件名 (支持 S01E02 自动清洗)',
                            hintText: '例如：Severance.S02E03.1080p.mkv',
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(onPressed: loading ? null : runSearch, child: const Text('刮削')),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (errMsg != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(errMsg!, style: TextStyle(color: Colors.red.shade600, fontSize: 12.5))),
                  if (loading) const LinearProgressIndicator(),
                  Expanded(
                    child: hits.isEmpty
                        ? Center(child: Text(errMsg == null ? '输入文件名或关键词点击刮削预览匹配候选项' : '', style: TextStyle(color: Theme.of(ctx).hintColor, fontSize: 13)))
                        : ListView.separated(
                            itemCount: hits.length,
                            separatorBuilder: (_, __) => const Divider(height: 1),
                            itemBuilder: (_, idx) {
                              final h = hits[idx];
                              final cover = '${h['cover'] ?? ''}';
                              return ListTile(
                                contentPadding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
                                leading: ClipRRect(
                                  borderRadius: BorderRadius.circular(6),
                                  child: cover.isNotEmpty
                                      ? Image.network(cover, width: 42, height: 60, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const Icon(Icons.movie_outlined))
                                      : const SizedBox(width: 42, height: 60, child: Icon(Icons.movie_outlined)),
                                ),
                                title: Text('${h['title'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis),
                                subtitle: Text('${h['subtitle'] ?? ''} · TMDB #${h['tmdbId'] ?? ''}\n${h['description'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5)),
                                trailing: Text('${h['rating'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w700)),
                                onTap: () => Navigator.of(ctx).pop(h),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
            actions: [TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('关闭'))],
          );
        },
      ),
    );
    ctrl.dispose();
    return picked;
  }
}
