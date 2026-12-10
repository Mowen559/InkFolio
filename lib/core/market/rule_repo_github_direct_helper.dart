import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../database/app_database.dart';
import 'rule_repo_contribution_service.dart';

/// 社区规则直连 PR 提交与云剪切直链解析辅助器
class RuleRepoGithubDirectHelper {
  RuleRepoGithubDirectHelper._();

  static const String _tokenStorageKey = 'rule_repo_direct_token_v1';

  @visibleForTesting
  static String? testMemoryToken;

  static Future<String> loadSavedToken() async {
    final mem = testMemoryToken;
    if (mem != null) return mem.trim();
    try {
      return (await AppDatabase.instance.getVar(_tokenStorageKey).timeout(const Duration(seconds: 1)) ?? '').trim();
    } catch (_) {
      return '';
    }
  }

  static Future<void> saveToken(String raw) async {
    final clean = raw.trim();
    if (testMemoryToken != null) {
      testMemoryToken = clean;
      return;
    }
    try {
      await AppDatabase.instance.putVar(_tokenStorageKey, clean).timeout(const Duration(seconds: 1));
    } catch (_) {}
  }

  /// 将 `云6oooole` / `云5oooole` 云剪贴板短口令转为机器可拉取的原始 HTTPS 地址
  static String resolveCloudPasteFetchUrl(String rawToken) {
    final text = rawToken.trim();
    if (text.isEmpty) return '';
    if (text.startsWith('http://') || text.startsWith('https://')) return text;
    final pasteMe = RegExp(r'云6[o0]+le\/([a-zA-Z0-9_\-\/@]+)', caseSensitive: false).firstMatch(text);
    if (pasteMe != null) {
      final segs = pasteMe.group(1)!.split('/').where((s) => s.isNotEmpty).toList();
      final last = segs.isNotEmpty ? segs.last : '';
      if (last.isNotEmpty) {
        return 'https://pasteme.tyrantg.com/api/getContent/$last';
      }
    }
    final cmdIm = RegExp(r'云5[o0]+le\/([a-zA-Z0-9_\-\/]+)', caseSensitive: false).firstMatch(text);
    if (cmdIm != null) {
      final segs = cmdIm.group(1)!.split('/').where((s) => s.isNotEmpty).toList();
      final last = segs.isNotEmpty ? segs.last : '';
      if (last.isNotEmpty) {
        return 'https://cmd.im/$last';
      }
    }
    return '';
  }

  /// 生成确定性防撞车目录名（解决纯中文名称全部折叠成 `rule-author` 的冲突问题）
  static String buildDeterministicSlug({
    required String category,
    required String title,
    required String author,
  }) {
    String cleanAscii(String input, String fallback) {
      final s = input
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9]'), '-')
          .replaceAll(RegExp(r'-+'), '-')
          .replaceAll(RegExp(r'^-|-$'), '');
      return s.isNotEmpty ? s : fallback;
    }

    final hasNonAsciiTitle = RegExp(r'[^\x00-\x7F]').hasMatch(title);
    final baseTitle = cleanAscii(title, 'rule');
    final hash6 = sha256.convert(utf8.encode('${category.trim()}:${title.trim()}')).toString().substring(0, 6);
    final titlePart = (baseTitle == 'rule' || hasNonAsciiTitle) ? '$baseTitle-$hash6' : baseTitle;
    final authorPart = cleanAscii(author, 'author');
    return '$titlePart-$authorPart';
  }

  /// 使用个人仓库 Token 直接建分支、写入 `rule.json` / `meta.json` 并发起 Pull Request
  static Future<RuleRepoSubmissionResult> submitDirectPr({
    Dio? dio,
    Future<Response<dynamic>> Function({
      required String url,
      String method,
      dynamic data,
      Map<String, dynamic>? queryParameters,
      Options? options,
    })? requestFn,
    required String repo,
    required String token,
    required String title,
    required String category,
    required String author,
    required String version,
    required String description,
    required String contributorName,
    required String ruleContent,
  }) async {
    Future<Response<dynamic>> exec(
      String url, {
      String method = 'GET',
      dynamic data,
      Map<String, dynamic>? queryParameters,
      Options? options,
    }) {
      if (requestFn != null) {
        return requestFn(url: url, method: method, data: data, queryParameters: queryParameters, options: options);
      }
      final client = dio!;
      return client.request<dynamic>(
        url,
        data: data,
        queryParameters: queryParameters,
        options: (options ?? Options()).copyWith(method: method),
      );
    }

    final headers = <String, dynamic>{
      'Authorization': 'Bearer ${token.trim()}',
      'Accept': 'application/vnd.github.v3+json',
      'Content-Type': 'application/json',
    };
    final baseApi = 'https://api.github.com/repos/$repo';
    final slug = buildDeterministicSlug(category: category, title: title, author: author);
    final branch = 'submit/$slug-${DateTime.now().millisecondsSinceEpoch.toString().substring(9)}';

    final refResp = await exec('$baseApi/git/ref/heads/main', options: Options(headers: headers));
    final refMap = refResp.data is String ? jsonDecode(refResp.data as String) : refResp.data;
    final mainSha = '${(refMap as Map)['object']['sha']}';

    await exec(
      '$baseApi/git/refs',
      method: 'POST',
      data: {'ref': 'refs/heads/$branch', 'sha': mainSha},
      options: Options(headers: headers),
    );

    Future<String?> fetchExistingSha(String path) async {
      try {
        final r = await exec(
          '$baseApi/contents/$path',
          queryParameters: {'ref': branch},
          options: Options(headers: headers),
        );
        final m = r.data is String ? jsonDecode(r.data as String) : r.data;
        return m is Map ? m['sha']?.toString() : null;
      } catch (_) {
        return null;
      }
    }

    final formattedRule = '${ruleContent.trim()}\n';
    final rulePath = 'rules/$category/$slug/rule.json';
    final ruleSha = await fetchExistingSha(rulePath);
    await exec(
      '$baseApi/contents/$rulePath',
      method: 'PUT',
      data: {
        'message': 'feat(rules): 添加 《$title》 规则资产',
        'content': base64Encode(utf8.encode(formattedRule)),
        'branch': branch,
        if (ruleSha != null && ruleSha.isNotEmpty) 'sha': ruleSha,
      },
      options: Options(headers: headers),
    );

    final metaPath = 'rules/$category/$slug/meta.json';
    final metaSha = await fetchExistingSha(metaPath);
    final metaContent = const JsonEncoder.withIndent('  ').convert({
      'title': title,
      'author': author,
      'version': version,
      'category': category,
      'description': description,
      'updatedAt': DateTime.now().toIso8601String().split('T').first,
      'contributor': contributorName,
    });
    await exec(
      '$baseApi/contents/$metaPath',
      method: 'PUT',
      data: {
        'message': 'feat(rules): 添加 《$title》 元数据',
        'content': base64Encode(utf8.encode('$metaContent\n')),
        'branch': branch,
        if (metaSha != null && metaSha.isNotEmpty) 'sha': metaSha,
      },
      options: Options(headers: headers),
    );

    final prResp = await exec(
      '$baseApi/pulls',
      method: 'POST',
      data: {
        'title': '[社区投递] 《$title》 - $description',
        'head': branch,
        'base': 'main',
        'body': '### 社区规则直提提交\n\n- **规则名称**: 《$title》\n- **所属分类**: `$category`\n- **贡献者/作者**: $contributorName\n- **更新说明**: $description',
      },
      options: Options(headers: headers),
    );
    final prMap = prResp.data is String ? jsonDecode(prResp.data as String) : prResp.data;
    final prNum = prMap is Map ? int.tryParse('${prMap['number'] ?? ''}') : null;
    final prUrl = prMap is Map ? prMap['html_url']?.toString() : null;
    if (prUrl == null || prUrl.isEmpty) {
      throw StateError('创建审核单失败');
    }
    return RuleRepoSubmissionResult(
      success: true,
      isFallback: false,
      prNumber: prNum,
      prUrl: prUrl,
      message: '已直接提交至规则仓库审核队列！',
    );
  }
}
