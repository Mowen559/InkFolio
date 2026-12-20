import 'package:flutter/material.dart';
import 'dsl_media_experience_helpers.dart';

typedef EpisodeTap = void Function(Map<String, dynamic> episode, int index);

class DslSeasonEpisodePicker extends StatefulWidget {
  final List<Map<String, dynamic>> seasons;
  final Map<String, dynamic> props;
  final EpisodeTap onEpisodeTap;

  const DslSeasonEpisodePicker(
      {super.key,
      required this.seasons,
      required this.props,
      required this.onEpisodeTap});

  @override
  State<DslSeasonEpisodePicker> createState() => _DslSeasonEpisodePickerState();
}

class _DslSeasonEpisodePickerState extends State<DslSeasonEpisodePicker> {
  String? _seasonId;
  String? _episodeId;

  @override
  void initState() {
    super.initState();
    _seasonId = _optionalText(widget.props['selectedSeasonId']);
    _episodeId = _optionalText(widget.props['selectedEpisodeId']);
  }

  @override
  void didUpdateWidget(covariant DslSeasonEpisodePicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    final requestedSeason =
        oldWidget.props['selectedSeasonId'] != widget.props['selectedSeasonId']
            ? widget.props['selectedSeasonId']
            : _seasonId;
    final requestedEpisode = oldWidget.props['selectedEpisodeId'] !=
            widget.props['selectedEpisodeId']
        ? widget.props['selectedEpisodeId']
        : _episodeId;
    final selection = _selection(requestedSeason, requestedEpisode);
    _seasonId = _optionalText(selection.seasonId);
    _episodeId = _optionalText(selection.episodeId);
  }

  @override
  Widget build(BuildContext context) {
    if (_seasons.isEmpty) return const SizedBox.shrink();
    final selectedSeason = _activeSeason;
    final rawEpisodes = _records(selectedSeason['episodes']);
    final episodes = widget.props['reverseEpisodes'] == true
        ? rawEpisodes.reversed.toList()
        : rawEpisodes;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _buildSeasons(context),
      const SizedBox(height: 12),
      if (episodes.isEmpty)
        const Text('暂无分集', textAlign: TextAlign.center)
      else if (widget.props['episodeLayout'] == 'list')
        _buildEpisodeList(episodes)
      else
        _buildEpisodeGrid(episodes),
    ]);
  }

  List<Map<String, dynamic>> get _seasons =>
      uniqueMediaRecordsByStableId(widget.seasons);

  Map<String, dynamic> get _activeSeason {
    final seasons = _seasons;
    final index = seasons.indexWhere(
        (season) => _id(season, seasons.indexOf(season)) == _seasonId);
    return seasons[index < 0 ? 0 : index];
  }

  Widget _buildSeasons(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final activeId = _id(_activeSeason, _seasons.indexOf(_activeSeason));
    if (widget.props['seasonLayout'] == 'dropdown') {
      return PopupMenuButton<String>(
        initialValue: activeId,
        onSelected: (value) => setState(() => _changeSeason(value)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        itemBuilder: (_) => [
          for (var index = 0; index < _seasons.length; index++)
            PopupMenuItem<String>(
              value: _id(_seasons[index], index),
              child: Text(_label(_seasons[index])),
            ),
        ],
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          decoration: BoxDecoration(
            color: theme.colorScheme.primary.withOpacity(isDark ? 0.14 : 0.06),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: theme.colorScheme.primary.withOpacity(isDark ? 0.28 : 0.18),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '季：${_label(_activeSeason)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: theme.colorScheme.primary,
                  ),
                ),
              ),
              Text(
                '（共${_seasons.length}季）',
                style: TextStyle(
                  fontSize: 12,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 4),
              Icon(Icons.keyboard_arrow_down_rounded,
                  size: 18, color: theme.colorScheme.primary),
            ],
          ),
        ),
      );
    }
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: [
        for (var index = 0; index < _seasons.length; index++) ...[
          Builder(builder: (_) {
            final seasonId = _id(_seasons[index], index);
            final selected = seasonId == activeId;
            return Padding(
              padding: const EdgeInsets.only(right: 8),
              child: InkWell(
                borderRadius: BorderRadius.circular(999),
                onTap: () => setState(() => _changeSeason(seasonId)),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                  decoration: BoxDecoration(
                    color: selected
                        ? theme.colorScheme.primary
                        : theme.colorScheme.primary
                            .withOpacity(isDark ? 0.14 : 0.08),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    _label(_seasons[index]),
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      color: selected
                          ? theme.colorScheme.onPrimary
                          : theme.colorScheme.onSurface,
                    ),
                  ),
                ),
              ),
            );
          }),
        ],
      ]),
    );
  }

  Widget _buildEpisodeGrid(List<Map<String, dynamic>> episodes) =>
      GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: episodes.length,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount:
                (int.tryParse('${widget.props['episodeColumns'] ?? 4}') ?? 4)
                    .clamp(3, 8)
                    .toInt(),
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            childAspectRatio: 1.35),
        itemBuilder: (_, index) => _episodeButton(episodes[index], index),
      );

  Widget _buildEpisodeList(List<Map<String, dynamic>> episodes) =>
      Column(children: [
        for (var i = 0; i < episodes.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _episodeButton(episodes[i], i),
          )
      ]);

  Widget _episodeButton(Map<String, dynamic> episode, int index) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final active = _episodeId == _id(episode, index);
    return Material(
      color: active
          ? theme.colorScheme.primary.withOpacity(isDark ? 0.18 : 0.08)
          : theme.colorScheme.surface,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () {
          setState(() => _episodeId = _id(episode, index));
          widget.onEpisodeTap(episode, index);
        },
        child: Container(
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: active
                  ? theme.colorScheme.primary
                  : theme.dividerColor.withOpacity(isDark ? 0.28 : 0.55),
              width: active ? 1.5 : 0.8,
            ),
          ),
          child: Text(
            _label(episode),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              color: active
                  ? theme.colorScheme.primary
                  : theme.colorScheme.onSurface,
            ),
          ),
        ),
      ),
    );
  }

  void _changeSeason(String? value) {
    final selection = _selection(value, _episodeId);
    _seasonId = _optionalText(selection.seasonId);
    _episodeId = _optionalText(selection.episodeId);
  }

  ({String seasonId, String episodeId}) _selection(
          dynamic season, dynamic episode) =>
      reconcileMediaSeasonSelection(
        _seasons,
        season,
        episode,
        preserveEpisodeById: widget.props['preserveEpisodeById'] != false,
      );

  List<Map<String, dynamic>> _records(dynamic value) =>
      uniqueMediaRecordsByStableId(value);
  String _id(Map<String, dynamic> item, [int fallbackIndex = 0]) =>
      stableMediaRecordId(item, fallbackIndex);
  String _label(Map<String, dynamic> item) =>
      '${item['title'] ?? item['name'] ?? item['label'] ?? _id(item)}';
  String? _optionalText(dynamic value) {
    final text = '$value'.trim();
    return value == null || text.isEmpty ? null : text;
  }
}
