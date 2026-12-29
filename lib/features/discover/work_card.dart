import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';

import '../../app/developer_log.dart';
import '../../domain/card_tag_category.dart';
import '../../domain/japanese_asmr_entry.dart';
import '../../domain/price_tag_color_scheme.dart';
import '../../data/translation_service.dart';
import '../../domain/translation_provider.dart';
import '../../data/remote/asmr_one_repository.dart';
import '../../domain/source_work.dart';
import '../../domain/work_card_metadata.dart';
import '../../widgets/cached_cover_image.dart';
import '../account/asmr_one_account_controller.dart';
import 'price_tag_palette.dart';
import '../settings/app_settings_scope.dart';
import '../settings/translation_service_scope.dart';

/// Cold-recorded cover geometry used by the home masonry feed.
///
/// This remains independent from the placeholder artwork dimensions.
const double homeFeedCoverAspectRatio = 1.3;
// Dominant red pixel colour in the site's 32px favicon.
const japaneseAsmrSourceTint = Color(0xFF740501);

Color priceTagColor(
  int price,
  ColorScheme colors, {
  PriceTagColorScheme scheme = PriceTagColorScheme.fiveAnchors,
}) => priceTagPaletteFor(price, colors.onSurface, scheme: scheme).background;

Color ageTagColor(String value) {
  final normalized = value.trim().toUpperCase().replaceAll(
    RegExp(r'[\s_-]'),
    '',
  );
  if (normalized.contains('全年龄') || normalized.contains('ALLAGES')) {
    return const Color(0xFF4CAF50);
  }
  if (normalized == 'R15' || normalized == 'R15+') {
    return const Color(0xFF1976D2);
  }
  if (normalized == 'R18G' || normalized == 'R18G+') {
    return const Color(0xFFE67E22);
  }
  if (normalized == 'R18' || normalized == 'R18+') {
    return const Color(0xFFE67E22);
  }
  if (normalized == 'EXTREME') {
    return const Color(0xFFD32F2F);
  }
  return const Color(0xFF1976D2);
}

Color priceTagTextColor(
  int price,
  ColorScheme colors, {
  PriceTagColorScheme scheme = PriceTagColorScheme.fiveAnchors,
}) => priceTagPaletteFor(price, colors.onSurface, scheme: scheme).foreground;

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
    this.cardMetadata,
    this.account,
    this.onTagTap,
    this.onJapaneseTagTap,
    this.onAgeTap,
    this.onEditionTap,
    this.onCoverFileLoaded,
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
  final WorkCardMetadata? cardMetadata;
  final AsmrOneAccountController? account;
  final ValueChanged<String>? onTagTap;
  final ValueChanged<String>? onJapaneseTagTap;
  final ValueChanged<String>? onAgeTap;
  final ValueChanged<String>? onEditionTap;
  final ValueChanged<File>? onCoverFileLoaded;
  final List<CardTagCategory> orderedCategories;
  final Map<CardTagCategory, String> categoryColorKeys;
  final Map<String, String> valueColorKeys;
  final bool colorCardsByAge;
  final bool expandContent;
  final bool homeFeedStyle;
  final Set<CardTagCategory> visibleCategories;

  void _recordFailure(String operation, Object error) {
    final logs = account?.developerLogs;
    if (logs == null) return;
    unawaited(
      logs
          .record(
            '$operation 失败 errorType=${error.runtimeType} rj=${work.rj}',
            level: DeveloperLogLevel.warning,
          )
          .catchError((_) {}),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasDefaultCloudPlaylist =
        AppSettingsScope.maybeOf(context)?.settings.defaultCloudPlaylistId !=
        null;
    final metadata = cardMetadata ?? WorkCardMetadata.fromSourceWork(work);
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
        .where(
          (category) => category == CardTagCategory.multilingual
              ? metadata.relatedEditions.any(
                  (edition) => edition.displayId != null,
                )
              : metadata.valueFor(category) != null,
        )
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
              showCloudAction:
                  account != null &&
                  hasDefaultCloudPlaylist &&
                  work.sourceKey != japaneseAsmrSourceKey,
            ),
            _details(
              context,
              metadata,
              categories,
              onTagTap,
              onJapaneseTagTap,
              onAgeTap,
              onEditionTap,
              categoryColorKeys,
              valueColorKeys,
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
          url: work.cardCoverUrl,
          cachedBytes: work.thumbnailBytes,
          sourceKey: work.sourceKey,
          fit: BoxFit.cover,
          decodeWidth: 512,
          fallbackAspectRatio: homeFeedStyle ? homeFeedCoverAspectRatio : 1.3,
          onFileLoaded: onCoverFileLoaded,
        ),
        if (work.rj.isNotEmpty)
          Positioned(
            top: 7,
            left: 7,
            child: _rjBadge(
              context,
              work.rj,
              useBackdropFilter: !homeFeedStyle,
            ),
          ),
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
        if (work.sourceKey == japaneseAsmrSourceKey)
          Positioned(
            left: 1,
            bottom: 1,
            child: _sourceDot(
              context,
              label: 'Japanese ASMR',
              color: japaneseAsmrSourceTint,
              key: const ValueKey('japanese-asmr-source-dot'),
            ),
          ),
        if (work.sourceKey == 'asmr-one' &&
            metadata.valueFor(CardTagCategory.subtitle) != null)
          Positioned(
            left: work.sourceKey == 'asmr-one' ? 10 : 3,
            bottom: homeFeedStyle ? 0 : 7,
            child: _coverIconBadge(
              key: const ValueKey('work-card-subtitle-cc'),
              icon: Icons.closed_caption,
              label: '有字幕',
              useBackdropFilter: !homeFeedStyle,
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
                ? 21
                : 7,
            child: _coverDurationBadge(
              metadata.valueFor(CardTagCategory.duration)!,
              useBackdropFilter: !homeFeedStyle,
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
      _recordFailure('默认云端歌单切换', error);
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
    ValueChanged<String>? onJapaneseTagTap,
    ValueChanged<String>? onAgeTap,
    ValueChanged<String>? onEditionTap,
    Map<CardTagCategory, String> categoryColorKeys,
    Map<String, String> valueColorKeys,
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
        _TranslatedCardTitle(
          title: work.title,
          isJapanese:
              containsJapaneseText(work.title) ||
              metadata.currentLanguageLabel == '日语',
          service: TranslationServiceScope.maybeOf(context),
          autoTranslate:
              AppSettingsScope.maybeOf(context)
                  ?.settings
                  .autoTranslateCardTitles ??
              false,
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
                      onTap: work.sourceKey == japaneseAsmrSourceKey
                          ? onJapaneseTagTap ?? onTagTap
                          : onTagTap,
                      colorKey:
                          valueColorKeys[tag] ?? categoryColorKeys[category],
                    )
                else if (category == CardTagCategory.multilingual)
                  _LanguageEditionChips(
                    metadata: metadata,
                    onEditionTap: onEditionTap,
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
                    priceTagColorScheme:
                        AppSettingsScope.maybeOf(context)
                            ?.settings
                            .priceTagColorScheme ??
                        PriceTagColorScheme.fiveAnchors,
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
                    onTap: category == CardTagCategory.age
                        ? onAgeTap ?? onTagTap
                        : onTagTap,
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
        bottom: onHomeFeed ? 0 : 7,
        child: _coverBadge(date, useBackdropFilter: !onHomeFeed),
      ),
    ];
  }

  Widget _coverBadge(String text, {required bool useBackdropFilter}) =>
      _glassBadge(
        minHeight: 22,
        useBackdropFilter: useBackdropFilter,
        child: Text(
          text,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 10,
            fontWeight: FontWeight.w600,
          ),
        ),
      );

  Widget _coverDurationBadge(String text, {required bool useBackdropFilter}) =>
      _glassBadge(
        key: const ValueKey('work-card-duration-overlay'),
        minHeight: 22,
        useBackdropFilter: useBackdropFilter,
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
    required bool useBackdropFilter,
  }) => Semantics(
    label: label,
    child: _glassBadge(
      key: key,
      minHeight: 22,
      useBackdropFilter: useBackdropFilter,
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
      child: Icon(icon, color: Colors.white, size: 13),
    ),
  );

  Widget _glassBadge({
    Key? key,
    required Widget child,
    bool useBackdropFilter = true,
    double? minHeight,
    EdgeInsetsGeometry padding = const EdgeInsets.symmetric(
      horizontal: 6,
      vertical: 3,
    ),
  }) {
    final decoration = DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.48),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: Colors.white.withValues(alpha: 0.24)),
      ),
      child: ConstrainedBox(
        constraints: minHeight == null
            ? const BoxConstraints()
            : BoxConstraints(minHeight: minHeight),
        child: Padding(padding: padding, child: child),
      ),
    );
    return ClipRRect(
      key: key,
      borderRadius: BorderRadius.circular(6),
      child: useBackdropFilter
          ? BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
              child: decoration,
            )
          : decoration,
    );
  }

  Widget _rjBadge(
    BuildContext context,
    String rj, {
    required bool useBackdropFilter,
  }) => Semantics(
    button: true,
    label: '复制 $rj',
    child: ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: useBackdropFilter
          ? BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
              child: _rjBadgeMaterial(context, rj),
            )
          : _rjBadgeMaterial(context, rj),
    ),
  );

  Widget _rjBadgeMaterial(BuildContext context, String rj) => Material(
    color: Colors.black.withValues(alpha: 0.48),
    borderRadius: BorderRadius.circular(6),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      key: const ValueKey('work-card-rj'),
      onTap: () => _copyRj(context, rj),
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
  );

  Future<void> _copyRj(BuildContext context, String rj) async {
    await Clipboard.setData(ClipboardData(text: rj));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('已复制 $rj')));
  }
}

class _TranslatedCardTitle extends StatefulWidget {
  const _TranslatedCardTitle({
    required this.title,
    required this.isJapanese,
    required this.service,
    required this.autoTranslate,
    required this.maxLines,
    required this.overflow,
    required this.style,
  });

  final String title;
  final bool isJapanese;
  final TranslationService? service;
  final bool autoTranslate;
  final int? maxLines;
  final TextOverflow overflow;
  final TextStyle? style;

  @override
  State<_TranslatedCardTitle> createState() => _TranslatedCardTitleState();
}

class _TranslatedCardTitleState extends State<_TranslatedCardTitle> {
  String? _translatedTitle;
  bool _loading = false;
  bool? _manualShowTranslation;
  int _requestGeneration = 0;

  bool get _canTranslate => widget.service != null && widget.isJapanese;

  bool get _showingTranslation =>
      _translatedTitle != null &&
      (_manualShowTranslation ?? widget.autoTranslate);

  @override
  void initState() {
    super.initState();
    if (_canTranslate && widget.autoTranslate) {
      unawaited(_loadTranslation());
    }
  }

  @override
  void didUpdateWidget(covariant _TranslatedCardTitle oldWidget) {
    super.didUpdateWidget(oldWidget);
    final titleOrServiceChanged =
        oldWidget.title != widget.title ||
        oldWidget.isJapanese != widget.isJapanese ||
        oldWidget.service != widget.service;
    if (titleOrServiceChanged) {
      _requestGeneration++;
      _translatedTitle = null;
      _loading = false;
      _manualShowTranslation = null;
    } else if (!oldWidget.autoTranslate && widget.autoTranslate) {
      _manualShowTranslation = null;
    }
    if (_canTranslate &&
        widget.autoTranslate &&
        (titleOrServiceChanged || !oldWidget.autoTranslate)) {
      unawaited(_loadTranslation());
    }
  }

  Future<void> _loadTranslation() async {
    final service = widget.service;
    if (!_canTranslate || service == null || _loading) return;
    final generation = _requestGeneration;
    setState(() => _loading = true);
    try {
      final translated = await service.translate(
        widget.title,
        sourceLanguage: 'ja',
      );
      if (!mounted || generation != _requestGeneration) return;
      setState(() => _translatedTitle = translated);
    } catch (error) {
      if (!mounted || generation != _requestGeneration) return;
      final message = error is TranslationProviderException
          ? error.message
          : '标题翻译失败，请稍后重试';
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (mounted && generation == _requestGeneration) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _showTitleMenu() async {
    final action = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.copy),
              title: const Text('复制标题'),
              onTap: () => Navigator.pop(context, 'copy'),
            ),
            ListTile(
              leading: Icon(
                _showingTranslation ? Icons.translate : Icons.g_translate,
              ),
              title: Text(_showingTranslation ? '显示原文' : '翻译标题'),
              onTap: () => Navigator.pop(context, 'toggle-translation'),
            ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    if (action == 'copy') {
      await Clipboard.setData(ClipboardData(text: widget.title));
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)
            ?.showSnackBar(const SnackBar(content: Text('已复制标题')));
      }
    } else if (action == 'toggle-translation') {
      if (_showingTranslation) {
        setState(() => _manualShowTranslation = false);
      } else {
        setState(() => _manualShowTranslation = true);
        if (_translatedTitle == null) unawaited(_loadTranslation());
      }
    }
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    key: const ValueKey('work-card-title'),
    onLongPress: _canTranslate ? _showTitleMenu : null,
    child: Text(
      _showingTranslation ? _translatedTitle! : widget.title,
      maxLines: widget.maxLines,
      overflow: widget.overflow,
      style: widget.style,
    ),
  );
}

class _LanguageEditionChips extends StatefulWidget {
  const _LanguageEditionChips({
    required this.metadata,
    required this.onEditionTap,
  });

  final WorkCardMetadata metadata;
  final ValueChanged<String>? onEditionTap;

  @override
  State<_LanguageEditionChips> createState() => _LanguageEditionChipsState();
}

class _LanguageEditionChipsState extends State<_LanguageEditionChips> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final editions = widget.metadata.relatedEditions
        .where((edition) => edition.displayId != null)
        .toList(growable: false);
    if (editions.isEmpty) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    final compactLabel = editions
        .map((edition) => edition.compactLabel)
        .whereType<String>()
        .join();
    if (compactLabel.isEmpty) return const SizedBox.shrink();

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ActionChip(
          key: const ValueKey('language-expander'),
          onPressed: () => setState(() => _expanded = !_expanded),
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 0),
          labelPadding: EdgeInsets.zero,
          backgroundColor: colors.surfaceContainerHighest.withValues(
            alpha: 0.72,
          ),
          side: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.5)),
          shape: const StadiumBorder(),
          label: Text(
            compactLabel,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: colors.onSurface,
              fontWeight: FontWeight.w600,
              height: 1.05,
            ),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topLeft,
          child: !_expanded
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: DecoratedBox(
                    key: const ValueKey('language-edition-details'),
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerLow.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: colors.outlineVariant.withValues(alpha: 0.45),
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final edition in editions)
                            if (edition.displayId case final id?)
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  SizedBox(
                                    width: 56,
                                    child: Text(
                                      edition.label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelSmall,
                                    ),
                                  ),
                                  TextButton(
                                    key: ValueKey(
                                      'work-card-edition-'
                                      '${edition.isSearchable ? 'search' : 'copy'}-$id',
                                    ),
                                    onPressed: edition.isSearchable
                                        ? (widget.onEditionTap == null
                                              ? null
                                              : () => widget.onEditionTap!(id))
                                        : () => _copyEditionRj(context, id),
                                    style: TextButton.styleFrom(
                                      foregroundColor: edition.isSearchable
                                          ? const Color(0xFF2196F3)
                                          : colors.onSurfaceVariant,
                                      disabledForegroundColor:
                                          edition.isSearchable
                                          ? const Color(0xFF2196F3)
                                          : colors.onSurfaceVariant,
                                      visualDensity: VisualDensity.compact,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 3,
                                        vertical: 1,
                                      ),
                                      minimumSize: Size.zero,
                                      tapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                    ),
                                    child: Text(
                                      id,
                                      maxLines: 1,
                                      softWrap: false,
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelSmall
                                          ?.copyWith(
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                  ),
                                ],
                              ),
                        ],
                      ),
                    ),
                  ),
                ),
        ),
      ],
    );
  }

  Future<void> _copyEditionRj(BuildContext context, String rj) async {
    await Clipboard.setData(ClipboardData(text: rj));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('已复制 $rj')));
  }
}

class _MetadataChip extends StatelessWidget {
  const _MetadataChip({
    required this.category,
    required this.value,
    required this.onTap,
    required this.colorKey,
    this.allowWrap = false,
    this.priceTagColorScheme = PriceTagColorScheme.fiveAnchors,
  });

  final CardTagCategory category;
  final String value;
  final ValueChanged<String>? onTap;
  final String? colorKey;
  final bool allowWrap;
  final PriceTagColorScheme priceTagColorScheme;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final role = colorKey ?? _defaultColorKey(category);
    final isAgeOutline = category == CardTagCategory.age;
    final isPrice = category == CardTagCategory.price;
    final hasExplicitValueColor = isPrice && colorKey != null;
    final pricePalette = isPrice && colorKey == null
        ? priceTagPaletteFor(
            int.tryParse(value.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0,
            colors.onSurface,
            scheme: priceTagColorScheme,
          )
        : null;
    final backgroundColor =
        pricePalette?.background ??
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
    final ageColor = ageTagColor(value);
    final foregroundColor = isAgeOutline
        ? ageColor
        : pricePalette?.foreground ?? _roleForeground(role, category, colors);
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
    final chipColor = isAgeOutline
        ? Colors.transparent
        : pricePalette == null
        ? backgroundColor.withValues(alpha: 0.82)
        : backgroundColor.withValues(alpha: 0.84);
    final chipSide = isAgeOutline
        ? BorderSide(color: ageColor)
        : pricePalette != null
        ? BorderSide(color: priceTagBorderColor(backgroundColor))
        : isPrice
        ? BorderSide(color: _roleColor(role, colors))
        : hasExplicitValueColor
        ? BorderSide(color: _roleColor(role, colors))
        : BorderSide.none;
    const chipPadding = EdgeInsets.symmetric(horizontal: 5, vertical: 0);
    final chip = onTap == null
        ? Chip(
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            backgroundColor: chipColor,
            side: chipSide,
            padding: chipPadding,
            labelPadding: EdgeInsets.zero,
            shape: const StadiumBorder(),
            label: label,
          )
        : ActionChip(
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            backgroundColor: chipColor,
            side: chipSide,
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
