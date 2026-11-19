import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/feedback/app_feedback_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AppFeedbackService Tests', () {
    test('FeedbackCmd maps category and fields correctly to JSON', () {
      const cmd = FeedbackCmd(
        title: '视频播放黑屏',
        content: '开启弹幕后视频概率性黑屏无画面',
        category: FeedbackCategory.bug,
        contact: 'user@example.com',
        clientVersion: 'v1.0.0+1',
        osInfo: 'Android 14 · Xiaomi 14',
      );

      final json = cmd.toJson();
      expect(json['title'], '视频播放黑屏');
      expect(json['content'], '开启弹幕后视频概率性黑屏无画面');
      expect(json['category'], 'bug');
      expect(json['contact'], 'user@example.com');
      expect(json['clientVersion'], 'v1.0.0+1');
      expect(json['osInfo'], 'Android 14 · Xiaomi 14');
    });

    test('FeedbackImage model converts bytes to valid dataUrl and rawBase64', () {
      final sampleBytes = Uint8List.fromList([1, 2, 3, 4, 5]);
      final img = FeedbackImage(name: 'screenshot.png', bytes: sampleBytes);

      expect(img.name, 'screenshot.png');
      expect(img.size, 5);
      expect(img.dataUrl.startsWith('data:image/png;base64,'), isTrue);
      expect(img.rawBase64.isNotEmpty, isTrue);

      final imgJpg = FeedbackImage(name: 'photo.jpg', bytes: sampleBytes);
      expect(imgJpg.dataUrl.startsWith('data:image/jpeg;base64,'), isTrue);
    });

    test('submitFeedback includes screenshot note in fallback URL', () async {
      final sampleBytes = Uint8List.fromList([10, 20, 30]);
      final cmd = FeedbackCmd(
        title: 'UI排版溢出',
        content: '在小屏设备上卡片右侧溢出',
        category: FeedbackCategory.visual,
        images: [
          FeedbackImage(name: 'overflow.png', bytes: sampleBytes),
        ],
      );

      final result = await AppFeedbackService.instance.submitFeedback(cmd);
      expect(result.success, isTrue);
      expect(result.isFallbackUrl, isTrue);

      final decodedUrl = Uri.decodeFull(result.issueUrl!);
      expect(decodedUrl.contains('附带截图'), isTrue);
      expect(decodedUrl.contains('已选择 1 张图片'), isTrue);
    });

    test('submitFeedback falls back to standard GitHub Issue URL when offline or no token', () async {
      const cmd = FeedbackCmd(
        title: '建议增加画质切换快捷键',
        content: '希望支持在全屏播放时按数字键快速切换画质',
        category: FeedbackCategory.feature,
        contact: 'dev@mcccd.cc',
      );

      final result = await AppFeedbackService.instance.submitFeedback(cmd);

      expect(result.success, isTrue);
      expect(result.issueUrl, isNotNull);
      expect(result.issueUrl!.startsWith('https://github.com/Mowen559/deepcloud-releases/issues/new'), isTrue);
      expect(result.isFallbackUrl, isTrue);

      final decodedUrl = Uri.decodeFull(result.issueUrl!);
      expect(decodedUrl.contains('[用户反馈] 建议增加画质切换快捷键'), isTrue);
      expect(decodedUrl.contains('功能建议'), isTrue);
      expect(decodedUrl.contains('dev@mcccd.cc'), isTrue);
      expect(decodedUrl.contains('希望支持在全屏播放时按数字键快速切换画质'), isTrue);
    });

    test('FeedbackCategory labels and keys alignment with Electron', () {
      expect(FeedbackCategory.bug.key, 'bug');
      expect(FeedbackCategory.bug.label, '缺陷报错');
      expect(FeedbackCategory.feature.key, 'feature');
      expect(FeedbackCategory.feature.label, '功能建议');
      expect(FeedbackCategory.visual.key, 'visual');
      expect(FeedbackCategory.visual.label, '视觉与体验');
      expect(FeedbackCategory.other.key, 'other');
      expect(FeedbackCategory.other.label, '其他咨询');
    });
  });
}
