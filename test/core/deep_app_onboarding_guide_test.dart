import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_app_onboarding_guide.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';

void main() {
  const rawGuide = {
    'version': 1,
    'title': '网盘服务快速开始',
    'summary': '登录账号并确认本机状态。',
    'steps': [
      {
        'title': '选择网盘',
        'description': '打开底座，选择需要使用的网盘服务。',
        'checklist': ['确认服务可用'],
        'actionId': 'open-capability',
      },
    ],
  };
  final rawStep =
      Map<String, dynamic>.from((rawGuide['steps'] as List).single as Map);

  test('解析带版本、步骤、清单和允许操作的向导', () {
    final guide = DeepAppOnboardingGuide.tryParse(rawGuide);

    expect(guide?.version, 1);
    expect(guide?.title, '网盘服务快速开始');
    expect(guide?.steps.single.checklist, ['确认服务可用']);
    expect(guide?.steps.single.actionId, 'open-capability');
  });

  test('DeepAppPackage 从 app.onboardingGuide 读取向导', () {
    final pkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'app': {'id': 'disk', 'name': '网盘', 'onboardingGuide': rawGuide},
      'pages': {
        'home': {
          'title': '网盘',
          'root': {
            'type': 'Text',
            'props': {'text': '网盘'}
          }
        },
      },
    });

    expect(pkg.onboardingGuide?.title, '网盘服务快速开始');
    expect(
      DeepAppOnboardingGuide.versionFromSourceJson(
        '{"app":{"onboardingGuide":{"version":1,"title":"向导","summary":"摘要","steps":[{"title":"步骤","description":"说明"}]}}}',
      ),
      1,
    );
    expect(DeepAppOnboardingGuide.versionFromSourceJson('{broken'), 0);
  });

  test('未知操作被丢弃，步骤文本继续可用', () {
    final guide = DeepAppOnboardingGuide.tryParse({
      ...rawGuide,
      'steps': [
        {
          ...rawStep,
          'actionId': 'delete-arbitrary-path',
        },
      ],
    });

    expect(guide?.steps.single.description, '打开底座，选择需要使用的网盘服务。');
    expect(guide?.steps.single.actionId, isNull);
  });

  test('拒绝空白或超限描述、非法版本和不受支持的步骤数量', () {
    expect(DeepAppOnboardingGuide.tryParse(null), isNull);
    expect(
        DeepAppOnboardingGuide.tryParse({...rawGuide, 'version': 0}), isNull);
    expect(
        DeepAppOnboardingGuide.tryParse({...rawGuide, 'version': 1.5}), isNull);
    expect(DeepAppOnboardingGuide.tryParse({...rawGuide, 'title': ''}), isNull);
    expect(DeepAppOnboardingGuide.tryParse({...rawGuide, 'steps': []}), isNull);
    expect(
      DeepAppOnboardingGuide.tryParse(
          {...rawGuide, 'steps': List.filled(9, rawStep)}),
      isNull,
    );
  });

  test('拒绝损坏步骤和超限清单', () {
    expect(
        DeepAppOnboardingGuide.tryParse({
          ...rawGuide,
          'steps': ['bad']
        }),
        isNull);
    expect(
      DeepAppOnboardingGuide.tryParse({
        ...rawGuide,
        'steps': [
          {...rawStep, 'checklist': List.filled(6, '确认状态')},
        ],
      }),
      isNull,
    );
  });
}
