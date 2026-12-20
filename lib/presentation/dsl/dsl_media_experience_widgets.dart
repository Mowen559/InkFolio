import 'package:flutter/material.dart';
import 'dsl_facet_filter_sheet.dart';
import 'dsl_poster_marquee.dart';
import 'dsl_season_episode_picker.dart';

typedef MediaExperienceTrigger = void Function(
  List<Map<String, dynamic>> actions, {
  Map<String, dynamic>? item,
  int? index,
  Map<String, dynamic>? event,
});

class DslMediaExperienceWidgets {
  static Widget? build({
    required BuildContext context,
    required String type,
    required Map<String, dynamic> props,
    required dynamic boundData,
    required MediaExperienceTrigger onTrigger,
    required List<Map<String, dynamic>> onClick,
    required List<Map<String, dynamic>> onChange,
  }) {
    switch (type) {
      case 'PosterMarquee':
        return DslPosterMarquee(items: _records(boundData), props: props);
      case 'FacetFilterSheet':
        return DslFacetFilterSheet(
          groups: _records(boundData),
          props: props,
          onApply: (selected) => onTrigger(onChange, event: {'selected': selected}),
        );
      case 'SeasonEpisodePicker':
        return DslSeasonEpisodePicker(
          seasons: _records(boundData),
          props: props,
          onEpisodeTap: (episode, index) => onTrigger(onClick, item: episode, index: index),
        );
      default:
        return null;
    }
  }

  static List<Map<String, dynamic>> _records(dynamic value) => value is List
      ? value.whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList()
      : const [];
}
