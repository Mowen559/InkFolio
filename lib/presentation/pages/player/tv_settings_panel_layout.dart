part of 'tv_settings_panel.dart';

extension _TvSettingsPanelLayout on _TvSettingsPanelState {
  Widget _option(int index) {
    final entry = _entries[index], colors = Theme.of(context).colorScheme;
    return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: TvFocusable(
            focusNode: _node(entry.id),
            canRequestFocus: entry.enabled,
            scaleMultiplier: 1,
            onCustomKeyEvent: (_, event) => _rowKey(index, event),
            onTap:
                !entry.enabled ? null : () => _apply(entry.onActivate ?? () {}),
            builder: (_, focused) => Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                    color: focused
                        ? colors.primaryContainer
                        : colors.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(10)),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Row(children: [
                        Expanded(
                            child: Text(entry.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: 18,
                                    color: focused
                                        ? colors.onPrimaryContainer
                                        : colors.onSurface))),
                        if (entry.value != null) ...[
                          const SizedBox(width: 10),
                          Flexible(
                              child: Text(entry.value!(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontSize: 16, color: colors.primary)))
                        ],
                        if (entry.isSelected?.call() ?? false)
                          Icon(Icons.check_circle,
                              color: colors.primary, size: 22),
                      ]),
                      if (entry.hint.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(entry.hint,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 14, color: colors.onSurfaceVariant))
                      ],
                    ]))));
  }

  Widget _buildPanel(BuildContext context) {
    final size = MediaQuery.sizeOf(context),
        colors = Theme.of(context).colorScheme;
    final width = DeepBreakpoints.isCompactWidth(size.width)
        ? size.width
        : math.min(760.0, size.width * .78);
    return Align(
        alignment: Alignment.centerRight,
        child: SizedBox(
            width: width,
            height: size.height,
            child: Material(
                color: colors.surface,
                elevation: 20,
                child: SafeArea(
                    child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: TvNavigationScope(
                            scopeNode: _scope,
                            onBack: () => Navigator.of(context).pop(),
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(widget.title,
                                      style: const TextStyle(
                                          fontSize: 26,
                                          fontWeight: FontWeight.w600)),
                                  const SizedBox(height: 20),
                                  Expanded(
                                      child: Row(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: [
                                        SizedBox(
                                            width: width < 520 ? 112 : 180,
                                            child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.stretch,
                                                children: [
                                                  Expanded(
                                                      child:
                                                          SingleChildScrollView(
                                                              child: Column(
                                                                  crossAxisAlignment:
                                                                      CrossAxisAlignment
                                                                          .stretch,
                                                                  children: [
                                                        for (var i = 0;
                                                            i <
                                                                widget.groups
                                                                    .length;
                                                            i++)
                                                          Padding(
                                                              padding:
                                                                  const EdgeInsets
                                                                      .all(6),
                                                              child:
                                                                  TvFocusable(
                                                                      focusNode:
                                                                          _node(
                                                                              'settings-category-$i'),
                                                                      scaleMultiplier:
                                                                          1,
                                                                      onCustomKeyEvent: (_,
                                                                              event) =>
                                                                          _categoryKey(
                                                                              i,
                                                                              event),
                                                                      onTap:
                                                                          () {
                                                                        _selectCategory(
                                                                            i);
                                                                        _enterOptions();
                                                                      },
                                                                      child: Padding(
                                                                          padding: const EdgeInsets.symmetric(
                                                                              vertical:
                                                                                  14,
                                                                              horizontal:
                                                                                  10),
                                                                          child: Text(
                                                                              widget.groups[i].title,
                                                                              maxLines: 2,
                                                                              style: TextStyle(fontSize: 18, color: i == _category ? colors.primary : colors.onSurface)))))
                                                      ]))),
                                                  TvFocusable(
                                                      focusNode: _close,
                                                      scaleMultiplier: 1,
                                                      onCustomKeyEvent:
                                                          (_, event) =>
                                                              _categoryKey(
                                                                  widget.groups
                                                                      .length,
                                                                  event),
                                                      onTap: () =>
                                                          Navigator.of(context)
                                                              .pop(),
                                                      child: const Padding(
                                                          padding:
                                                              EdgeInsets.all(
                                                                  12),
                                                          child: Text('关闭设置',
                                                              style: TextStyle(
                                                                  fontSize:
                                                                      16)))),
                                                ])),
                                        const SizedBox(width: 16),
                                        const VerticalDivider(width: 1),
                                        const SizedBox(width: 12),
                                        Expanded(
                                            child: ListView.builder(
                                                controller: _scroll,
                                                itemExtent: _rowExtent,
                                                itemCount: _entries.length,
                                                itemBuilder: (_, i) =>
                                                    _option(i))),
                                      ])),
                                  if (_error != null)
                                    Padding(
                                        padding: const EdgeInsets.only(top: 10),
                                        child: Text(_error!,
                                            style: TextStyle(
                                                color: colors.error))),
                                  const SizedBox(height: 16),
                                  const Text('↑ ↓ 切换项目　← → 选择或调节　返回键退出',
                                      style: TextStyle(fontSize: 13)),
                                ])))))));
  }
}
