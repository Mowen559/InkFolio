part of 'native_workshop_tile.dart';

class _NativeCarouselRow extends StatefulWidget {
  final Map<String, dynamic> spec;
  final void Function(String url, String title)? onOpenUrl;

  const _NativeCarouselRow({required this.spec, this.onOpenUrl});

  @override
  State<_NativeCarouselRow> createState() => _NativeCarouselRowState();
}

class _NativeCarouselRowState extends State<_NativeCarouselRow>
    with WidgetsBindingObserver {
  PageController? _controller;
  Timer? _timer;
  int _index = 0;
  bool _appResumed = true;
  bool _tickerEnabled = true;

  String get _style {
    final s = widget.spec['style']?.toString() ?? 'cards';
    return (s == 'banner' || s == 'overlay') ? s : 'cards';
  }

  bool get _portrait => widget.spec['portrait'] == true;

  double get _height {
    final h = widget.spec['height'];
    if (h is num && h > 0) return h.toDouble();
    if (_style == 'banner') return 80;
    if (_style == 'overlay') return 200;
    return 230;
  }

  double get _inset {
    final v = widget.spec['inset'];
    if (v is num && v >= 0) return v.toDouble().clamp(0.0, 24.0);
    return 8;
  }

  List<Map<String, dynamic>> get _items {
    final raw = widget.spec['items'];
    if (raw is! List) return const [];
    final out = <Map<String, dynamic>>[];
    for (final e in raw) {
      if (e is Map) {
        final m = Map<String, dynamic>.from(e);
        if ((m['id']?.toString() ?? '').isNotEmpty) out.add(m);
      }
    }
    return out;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ensureController();
    _ensureAutoplay();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final enabled = TickerMode.of(context);
    if (_tickerEnabled != enabled) {
      _tickerEnabled = enabled;
      _ensureAutoplay();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (_appResumed != resumed) {
      _appResumed = resumed;
      _ensureAutoplay();
    }
  }

  @override
  void didUpdateWidget(covariant _NativeCarouselRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    _ensureController();
    if (_style == 'cards') {
      _timer?.cancel();
      _timer = null;
    } else {
      _ensureAutoplay();
    }
  }

  void _ensureController() {
    if (_style != 'cards' && _controller == null) {
      _controller = PageController();
    }
  }

  void _ensureAutoplay() {
    final list = _items;
    final should = _style != 'cards' &&
        list.length > 1 &&
        widget.spec['autoplay'] != false &&
        _appResumed &&
        _tickerEnabled;
    if (!should) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    if (_timer != null && _timer!.isActive) return;
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (!mounted || !_appResumed || !_tickerEnabled) return;
      final items = _items;
      final controller = _controller;
      if (items.length < 2 || controller == null || !controller.hasClients) return;
      final current = _index.clamp(0, items.length - 1);
      if (widget.spec['noLoop'] == true && current >= items.length - 1) return;
      final next = (current + 1) % items.length;
      controller.animateToPage(
        next,
        duration: const Duration(milliseconds: 380),
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _controller?.dispose();
    super.dispose();
  }

  String _pic(Map<String, dynamic> entry) =>
      NativeWorkshopTile._formatImageUrl(entry['pic']?.toString() ?? '', widget.spec['imageHeaders']);

  double _score(Map<String, dynamic> entry) {
    final v = entry['score'];
    if (v is num) return v.toDouble();
    return double.tryParse(v?.toString() ?? '') ?? 0.0;
  }

  void _open(Map<String, dynamic> entry) {
    final url = entry['url']?.toString().trim() ?? '';
    if (url.isEmpty || url == 'hiker://empty') return;
    widget.onOpenUrl?.call(url, entry['title']?.toString() ?? '');
  }

  Widget _scoreBadge(double score) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: Colors.black.withAlpha(140),
          borderRadius: BorderRadius.circular(5),
        ),
        child: Text(
          score.toStringAsFixed(1),
          style: const TextStyle(color: Color(0xFFFFD16A), fontSize: 11, fontWeight: FontWeight.w700),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final items = _items;
    if (items.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    if (_style == 'cards') {
      return _buildCards(context, theme, items);
    }
    return _buildPager(context, theme, items);
  }

  Widget _buildPager(BuildContext context, ThemeData theme, List<Map<String, dynamic>> items) {
    final isBanner = _style == 'banner';
    final showOverlayText = _style == 'overlay' || isBanner;
    final inset = _inset;
    final height = _height;
    final controller = _controller ??= PageController();
    final safeIndex = _index.clamp(0, items.length - 1);
    final pager = SizedBox(
      height: height,
      child: PageView.builder(
        controller: controller,
        itemCount: items.length,
        onPageChanged: (i) {
          if (mounted) setState(() => _index = i);
        },
        itemBuilder: (ctx, i) {
          final entry = items[i];
          final pic = _pic(entry);
          final title = entry['title']?.toString().trim() ?? '';
          final blurb = entry['blurb']?.toString().trim() ?? '';
          final score = _score(entry);
          final image = pic.isNotEmpty
              ? HikerImage(
                  imageUrl: pic,
                  width: (MediaQuery.sizeOf(context).width.isFinite
                      ? MediaQuery.sizeOf(context).width
                      : 360.0),
                  height: height.isFinite ? height : 200.0,
                  fit: BoxFit.cover,
                )
              : Container(color: theme.colorScheme.surfaceContainerHigh);
          return Padding(
            padding: EdgeInsets.symmetric(horizontal: inset),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _open(entry),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(isBanner ? 10 : 14),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    image,
                    if (showOverlayText && (title.isNotEmpty || (blurb.isNotEmpty && !isBanner))) ...[
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Colors.transparent, Colors.black.withAlpha(160)],
                            stops: const [0.42, 1.0],
                          ),
                        ),
                      ),
                      Positioned(
                        left: 14,
                        right: 14,
                        bottom: isBanner ? 8 : 14,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (title.isNotEmpty)
                              Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: isBanner ? 13 : 16,
                                  fontWeight: FontWeight.w700,
                                  shadows: const [Shadow(color: Colors.black54, blurRadius: 4)],
                                ),
                              ),
                            if (!isBanner && blurb.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                blurb,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white.withAlpha(215),
                                  fontSize: 12,
                                  height: 1.3,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                    if (score > 0) Positioned(top: 8, right: inset + 8, child: _scoreBadge(score)),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
    if (items.length < 2) return pager;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        pager,
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (int i = 0; i < items.length && i < 12; i++)
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                margin: const EdgeInsets.symmetric(horizontal: 3),
                width: i == safeIndex ? 14 : 6,
                height: 6,
                decoration: BoxDecoration(
                  color: i == safeIndex
                      ? theme.colorScheme.primary
                      : theme.colorScheme.outlineVariant.withAlpha(150),
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildCards(BuildContext context, ThemeData theme, List<Map<String, dynamic>> items) {
    final height = _height;
    final screenW = MediaQuery.sizeOf(context).width;
    final aspect = widget.spec['cardAspect'];
    final portraitPad = widget.spec['portraitPad'];
    double cardW;
    if (portraitPad is num && portraitPad > 0 && portraitPad < 1) {
      cardW = screenW * portraitPad.toDouble();
    } else if (aspect is num && aspect > 0) {
      cardW = height * aspect.toDouble();
    } else if (_portrait) {
      cardW = height * 0.66;
    } else {
      cardW = (screenW * 0.38).clamp(120.0, 170.0);
    }
    final inset = _inset;
    final imageH = (height - 44).clamp(48.0, height);
    return SizedBox(
      height: height,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: inset),
        itemCount: items.length,
        separatorBuilder: (_, __) => const SizedBox(width: 10),
        itemBuilder: (ctx, i) {
          final entry = items[i];
          final pic = _pic(entry);
          final title = entry['title']?.toString().trim() ?? '';
          final score = _score(entry);
          return SizedBox(
            width: cardW,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _open(entry),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Stack(
                      children: [
                        pic.isNotEmpty
                            ? HikerImage(
                                imageUrl: pic,
                                width: cardW,
                                height: imageH,
                                fit: BoxFit.cover,
                              )
                            : Container(
                                width: cardW,
                                height: imageH,
                                color: theme.colorScheme.surfaceContainerHigh,
                              ),
                        if (score > 0)
                          Positioned(top: 6, right: 6, child: _scoreBadge(score)),
                      ],
                    ),
                  ),
                  const SizedBox(height: 4),
                  if (title.isNotEmpty)
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 12,
                          height: 1.25,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

