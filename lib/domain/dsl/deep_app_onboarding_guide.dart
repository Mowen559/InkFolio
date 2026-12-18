import 'dart:convert';

/// 由 DeepApp 清单提供的纯声明式首次使用向导。
class DeepAppOnboardingGuide {
  static const int maxSteps = 8;
  static const int maxChecklistItems = 5;
  static const int maxTitleLength = 80;
  static const int maxSummaryLength = 320;
  static const int maxStepTitleLength = 60;
  static const int maxDescriptionLength = 360;
  static const int maxChecklistTextLength = 140;

  static const Set<String> allowedActionIds = {
    'open-capability',
    'probe-runtime',
    'open-runtime-settings',
    'import-local-resources',
    'open-market',
  };

  final int version;
  final String title;
  final String summary;
  final List<DeepAppOnboardingStep> steps;

  const DeepAppOnboardingGuide({
    required this.version,
    required this.title,
    required this.summary,
    required this.steps,
  });

  static DeepAppOnboardingGuide? tryParse(dynamic raw) {
    if (raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);
    final version = _positiveInt(map['version']);
    final title = _boundedText(map['title'], maxTitleLength);
    final summary = _boundedText(map['summary'], maxSummaryLength);
    final rawSteps = map['steps'];
    if (version == null ||
        title == null ||
        summary == null ||
        rawSteps is! List ||
        rawSteps.isEmpty ||
        rawSteps.length > maxSteps) {
      return null;
    }

    final steps = <DeepAppOnboardingStep>[];
    for (final rawStep in rawSteps) {
      final step = DeepAppOnboardingStep.tryParse(rawStep);
      if (step == null) return null;
      steps.add(step);
    }
    return DeepAppOnboardingGuide(
      version: version,
      title: title,
      summary: summary,
      steps: List.unmodifiable(steps),
    );
  }

  static int versionFromSourceJson(String? sourceJson) {
    try {
      final package = jsonDecode(sourceJson ?? '');
      if (package is! Map || package['app'] is! Map) return 0;
      final app = Map<String, dynamic>.from(package['app'] as Map);
      return tryParse(app['onboardingGuide'])?.version ?? 0;
    } catch (_) {
      return 0;
    }
  }

  static int? _positiveInt(dynamic value) {
    if (value is! num || value.toInt() != value || value <= 0) return null;
    return value.toInt();
  }

  static String? _boundedText(dynamic value, int maxLength) {
    if (value is! String) return null;
    final text = value.trim();
    return text.isEmpty || text.length > maxLength ? null : text;
  }
}

class DeepAppOnboardingStep {
  final String title;
  final String description;
  final List<String> checklist;
  final String? actionId;

  const DeepAppOnboardingStep({
    required this.title,
    required this.description,
    this.checklist = const [],
    this.actionId,
  });

  static DeepAppOnboardingStep? tryParse(dynamic raw) {
    if (raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);
    final title = DeepAppOnboardingGuide._boundedText(
        map['title'], DeepAppOnboardingGuide.maxStepTitleLength);
    final description = DeepAppOnboardingGuide._boundedText(
        map['description'], DeepAppOnboardingGuide.maxDescriptionLength);
    final rawChecklist = map['checklist'];
    if (title == null ||
        description == null ||
        (rawChecklist != null && rawChecklist is! List)) return null;
    final checklist = <String>[];
    if (rawChecklist is List) {
      if (rawChecklist.length > DeepAppOnboardingGuide.maxChecklistItems) {
        return null;
      }
      for (final item in rawChecklist) {
        final text = DeepAppOnboardingGuide._boundedText(
            item, DeepAppOnboardingGuide.maxChecklistTextLength);
        if (text == null) return null;
        checklist.add(text);
      }
    }
    final rawAction = map['actionId'];
    final action = rawAction is String &&
            DeepAppOnboardingGuide.allowedActionIds.contains(rawAction)
        ? rawAction
        : null;
    return DeepAppOnboardingStep(
      title: title,
      description: description,
      checklist: List.unmodifiable(checklist),
      actionId: action,
    );
  }
}
