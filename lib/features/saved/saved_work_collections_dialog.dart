import 'package:material_ui/material_ui.dart';

class SavedWorkCollectionTarget {
  const SavedWorkCollectionTarget({
    required this.id,
    required this.title,
    this.subtitle,
    this.enabled = true,
  });

  final String id;
  final String title;
  final String? subtitle;
  final bool enabled;
}

class SavedWorkCollectionsDialog extends StatefulWidget {
  const SavedWorkCollectionsDialog({
    super.key,
    required this.initiallySelected,
    required this.localFavorite,
    this.officialFavourites,
    required this.localCollections,
    required this.cloudPlaylists,
  });

  final Set<String> initiallySelected;
  final SavedWorkCollectionTarget localFavorite;
  final SavedWorkCollectionTarget? officialFavourites;
  final List<SavedWorkCollectionTarget> localCollections;
  final List<SavedWorkCollectionTarget> cloudPlaylists;

  @override
  State<SavedWorkCollectionsDialog> createState() =>
      _SavedWorkCollectionsDialogState();
}

class _SavedWorkCollectionsDialogState
    extends State<SavedWorkCollectionsDialog> {
  late final Set<String> _selected = Set.of(widget.initiallySelected);

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('管理收藏位置'),
    content: SizedBox(
      width: double.maxFinite,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _target(widget.localFavorite),
            if (widget.officialFavourites != null) ...[
              const _SectionLabel('ASMR.ONE 收藏夹'),
              _target(widget.officialFavourites!),
            ],
            if (widget.localCollections.isNotEmpty) ...[
              const _SectionLabel('本地分类'),
              for (final target in widget.localCollections) _target(target),
            ],
            if (widget.cloudPlaylists.isNotEmpty) ...[
              const _SectionLabel('ASMR.ONE 云端歌单'),
              for (final target in widget.cloudPlaylists) _target(target),
            ],
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        key: const ValueKey('favorite-dialog-confirm'),
        onPressed: () => Navigator.pop(context, Set<String>.of(_selected)),
        child: const Text('保存'),
      ),
    ],
  );

  Widget _target(SavedWorkCollectionTarget target) => CheckboxListTile(
    key: ValueKey('favorite-target-${target.id}'),
    contentPadding: EdgeInsets.zero,
    dense: true,
    title: Text(target.title, maxLines: 2, overflow: TextOverflow.ellipsis),
    subtitle: target.subtitle == null ? null : Text(target.subtitle!),
    value: _selected.contains(target.id),
    onChanged: target.enabled
        ? (value) => setState(() {
            if (value == true) {
              _selected.add(target.id);
            } else {
              _selected.remove(target.id);
            }
          })
        : null,
  );
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.label);

  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12, bottom: 4),
    child: Text(label, style: Theme.of(context).textTheme.labelLarge),
  );
}
