import 'package:flutter/material.dart';

import '../../components/tv_focusable_card.dart';
import '../../components/hiker_rich_text.dart';
import 'player_live_channel_queue_helper.dart';

class PlayerLiveChannelList extends StatefulWidget {
  final List<dynamic> episodes;
  final int currentEpIndex;
  final FocusNode activeFocusNode;
  final FocusNode firstFocusNode;
  final ValueChanged<int> onSelectEpisode;

  const PlayerLiveChannelList({
    super.key,
    required this.episodes,
    required this.currentEpIndex,
    required this.activeFocusNode,
    required this.firstFocusNode,
    required this.onSelectEpisode,
  });

  @override
  State<PlayerLiveChannelList> createState() => _PlayerLiveChannelListState();
}

class _PlayerLiveChannelListState extends State<PlayerLiveChannelList> {
  final TextEditingController _search = TextEditingController();
  String _group = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  String _titleAt(int index) {
    final episode = widget.episodes[index];
    final title = episode is Map ? '${episode['title'] ?? ''}' : '$episode';
    final plain = HikerRichText.getPlainText(title).trim();
    return plain.isEmpty ? '频道 ${index + 1}' : plain;
  }

  @override
  Widget build(BuildContext context) {
    final groups = PlayerLiveChannelQueueHelper.groupsFor(widget.episodes);
    final indices = PlayerLiveChannelQueueHelper.visibleIndices(widget.episodes, _search.text, _group);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            style: const TextStyle(color: Colors.white, fontSize: 13),
            decoration: InputDecoration(
              hintText: '搜索频道',
              hintStyle: const TextStyle(color: Colors.white54, fontSize: 13),
              prefixIcon: const Icon(Icons.search_rounded, color: Colors.white70, size: 19),
              isDense: true,
              filled: true,
              fillColor: Colors.white10,
              contentPadding: const EdgeInsets.symmetric(vertical: 10),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
            ),
          ),
        ),
        if (groups.isNotEmpty)
          SizedBox(
            height: 42,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (final group in ['', ...groups])
                  Padding(
                    padding: const EdgeInsets.only(right: 6, top: 6),
                    child: ChoiceChip(
                      label: Text(group.isEmpty ? '全部' : group),
                      selected: _group == group,
                      onSelected: (_) => setState(() => _group = group),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
              ],
            ),
          ),
        const SizedBox(height: 6),
        Expanded(
          child: indices.isEmpty
              ? const Center(child: Text('未找到匹配频道', style: TextStyle(color: Colors.white54)))
              : ListView.separated(
                  itemCount: indices.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 6),
                  itemBuilder: (_, index) {
                    final realIndex = indices[index];
                    final isPlaying = realIndex == widget.currentEpIndex;
                    return _LiveChannelRow(
                      key: ValueKey('drawer-live-channel-$realIndex'),
                      title: _titleAt(realIndex),
                      group: PlayerLiveChannelQueueHelper.groupFor(widget.episodes[realIndex]),
                      isPlaying: isPlaying,
                      autoFocus: isPlaying || index == 0,
                      focusNode: isPlaying ? widget.activeFocusNode : (index == 0 ? widget.firstFocusNode : null),
                      onTap: () => widget.onSelectEpisode(realIndex),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _LiveChannelRow extends StatelessWidget {
  final String title;
  final String group;
  final bool isPlaying;
  final bool autoFocus;
  final FocusNode? focusNode;
  final VoidCallback onTap;

  const _LiveChannelRow({
    super.key,
    required this.title,
    required this.group,
    required this.isPlaying,
    required this.autoFocus,
    this.focusNode,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    return TvFocusable(
      focusNode: focusNode,
      autoFocus: autoFocus,
      borderRadius: BorderRadius.circular(10),
      scaleMultiplier: 1.02,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
        decoration: BoxDecoration(
          color: isPlaying ? primary.withOpacity(0.18) : Colors.white.withOpacity(0.06),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: isPlaying ? primary : Colors.white12),
        ),
        child: Row(
          children: [
            Icon(isPlaying ? Icons.graphic_eq_rounded : Icons.live_tv_rounded, size: 20, color: isPlaying ? primary : Colors.white60),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: isPlaying ? FontWeight.w700 : FontWeight.w500)),
                  if (group.isNotEmpty) Text(group, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white54, fontSize: 10.5)),
                ],
              ),
            ),
            if (isPlaying)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(color: primary.withOpacity(0.22), borderRadius: BorderRadius.circular(20)),
                child: Text('正在播放', style: TextStyle(color: primary, fontSize: 10, fontWeight: FontWeight.w600)),
              )
            else
              const Icon(Icons.play_arrow_rounded, size: 18, color: Colors.white38),
          ],
        ),
      ),
    );
  }
}
