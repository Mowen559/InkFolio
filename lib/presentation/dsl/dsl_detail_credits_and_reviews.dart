import 'package:flutter/material.dart';
import '../../core/toolkits/detail_credits_and_reviews_helper.dart';
import '../components/hiker_image.dart';
import '../components/tv_focusable_card.dart';
import 'dsl_editorial_theme_scope.dart';

/// 详情页上下文作用域：向深层组件（如 `DslEpisodeMatrixCard`）透传详情横版剧照、封面与 Referer 兜底
class DslDetailContextScope extends InheritedWidget {
  final String backdrop;
  final String cover;
  final String referer;

  const DslDetailContextScope({
    super.key,
    required this.backdrop,
    required this.cover,
    required this.referer,
    required super.child,
  });

  factory DslDetailContextScope.fromState({
    required Map<String, dynamic> state,
    required Map<String, dynamic> route,
    required Widget child,
  }) {
    final detail = state['detail'] is Map ? state['detail'] as Map : const {};
    String pick(String k) {
      final a = '${detail[k] ?? ''}'.trim();
      return a.isNotEmpty ? a : '${route[k] ?? ''}'.trim();
    }

    return DslDetailContextScope(
      backdrop: pick('backdrop'),
      cover: pick('cover'),
      referer: pick('referer'),
      child: child,
    );
  }

  static DslDetailContextScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DslDetailContextScope>();

  @override
  bool updateShouldNotify(covariant DslDetailContextScope oldWidget) =>
      backdrop != oldWidget.backdrop || cover != oldWidget.cover || referer != oldWidget.referer;
}

/// 详情页演职员头像栏与外部影评参考区块（TMDB + Bangumi + 源站字段兜底）
class DslDetailCreditsAndReviews extends StatelessWidget {
  final Map<String, dynamic> detail;

  const DslDetailCreditsAndReviews({super.key, required this.detail});

  List<Map<String, dynamic>> _resolveCastList() {
    final raw = detail['castList'];
    if (raw is List && raw.isNotEmpty) {
      return raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    }
    return DetailCreditsAndReviewsHelper.parseSourceCastFallback(detail);
  }

  List<Map<String, dynamic>> _resolveReviews() {
    final raw = detail['reviews'];
    if (raw is List && raw.isNotEmpty) {
      return raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    }
    return const [];
  }

  List<String> _resolveBgmTags() {
    final raw = detail['bgmTags'];
    if (raw is List && raw.isNotEmpty) {
      return raw.map((e) => '$e'.trim()).where((s) => s.isNotEmpty).take(6).toList();
    }
    return const [];
  }

  @override
  Widget build(BuildContext context) {
    final castList = _resolveCastList();
    final reviews = _resolveReviews();
    final bgmTags = _resolveBgmTags();
    final bgmScore = '${detail['bgmScore'] ?? ''}'.trim();
    if (castList.isEmpty && reviews.isEmpty && bgmTags.isEmpty) {
      return const SizedBox.shrink();
    }

    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = theme.colorScheme.primary;

    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
        if (castList.isNotEmpty) ...[
          _SectionTitle(
            icon: Icons.groups_rounded,
            title: '演职员',
            badge: '${castList.length} 位',
            accent: accent,
            isDark: isDark,
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 112,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: castList.length,
              separatorBuilder: (_, __) => const SizedBox(width: 10),
              itemBuilder: (_, idx) => _CastAvatarCard(
                item: castList[idx],
                accent: accent,
                isDark: isDark,
              ),
            ),
          ),
        ],
        if (reviews.isNotEmpty || bgmTags.isNotEmpty) ...[
          if (castList.isNotEmpty) const SizedBox(height: 20),
          _SectionTitle(
            icon: Icons.forum_outlined,
            title: '影评参考',
            badge: reviews.isNotEmpty
                ? '${reviews.length} 条 · ${reviews.first['source'] ?? 'TMDB'}'
                : (bgmScore.isNotEmpty ? 'Bangumi ★ $bgmScore' : 'Bangumi'),
            accent: accent,
            isDark: isDark,
          ),
          if (bgmTags.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final tag in bgmTags)
                  DslGlassSurface(
                    borderRadius: BorderRadius.circular(999),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    tintColor: accent.withOpacity(isDark ? 0.14 : 0.08),
                    borderColor: accent.withOpacity(0.24),
                    boxShadow: const [],
                    child: Text(tag, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: accent)),
                  ),
              ],
            ),
          ],
          if (reviews.isNotEmpty) ...[
            const SizedBox(height: 12),
            for (var i = 0; i < reviews.length; i++) ...[
              _ReviewItemCard(review: reviews[i], accent: accent, isDark: isDark),
              if (i != reviews.length - 1) const SizedBox(height: 10),
            ],
          ],
        ],
      ],
    ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  final IconData icon;
  final String title;
  final String badge;
  final Color accent;
  final bool isDark;

  const _SectionTitle({
    required this.icon,
    required this.title,
    required this.badge,
    required this.accent,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            gradient: LinearGradient(colors: [accent, accent.withOpacity(0.72)]),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, size: 16, color: Colors.white),
        ),
        const SizedBox(width: 8),
        Text(title, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: theme.colorScheme.onSurface)),
        const SizedBox(width: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
          decoration: BoxDecoration(
            color: accent.withOpacity(isDark ? 0.18 : 0.10),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(badge, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: accent)),
        ),
      ],
    );
  }
}

class _CastAvatarCard extends StatelessWidget {
  final Map<String, dynamic> item;
  final Color accent;
  final bool isDark;

  const _CastAvatarCard({
    required this.item,
    required this.accent,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = '${item['name'] ?? ''}'.trim();
    final charRole = '${item['character'] ?? ''}'.trim();
    final avatar = '${item['avatar'] ?? ''}'.trim();
    final initial = name.isNotEmpty ? name.characters.first.toUpperCase() : '?';

    return TvFocusable(
      scaleMultiplier: 1.03,
      borderRadius: BorderRadius.circular(14),
      onTap: () {},
      builder: (_, focused) => SizedBox(
        width: 82,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: accent.withOpacity(isDark ? 0.20 : 0.12),
                border: Border.all(
                  color: focused
                      ? accent
                      : (isDark ? Colors.white.withOpacity(0.16) : Colors.black.withOpacity(0.08)),
                  width: focused ? 1.8 : 1.0,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: avatar.isNotEmpty
                  ? HikerImage(
                      imageUrl: avatar,
                      fit: BoxFit.cover,
                      errorWidget: Center(
                        child: Text(initial, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: accent)),
                      ),
                    )
                  : Center(
                      child: Text(initial, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: accent)),
                    ),
            ),
            const SizedBox(height: 6),
            Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: theme.colorScheme.onSurface),
            ),
            if (charRole.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                charRole,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 10.5, color: theme.hintColor),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ReviewItemCard extends StatefulWidget {
  final Map<String, dynamic> review;
  final Color accent;
  final bool isDark;

  const _ReviewItemCard({
    required this.review,
    required this.accent,
    required this.isDark,
  });

  @override
  State<_ReviewItemCard> createState() => _ReviewItemCardState();
}

class _ReviewItemCardState extends State<_ReviewItemCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final author = '${widget.review['author'] ?? '匿名影迷'}'.trim();
    final avatar = '${widget.review['avatar'] ?? ''}'.trim();
    final rating = '${widget.review['rating'] ?? ''}'.trim();
    final date = '${widget.review['createdAt'] ?? ''}'.trim();
    final content = '${widget.review['content'] ?? ''}'.trim();
    final initial = author.isNotEmpty ? author.characters.first.toUpperCase() : '?';
    final canExpand = content.length > 140;

    return DslGlassSurface(
      borderRadius: BorderRadius.circular(16),
      padding: const EdgeInsets.all(14),
      boxShadow: const [],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: widget.accent.withOpacity(widget.isDark ? 0.22 : 0.12),
                ),
                clipBehavior: Clip.antiAlias,
                child: avatar.isNotEmpty
                    ? HikerImage(
                        imageUrl: avatar,
                        fit: BoxFit.cover,
                        errorWidget: Center(
                          child: Text(initial, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: widget.accent)),
                        ),
                      )
                    : Center(
                        child: Text(initial, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: widget.accent)),
                      ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  author,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: theme.colorScheme.onSurface),
                ),
              ),
              if (rating.isNotEmpty) ...[
                Icon(Icons.star_rounded, size: 14, color: Colors.amber.shade600),
                const SizedBox(width: 2),
                Text(rating, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: theme.colorScheme.onSurface)),
                const SizedBox(width: 8),
              ],
              if (date.isNotEmpty) Text(date, style: TextStyle(fontSize: 11, color: theme.hintColor)),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            content,
            maxLines: _expanded ? null : 3,
            overflow: _expanded ? TextOverflow.visible : TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12.5, height: 1.5, color: theme.colorScheme.onSurface.withOpacity(0.84)),
          ),
          if (canExpand) ...[
            const SizedBox(height: 6),
            GestureDetector(
              onTap: () => setState(() => _expanded = !_expanded),
              child: Text(
                _expanded ? '收起' : '展开全文',
                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: widget.accent),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
