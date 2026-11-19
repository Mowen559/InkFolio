import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';
import '../database/app_database.dart';
import '../device/app_device_info_service.dart';

/// 问题反馈分类
enum FeedbackCategory {
  bug('bug', '缺陷报错'),
  feature('feature', '功能建议'),
  visual('visual', '视觉与体验'),
  other('other', '其他咨询');

  final String key;
  final String label;
  const FeedbackCategory(this.key, this.label);
}

/// 反馈截图/图片模型
class FeedbackImage {
  final String name;
  final Uint8List bytes;
  final int size;

  FeedbackImage({
    required this.name,
    required this.bytes,
    int? size,
  }) : size = size ?? bytes.length;

  /// Base64 数据 URL (格式: data:image/jpeg;base64,xxx)
  String get dataUrl {
    final mime = name.toLowerCase().endsWith('.png') ? 'image/png' : 'image/jpeg';
    return 'data:$mime;base64,${base64Encode(bytes)}';
  }

  /// 纯 Base64 字符串
  String get rawBase64 => base64Encode(bytes);
}

/// 问题反馈命令对象
class FeedbackCmd {
  final String title;
  final String content;
  final FeedbackCategory category;
  final String? contact;
  final String? clientVersion;
  final String? osInfo;
  final String? botToken;
  final List<FeedbackImage> images;

  const FeedbackCmd({
    required this.title,
    required this.content,
    required this.category,
    this.contact,
    this.clientVersion,
    this.osInfo,
    this.botToken,
    this.images = const [],
  });

  Map<String, dynamic> toJson() => {
        'title': title,
        'content': content,
        'category': category.key,
        if (contact != null && contact!.isNotEmpty) 'contact': contact,
        if (clientVersion != null) 'clientVersion': clientVersion,
        if (osInfo != null) 'osInfo': osInfo,
        if (images.isNotEmpty) 'images': images.map((img) => img.dataUrl).toList(),
      };
}

/// 反馈提交结果
class FeedbackResult {
  final bool success;
  final int? issueNumber;
  final String? issueUrl;
  final String message;
  final bool isFallbackUrl;

  const FeedbackResult({
    required this.success,
    this.issueNumber,
    this.issueUrl,
    required this.message,
    this.isFallbackUrl = false,
  });
}

/// 移动端与桌面端统一问题反馈服务 (AppFeedbackService)
/// 100% 对齐 Electron 端发版主仓库 (Mowen559/deepcloud-releases) 提交协议
class AppFeedbackService {
  static final AppFeedbackService instance = AppFeedbackService._internal();
  factory AppFeedbackService() => instance;
  AppFeedbackService._internal();

  static const String repoOwner = 'Mowen559';
  static const String repoName = 'deepcloud-releases';
  static const String keyBotToken = 'sys_github_bot_token';

  static const List<String> gatewayUrls = [
    'https://deepcloud-rules-bot.mowen2478.workers.dev/api/v1/feedback/submit-issue',
    'https://mowen.mcccd.cc.cd/api/v1/feedback/submit-issue',
  ];

  late final Dio _dio = _createDio();

  static Dio _createDio() {
    final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 15),
    ));
    dio.httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: () {
        final client = HttpClient();
        // 自动读取并遵循操作系统/网络环境配置的系统代理 (支持 Clash / V2Ray / Windows 系统代理)
        client.findProxy = HttpClient.findProxyFromEnvironment;
        client.badCertificateCallback = (cert, host, port) => true;
        return client;
      },
    );
    return dio;
  }

  /// 读取本地保存的 GitHub Bot 访问令牌
  Future<String?> getStoredBotToken() async {
    try {
      final token = await AppDatabase.instance.getVar(keyBotToken);
      return (token != null && token.trim().isNotEmpty) ? token.trim() : null;
    } catch (_) {
      return null;
    }
  }

  /// 持久化保存或清除 GitHub Bot 访问令牌
  Future<void> saveBotToken(String? token) async {
    try {
      if (token == null || token.trim().isEmpty) {
        await AppDatabase.instance.clearVar(keyBotToken);
      } else {
        await AppDatabase.instance.putVar(keyBotToken, token.trim());
      }
    } catch (_) {}
  }

  /// 上传截图至 GitHub 仓库 contents 目录 (对齐 Electron uploadImageToGitHubRepo)
  Future<String?> uploadImageToGitHubRepo(
    FeedbackImage image,
    String token,
    int index,
  ) async {
    try {
      final now = DateTime.now();
      final dateStr = '${now.year}-${now.month.toString().padLeft(2, '0')}';
      final randomSuffix = (Random().nextInt(900000) + 100000).toString();
      final ext = image.name.toLowerCase().endsWith('.png') ? 'png' : 'jpg';
      final fileName = 'feedback-${now.millisecondsSinceEpoch}-$index-$randomSuffix.$ext';
      final filePath = 'assets/feedback/$dateStr/$fileName';

      final res = await _dio.put(
        'https://api.github.com/repos/$repoOwner/$repoName/contents/$filePath',
        options: Options(headers: {
          'Authorization': 'Bearer $token',
          'Accept': 'application/vnd.github.v3+json',
          'Content-Type': 'application/json',
        }),
        data: {
          'message': 'upload user feedback image $fileName [skip ci]',
          'content': image.rawBase64,
        },
      );

      if (res.statusCode == 200 || res.statusCode == 201) {
        return 'https://raw.githubusercontent.com/$repoOwner/$repoName/main/$filePath';
      }
    } catch (_) {}
    return null;
  }

  /// 提交用户反馈 (优先 GitHub 直连 -> 备用网关 -> 降级预填 Issue URL)
  Future<FeedbackResult> submitFeedback(FeedbackCmd cmd) async {
    // 1. 装配设备与版本信息
    final device = await AppDeviceInfoService.instance.getDeviceInfo();
    final version = cmd.clientVersion ?? device.clientVersion;
    final os = cmd.osInfo ?? device.shortSummary;

    final token = cmd.botToken ?? await getStoredBotToken();

    // 2. 渠道一：若配置了 Bot Token，直接调用 GitHub REST API 直提
    if (token != null && token.isNotEmpty) {
      final directRes = await _submitDirectToGitHub(cmd, version, os, token);
      if (directRes != null) return directRes;
    }

    // 3. 渠道二：尝试官方代理网关
    final payload = {
      ...cmd.toJson(),
      'clientVersion': version,
      'osInfo': os,
    };
    for (final gw in gatewayUrls) {
      try {
        final resp = await _dio.post(gw, data: payload);
        if (resp.statusCode == 200 && resp.data is Map) {
          final data = resp.data as Map;
          if (data['success'] == true) {
            return FeedbackResult(
              success: true,
              issueNumber: data['issueNumber'] as int?,
              issueUrl: data['issueUrl'] as String?,
              message: (data['message'] as String?) ?? '反馈已成功提交至发版仓库！',
            );
          }
        }
      } catch (e) {
        debugPrint('[AppFeedbackService] 网关 $gw 投递失败: $e');
        continue;
      }
    }

    // 4. 渠道三：降级生成带有预填内容的规范 GitHub Issue 链接
    final safeTitle = Uri.encodeComponent('[用户反馈] ${cmd.title}');
    final imageNote = cmd.images.isNotEmpty
        ? '\n- **附带截图**: 已选择 ${cmd.images.length} 张图片（可直接在 Issue 输入框中粘贴）'
        : '';
    final bodyLines = [
      '### 📝 用户端问题反馈',
      '',
      '- **反馈分类**: `${cmd.category.label}`',
      '- **客户端版本**: `$version`',
      '- **运行环境**: `$os`',
      '- **硬件架构**: `${device.architecture}`',
      '- **联系方式**: ${cmd.contact?.isNotEmpty == true ? cmd.contact : "未留下"}',
      if (imageNote.isNotEmpty) imageNote,
      '',
      '#### 详细描述',
      cmd.content,
      '',
      '---',
      '> *本工单由 DeepCloud 客户端直通通道生成* 🚀',
    ];
    final safeBody = Uri.encodeComponent(bodyLines.join('\n'));
    final fallbackUrl = 'https://github.com/$repoOwner/$repoName/issues/new?title=$safeTitle&body=$safeBody';

    return FeedbackResult(
      success: true,
      issueUrl: fallbackUrl,
      message: '直连通道繁忙，已为您生成规范 Issue 工单链接！',
      isFallbackUrl: true,
    );
  }

  /// 直连 GitHub Issues API
  Future<FeedbackResult?> _submitDirectToGitHub(
    FeedbackCmd cmd,
    String version,
    String os,
    String token,
  ) async {
    try {
      // 1. 处理图片上传
      final uploadedUrls = <String>[];
      if (cmd.images.isNotEmpty) {
        for (var i = 0; i < cmd.images.length; i++) {
          final url = await uploadImageToGitHubRepo(cmd.images[i], token, i + 1);
          if (url != null) uploadedUrls.add(url);
        }
      }

      final imageMarkdown = uploadedUrls.isNotEmpty
          ? '\n#### 📷 截图与图片证据 (${uploadedUrls.length})\n${uploadedUrls.asMap().entries.map((e) => '![问题截图 ${e.key + 1}](${e.value})').join('\n')}\n'
          : '';

      final bodyLines = [
        '### 📝 用户端问题反馈',
        '',
        '- **反馈分类**: `${cmd.category.label}`',
        '- **客户端版本**: `$version`',
        '- **运行环境**: `$os`',
        '- **联系方式**: ${cmd.contact?.isNotEmpty == true ? cmd.contact : "未留下"}',
        '',
        '#### 详细描述',
        cmd.content,
        if (imageMarkdown.isNotEmpty) imageMarkdown,
        '---',
        '> *本工单由 DeepCloud 客户端直通渠道提交至 $repoName* 🚀',
      ];

      final res = await _dio.post(
        'https://api.github.com/repos/$repoOwner/$repoName/issues',
        options: Options(headers: {
          'Authorization': 'Bearer $token',
          'Accept': 'application/vnd.github.v3+json',
          'Content-Type': 'application/json',
        }),
        data: {
          'title': '[用户反馈] ${cmd.title}',
          'body': bodyLines.join('\n'),
          'labels': ['user-feedback', cmd.category == FeedbackCategory.bug ? 'bug' : 'enhancement'],
        },
      );

      if (res.statusCode == 201 && res.data is Map) {
        final data = res.data as Map;
        return FeedbackResult(
          success: true,
          issueNumber: data['number'] as int?,
          issueUrl: data['html_url'] as String?,
          message: '反馈提交成功！已在发版仓库生成官方工单 #${data['number']}。感谢您的支持！',
        );
      }
    } catch (_) {}
    return null;
  }

  /// 打开浏览器链接或外部工单
  Future<bool> launchIssueUrl(String url) async {
    try {
      final uri = Uri.parse(url);
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }
}
