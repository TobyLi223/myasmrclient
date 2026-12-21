import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';

import '../../domain/card_tag_category.dart';
import '../../data/remote/asmr_one_repository.dart';
import '../../domain/source_work.dart';
import '../../domain/work_card_metadata.dart';
import '../../widgets/cached_cover_image.dart';
import '../account/asmr_one_account_controller.dart';
import '../settings/app_settings_scope.dart';

/// Cold-recorded cover geometry used by the home masonry feed.
///
/// This remains independent from the placeholder artwork dimensions.
const double homeFeedCoverAspectRatio = 1.3;

Color priceTagColor(int price, ColorScheme colors) {
  final value = price.clamp(0, 1900).toDouble() / 1900;
  const stops = <double>[0, 0.5, 1];
  const palette = <Color>[
    Color(0xFF5C81B0),
    Color(0xFFA6747F),
    Color(0xFF756C82),
  ];
  for (var index = 0; index < stops.length - 1; index++) {
    if (value <= stops[index + 1]) {
      final local = (value - stops[index]) / (stops[index + 1] - stops[index]);
      return Color.lerp(palette[index], palette[index + 1], local)!;
    }
  }
  return palette.last;
}

Color priceTagTextColor(int price, ColorScheme colors) =>
    _contrastingTextColor(priceTagColor(price, colors), colors);

Color _contrastingTextColor(Color background, ColorScheme colors) {
  double contrast(Color foreground) {
    final foregroundLuminance = foreground.computeLuminance();
    final backgroundLuminance = background.computeLuminance();
    final lighter = math.max(foregroundLuminance, backgroundLuminance);
    final darker = math.min(foregroundLuminance, backgroundLuminance);
    return (lighter + 0.05) / (darker + 0.05);
  }

  final candidates = [colors.onSurface, Colors.black, Colors.white];
  return candidates.reduce(
    (best, candidate) =>
        contrast(candidate) > contrast(best) ? candidate : best,
  );
}

Color ratingTagColor(double rating, ColorScheme colors) {
  final eased = _ratingColorT(rating);
  return Color.lerp(
    colors.surfaceContainerHighest,
    const Color(0xFFD7A928),
    eased,
  )!;
}

Color ratingStarColor(double rating) {
  const blueGreyOverlay = Color(0xBFD9E2EC);
  return Color.lerp(
    blueGreyOverlay,
    const Color(0xFFFFD54F),
    _ratingColorT(rating),
  )!;
}

double _ratingColorT(double rating) {
  final normalized = (rating.clamp(0, 5) / 5).toDouble();
  final centered = ((normalized - 0.95) * 12).clamp(-12.0, 1.0);
  return 1 / (1 + math.exp(-centered));
}

Future<AsmrOnePlaylist> refreshDefaultCloudPlaylist(
  AsmrOneAccountController controller,
  String playlistId,
) async {
  if (!controller.isLoggedIn) throw StateError('请先登录 ASMR.ONE 账户');
  if (controller.isLoadingCloudPlaylists) {
    throw StateError('ASMR.ONE 歌单列表正在刷新，请稍后重试');
  }
  try {
    await controller.loadCloudPlaylists();
  } catch (_) {
    throw StateError('无法确认默认云端歌单是否可用，请刷新歌单列表后重试');
  }
  if (controller.cloudPlaylistError != null) {
    throw StateError('无法确认默认云端歌单是否可用，请刷新歌单列表后重试');
  }
  final matches = controller.cloudPlaylists.where(
    (playlist) => playlist.id == playlistId,
  );
  if (matches.isEmpty) {
    throw StateError('默认云端歌单不可用，请在设置中重新选择');
  }
  final playlist = matches.first;
  if (!controller.canAddWorksToCloudPlaylist(playlist)) {
    throw StateError('当前账户无法修改此云端歌单');
  }
  return playlist;
}

/// Keeps phone catalogs in two compact columns even if a tablet-sized card
/// width was saved in settings.
int workCardColumnCount(double availableWidth, int minimumCardWidth) {
  if (availableWidth >= 320 && availableWidth <= 600) return 2;
  const gap = 10.0;
  return ((availableWidth + gap) / (minimumCardWidth + gap))
      .floor()
      .clamp(1, 6)
      .toInt();
}

/// Uses masonry for the home feed and equal-height rows for saved collections.
class WorkCardGridSliver extends StatelessWidget {
  const WorkCardGridSliver({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.columnCount = 2,
    this.spacing = 10,
    this.masonry = false,
  });

  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final int columnCount;
  final double spacing;
  final bool masonry;

  @override
  Widget build(BuildContext context) {
    final columns = columnCount.clamp(1, 6).toInt();
    if (masonry) {
      return SliverMasonryGrid.count(
        crossAxisCount: columns,
        mainAxisSpacing: spacing,
        crossAxisSpacing: spacing,
        childCount: itemCount,
        itemBuilder: itemBuilder,
      );
    }
    final rowCount = (itemCount + columns - 1) ~/ columns;
    return SliverList(
      delegate: SliverChildBuilderDelegate((context, rowIndex) {
        final firstIndex = rowIndex * columns;
        return Padding(
          padding: EdgeInsets.only(
            bottom: rowIndex == rowCount - 1 ? 0 : spacing,
          ),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var column = 0; column < columns; column++) ...[
                  if (column > 0) SizedBox(width: spacing),
                  Expanded(
                    child: firstIndex + column < itemCount
                        ? itemBuilder(context, firstIndex + column)
                        : const SizedBox.shrink(),
                  ),
                ],
              ],
            ),
          ),
        );
      }, childCount: rowCount),
    );
  }
}

class WorkCard extends StatelessWidget {
  const WorkCard({
    super.key,
    required this.work,
    required this.onTap,
    this.account,
    this.onTagTap,
    this.orderedCategories = CardTagCategory.defaults,
    this.categoryColorKeys = const {},
    this.valueColorKeys = const {},
    this.colorCardsByAge = false,
    this.expandContent = false,
    this.homeFeedStyle = false,
    this.visibleCategories = const {
      CardTagCategory.tags,
      CardTagCategory.classification,
      CardTagCategory.subtitle,
      CardTagCategory.age,
      CardTagCategory.releaseDate,
      CardTagCategory.multilingual,
      CardTagCategory.duration,
      CardTagCategory.circle,
      CardTagCategory.voiceActors,
      CardTagCategory.price,
      CardTagCategory.downloads,
      CardTagCategory.averageRating,
      CardTagCategory.reviewCount,
      CardTagCategory.userRating,
    },
  });

  final SourceWork work;
  final VoidCallback? onTap;
  final AsmrOneAccountController? account;
  final ValueChanged<String>? onTagTap;
  final List<CardTagCategory> orderedCategories;
  final Map<CardTagCategory, String> categoryColorKeys;
  final Map<String, String> valueColorKeys;
  final bool colorCardsByAge;
  final bool expandContent;
  final bool homeFeedStyle;
  final Set<CardTagCategory> visibleCategories;

  @override
  Widget build(BuildContext context) {
    final hasDefaultCloudPlaylist =
        AppSettingsScope.maybeOf(context)?.settings.defaultCloudPlaylistId !=
        null;
    final metadata = WorkCardMetadata.fromSourceWork(work);
    final age = metadata.valueFor(CardTagCategory.age)?.toLowerCase();
    final normalizedAge = age?.replaceAll(RegExp(r'[\s_-]'), '');
    final scheme = Theme.of(context).colorScheme;
    final cardColor = !colorCardsByAge || age == null
        ? null
        : normalizedAge!.contains('全年龄') || normalizedAge.contains('allages')
        ? scheme.tertiaryContainer
        : normalizedAge.contains('成人') ||
              normalizedAge.contains('r15') ||
              normalizedAge.contains('r18') ||
              normalizedAge.contains('15+') ||
              normalizedAge.contains('18+') ||
              normalizedAge.contains('nsfw')
        ? scheme.errorContainer
        : null;
    final categories = orderedCategories
        .where(
          (category) =>
              visibleCategories.contains(category) ||
              (homeFeedStyle && category == CardTagCategory.duration),
        )
        .where((category) => metadata.valueFor(category) != null)
        .where(
          (category) =>
              !homeFeedStyle || category != CardTagCategory.releaseDate,
        )
        .toList();
    if (homeFeedStyle &&
        metadata.valueFor(CardTagCategory.duration) != null &&
        !categories.contains(CardTagCategory.duration)) {
      categories.add(CardTagCategory.duration);
    }

    return Card(
      color: cardColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(homeFeedStyle ? 8 : 14),
      ),
      clipBehavior: Clip.antiAlias,
      margin: EdgeInsets.zero,
      child: InkWell(
        onTap: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _cover(
              context,
              metadata,
              onTap,
              visibleCategories,
              showCloudAction: account != null && hasDefaultCloudPlaylist,
            ),
            _details(
              context,
              metadata,
              categories,
              onTagTap,
              categoryColorKeys,
              valueColorKeys,
              onTap,
            ),
          ],
        ),
      ),
    );
  }

  Widget _cover(
    BuildContext context,
    WorkCardMetadata metadata,
    VoidCallback? onTap,
    Set<CardTagCategory> visibleCategories, {
    required bool showCloudAction,
  }) {
    final stack = Stack(
      fit: StackFit.loose,
      clipBehavior: Clip.none,
      children: [
        CachedCoverImage(
          key: ValueKey('cover-${work.sourceKey}-${work.sourceId}'),
          url: work.coverUrl,
          sourceKey: work.sourceKey,
          fit: BoxFit.cover,
          decodeWidth: 512,
          fallbackAspectRatio: homeFeedStyle ? homeFeedCoverAspectRatio : 1.3,
        ),
        Positioned(top: 7, left: 7, child: _rjBadge(work.rj, onTap)),
        if (showCloudAction)
          Positioned(
            top: 5,
            right: 5,
            child: Material(
              color: Colors.black.withValues(alpha: 0.72),
              borderRadius: BorderRadius.circular(6),
              child: PopupMenuButton<String>(
                tooltip: '默认云端歌单',
                icon: const Icon(Icons.playlist_add, color: Colors.white),
                iconSize: 20,
                padding: EdgeInsets.zero,
                onSelected: (_) => _toggleDefaultCloudPlaylist(context),
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'toggle', child: Text('切换默认云端歌单成员状态')),
                ],
              ),
            ),
          ),
        if (homeFeedStyle ||
            visibleCategories.contains(CardTagCategory.releaseDate))
          ..._releaseDateBadge(metadata, onHomeFeed: homeFeedStyle),
        if (work.sourceKey == 'asmr-one')
          Positioned(
            left: 1,
            bottom: 1,
            child: _sourceDot(
              context,
              label: 'ASMR.ONE',
              color: const Color(0xFF2196F3),
              key: const ValueKey('asmr-one-source-dot'),
            ),
          ),
        if (work.sourceKey == 'eara')
          Positioned(
            left: 1,
            bottom: 1,
            child: _sourceDot(
              context,
              label: 'Eara',
              color: const Color(0xFFC2185B),
              key: const ValueKey('eara-source-dot'),
            ),
          ),
        if (work.sourceKey == 'asmr-one' &&
            metadata.valueFor(CardTagCategory.subtitle) != null)
          Positioned(
            left: work.sourceKey == 'asmr-one' ? 10 : 3,
            bottom: 3,
            child: _coverIconBadge(
              key: const ValueKey('work-card-subtitle-cc'),
              icon: Icons.closed_caption,
              label: '有字幕',
            ),
          ),
        if ((homeFeedStyle ||
                visibleCategories.contains(CardTagCategory.duration)) &&
            metadata.valueFor(CardTagCategory.duration) != null)
          Positioned(
            right: 7,
            bottom:
                homeFeedStyle &&
                    metadata.valueFor(CardTagCategory.releaseDate) != null
                ? 29
                : 7,
            child: _coverDurationBadge(
              metadata.valueFor(CardTagCategory.duration)!,
            ),
          ),
      ],
    );
    return homeFeedStyle ? stack : AspectRatio(aspectRatio: 1.3, child: stack);
  }

  Widget _sourceDot(
    BuildContext context, {
    required String label,
    required Color color,
    required Key key,
  }) => Semantics(
    label: label,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(
          color: Theme.of(context).colorScheme.surface,
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: color.withValues(alpha: 0.72),
            blurRadius: 4,
            spreadRadius: 0.5,
          ),
        ],
      ),
      child: SizedBox.square(key: key, dimension: 5),
    ),
  );

  Future<void> _toggleDefaultCloudPlaylist(BuildContext context) async {
    final controller = account;
    final playlistId = AppSettingsScope.maybeOf(context)
        ?.settings
        .defaultCloudPlaylistId;
    if (controller == null) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      if (playlistId == null) throw StateError('请先选择默认云端歌单');
      await refreshDefaultCloudPlaylist(controller, playlistId);
      late bool wasMember;
      try {
        final memberships = await controller.cloudPlaylistMembershipsFor(
          work.rj,
        );
        wasMember = memberships.contains(playlistId);
        await controller.setCloudPlaylistMembership(
          playlistId: playlistId,
          rj: work.rj,
          isMember: !wasMember,
          currentMembership: wasMember,
        );
      } catch (_) {
        throw StateError('无法更新默认云端歌单，请刷新歌单列表并确认管理权限后重试');
      }
      if (!context.mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text(wasMember ? '已从默认云端歌单移除' : '已加入默认云端歌单')),
      );
    } catch (error) {
      if (!context.mounted) return;
      final message = error is StateError
          ? error.message
          : '默认云端歌单暂不可用，请刷新歌单列表后重试';
      messenger.showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Widget _details(
    BuildContext context,
    WorkCardMetadata metadata,
    List<CardTagCategory> categories,
    ValueChanged<String>? onTagTap,
    Map<CardTagCategory, String> categoryColorKeys,
    Map<String, String> valueColorKeys,
    VoidCallback? onOpen,
  ) => Padding(
    padding: EdgeInsets.fromLTRB(
      homeFeedStyle ? 6 : 8,
      homeFeedStyle ? 5 : 7,
      homeFeedStyle ? 6 : 8,
      homeFeedStyle ? 6 : 8,
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          work.title,
          maxLines: expandContent ? null : 5,
          overflow: expandContent
              ? TextOverflow.visible
              : TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            fontSize: homeFeedStyle ? 13 : null,
            fontWeight: FontWeight.w600,
          ),
        ),
        if (categories.isNotEmpty) ...[
          const SizedBox(height: 4),
          Wrap(
            spacing: 3,
            runSpacing: 3,
            children: [
              for (final category in categories)
                if (category == CardTagCategory.tags)
                  for (final tag in work.tags)
                    _MetadataChip(
                      category: category,
                      value: tag,
                      onTap: onTagTap,
                      colorKey:
                          valueColorKeys[tag] ?? categoryColorKeys[category],
                    )
                else if (category == CardTagCategory.multilingual)
                  _LanguageEditionChips(
                    metadata: metadata,
                    rj: work.rj,
                    onOpen: onOpen,
                    allowWrap: homeFeedStyle,
                    fallbackChip: _MetadataChip(
                      category: category,
                      value: metadata.valueFor(category)!,
                      onTap: onTagTap,
                      colorKey:
                          valueColorKeys[metadata.valueFor(category)!] ??
                          categoryColorKeys[category],
                      allowWrap: homeFeedStyle,
                    ),
                  )
                else if (category == CardTagCategory.duration)
                  const SizedBox.shrink()
                else if (category == CardTagCategory.voiceActors)
                  for (final actor in metadata.voiceActors)
                    _MetadataChip(
                      category: category,
                      value: actor,
                      onTap: onTagTap,
                      colorKey: categoryColorKeys[category],
                      allowWrap: homeFeedStyle,
                    )
                else if (category == CardTagCategory.price)
                  _MetadataChip(
                    category: category,
                    value: metadata.valueFor(category)!,
                    onTap: onTagTap,
                    colorKey:
                        valueColorKeys[metadata.valueFor(category)!] ??
                        categoryColorKeys[category],
                    backgroundOverride:
                        valueColorKeys[metadata.valueFor(category)!] == null &&
                            categoryColorKeys[category] == null
                        ? priceTagColor(
                            int.tryParse(
                                  metadata
                                      .valueFor(category)!
                                      .replaceAll(RegExp(r'[^0-9]'), ''),
                                ) ??
                                0,
                            Theme.of(context).colorScheme,
                          )
                        : null,
                    allowWrap: homeFeedStyle,
                  )
                else if (category == CardTagCategory.averageRating)
                  _RatingChip(
                    value: metadata.valueFor(category)!,
                    rating:
                        double.tryParse(metadata.valueFor(category)!) ??
                        metadata.averageRatingRaw ??
                        0,
                  )
                else
                  _MetadataChip(
                    category: category,
                    value: metadata.valueFor(category)!,
                    onTap: onTagTap,
                    colorKey: categoryColorKeys[category],
                    allowWrap: homeFeedStyle,
                  ),
            ],
          ),
        ],
      ],
    ),
  );

  List<Widget> _releaseDateBadge(
    WorkCardMetadata metadata, {
    required bool onHomeFeed,
  }) {
    final date = metadata.valueFor(CardTagCategory.releaseDate);
    if (date == null || date.isEmpty) {
      return const <Widget>[];
    }
    return <Widget>[
      Positioned(
        left: onHomeFeed ? null : 7,
        right: onHomeFeed ? 7 : null,
        bottom: 7,
        child: _coverBadge(date),
      ),
    ];
  }

  Widget _coverBadge(String text) => _glassBadge(
    child: Text(
      text,
      style: const TextStyle(
        color: Colors.white,
        fontSize: 10,
        fontWeight: FontWeight.w600,
      ),
    ),
  );

  Widget _coverDurationBadge(String text) => _glassBadge(
    key: const ValueKey('work-card-duration-overlay'),
    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.schedule, size: 12, color: Colors.white),
        const SizedBox(width: 2),
        Text(
          text,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 10,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    ),
  );

  Widget _coverIconBadge({
    required Key key,
    required IconData icon,
    required String label,
  }) => Semantics(
    label: label,
    child: _glassBadge(
      key: key,
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
      child: Icon(icon, color: Colors.white, size: 13),
    ),
  );

  Widget _glassBadge({
    Key? key,
    required Widget child,
    EdgeInsetsGeometry padding = const EdgeInsets.symmetric(
      horizontal: 6,
      vertical: 3,
    ),
  }) => ClipRRect(
    key: key,
    borderRadius: BorderRadius.circular(6),
    child: BackdropFilter(
      filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.48),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: Colors.white.withValues(alpha: 0.24)),
        ),
        child: Padding(padding: padding, child: child),
      ),
    ),
  );

  Widget _rjBadge(String rj, VoidCallback? onTap) => Semantics(
    button: true,
    label: '打开 $rj',
    child: ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: Material(
          color: Colors.black.withValues(alpha: 0.48),
          borderRadius: BorderRadius.circular(6),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: const ValueKey('work-card-rj'),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              child: Text(
                rj,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _LanguageEditionChips extends StatefulWidget {
  const _LanguageEditionChips({
    required this.metadata,
    required this.rj,
    required this.onOpen,
    required this.allowWrap,
    required this.fallbackChip,
  });

  final WorkCardMetadata metadata;
  final String rj;
  final VoidCallback? onOpen;
  final bool allowWrap;
  final Widget fallbackChip;

  @override
  State<_LanguageEditionChips> createState() => _LanguageEditionChipsState();
}

class _LanguageEditionChipsState extends State<_LanguageEditionChips> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final editions = widget.metadata.languages;
    final labels = widget.metadata.compactLanguageLabels;
    if (labels.isEmpty) return widget.fallbackChip;
    final colors = Theme.of(context).colorScheme;
    final titles = editions
        .where((edition) => edition.title != null && edition.title!.isNotEmpty)
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        ActionChip(
          key: const ValueKey('language-expander'),
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          backgroundColor: colors.primaryContainer.withValues(alpha: 0.82),
          side: BorderSide.none,
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 0),
          labelPadding: EdgeInsets.zero,
          shape: const StadiumBorder(),
          label: Text(
            labels.join(),
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              fontSize: 11,
              height: 1.05,
              fontWeight: FontWeight.w500,
            ),
          ),
          onPressed: () => setState(() => _expanded = !_expanded),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 180),
          alignment: Alignment.topCenter,
          child: !_expanded
              ? const SizedBox.shrink()
              : Container(
                  key: const ValueKey('language-edition-details'),
                  width: double.infinity,
                  margin: const EdgeInsets.only(top: 3),
                  padding: const EdgeInsets.fromLTRB(8, 5, 4, 2),
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerHighest.withValues(
                      alpha: 0.62,
                    ),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final edition in titles)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SizedBox(
                                width: 26,
                                child: Text(
                                  edition.label,
                                  style: Theme.of(context).textTheme.labelMedium
                                      ?.copyWith(
                                        color: colors.primary,
                                        fontWeight: FontWeight.w700,
                                      ),
                                ),
                              ),
                              Expanded(
                                child: Text(
                                  edition.title!,
                                  maxLines: widget.allowWrap ? null : 4,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ),
                            ],
                          ),
                        ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          key: const ValueKey('work-card-expanded-rj'),
                          onPressed: widget.onOpen,
                          icon: const Icon(Icons.open_in_new, size: 16),
                          label: Text(widget.rj),
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
        ),
      ],
    );
  }
}

class _MetadataChip extends StatelessWidget {
  const _MetadataChip({
    required this.category,
    required this.value,
    required this.onTap,
    required this.colorKey,
    this.allowWrap = false,
    this.backgroundOverride,
  });

  final CardTagCategory category;
  final String value;
  final ValueChanged<String>? onTap;
  final String? colorKey;
  final bool allowWrap;
  final Color? backgroundOverride;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final role = colorKey ?? _defaultColorKey(category);
    final backgroundColor =
        backgroundOverride ??
        switch (role) {
          'primary' => colors.primaryContainer,
          'secondary' => colors.secondaryContainer,
          'tertiary' => colors.tertiaryContainer,
          'error' => colors.errorContainer,
          _ => _roleColor(_defaultColorKey(category), colors),
        };
    final maxChipWidth = math.min(
      280.0,
      MediaQuery.sizeOf(context).width * 0.24,
    );
    final maxLabelWidth = math.max(0.0, maxChipWidth - 14.0);
    final foregroundColor = backgroundOverride == null
        ? _roleForeground(role, category, colors)
        : _contrastingTextColor(backgroundColor, colors);
    final label = ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxLabelWidth),
      child: Text(
        value,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: foregroundColor,
          fontSize: allowWrap ? 10.5 : 12,
          height: 1.05,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
    final chipColor = backgroundOverride == null
        ? backgroundColor.withValues(alpha: 0.82)
        : backgroundColor;
    const chipPadding = EdgeInsets.symmetric(horizontal: 5, vertical: 0);
    final chip = onTap == null
        ? Chip(
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            backgroundColor: chipColor,
            side: BorderSide.none,
            padding: chipPadding,
            labelPadding: EdgeInsets.zero,
            shape: const StadiumBorder(),
            label: label,
          )
        : ActionChip(
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            backgroundColor: chipColor,
            side: BorderSide.none,
            padding: chipPadding,
            labelPadding: EdgeInsets.zero,
            shape: const StadiumBorder(),
            label: label,
            onPressed: () => onTap!(value),
          );
    return GestureDetector(
      onLongPress: () => _showMenu(context),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxChipWidth),
        child: chip,
      ),
    );
  }

  Color _roleForeground(
    String role,
    CardTagCategory category,
    ColorScheme colors,
  ) {
    final effectiveRole = switch (role) {
      'primary' || 'secondary' || 'tertiary' || 'error' => role,
      _ => _defaultColorKey(category),
    };
    return switch (effectiveRole) {
      'primary' => colors.onPrimaryContainer,
      'tertiary' => colors.onTertiaryContainer,
      'error' => colors.onErrorContainer,
      'neutral' => colors.onSurface,
      _ => colors.onSecondaryContainer,
    };
  }

  Color _roleColor(String role, ColorScheme colors) => switch (role) {
    'primary' => colors.primaryContainer,
    'tertiary' => colors.tertiaryContainer,
    'error' => colors.errorContainer,
    'neutral' => colors.surfaceContainerHighest,
    _ => colors.secondaryContainer,
  };

  String _defaultColorKey(CardTagCategory category) => switch (category) {
    CardTagCategory.tags => 'neutral',
    CardTagCategory.subtitle || CardTagCategory.circle => 'tertiary',
    CardTagCategory.age => 'error',
    CardTagCategory.multilingual ||
    CardTagCategory.voiceActors ||
    CardTagCategory.price ||
    CardTagCategory.userRating => 'primary',
    _ => 'secondary',
  };

  Future<void> _showMenu(BuildContext context) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.search),
              title: Text('搜索“$value”'),
              onTap: () => Navigator.pop(context, 'search'),
            ),
            ListTile(
              leading: const Icon(Icons.copy),
              title: const Text('复制内容'),
              onTap: () => Navigator.pop(context, 'copy'),
            ),
          ],
        ),
      ),
    );
    if (!context.mounted) return;
    if (action == 'search') {
      onTap?.call(value);
    } else if (action == 'copy') {
      await Clipboard.setData(ClipboardData(text: value));
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('已复制')));
      }
    }
  }
}

class _RatingChip extends StatelessWidget {
  const _RatingChip({required this.value, required this.rating});

  final String value;
  final double rating;

  @override
  Widget build(BuildContext context) {
    return Chip(
      key: const ValueKey('work-card-average-rating'),
      visualDensity: const VisualDensity(horizontal: -3, vertical: -4),
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      avatar: Icon(Icons.star, size: 15, color: ratingStarColor(rating)),
      avatarBoxConstraints: const BoxConstraints.tightFor(
        width: 16,
        height: 16,
      ),
      label: Text(
        value,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: Colors.white,
          fontSize: 10.5,
          height: 1,
          fontWeight: FontWeight.w700,
        ),
      ),
      labelPadding: EdgeInsets.zero,
      side: BorderSide.none,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      backgroundColor: const Color(0xFF2196F3).withValues(alpha: 0.84),
    );
  }
}
