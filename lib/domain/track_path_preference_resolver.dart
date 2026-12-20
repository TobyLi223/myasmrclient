import 'package:asmr_client/domain/media_kind.dart';

import 'track_node.dart';

/// Selects the folder path that should be expanded when opening a work.
///
/// The path contains folder keys from the root down to the most specific
/// folder that contains audio matching the requested preferences.
class TrackPathPreferenceResolver {
  const TrackPathPreferenceResolver._();

  static const _audioTypePriority = [
    'mp3',
    'flac',
    'wav',
    'opus',
    'm4a',
    'aac',
  ];

  static List<String> expansionPath(
    List<TrackNode> tracks, {
    bool preferEffectsFolder = false,
    String preferredAudioType = 'all',
  }) {
    if (tracks.isEmpty) return const [];
    final childrenByParent = <String?, List<TrackNode>>{};
    for (final track in tracks) {
      (childrenByParent[track.parentKey] ??= []).add(track);
    }

    final candidates = <_FolderCandidate>[];
    for (var index = 0; index < tracks.length; index++) {
      final folder = tracks[index];
      final directChildren = childrenByParent[folder.trackKey];
      if (directChildren == null || directChildren.isEmpty) continue;

      final audioFiles = _descendantAudio(folder, childrenByParent);
      if (audioFiles.isEmpty) continue;
      final isEffectsFolder = _hasEffectMarker(folder, childrenByParent);
      candidates.add(
        _FolderCandidate(
          folder: folder,
          audioFiles: audioFiles,
          isEffectsFolder: isEffectsFolder,
          depth: _depth(folder, tracks),
          index: index,
        ),
      );
    }
    if (candidates.isEmpty) return const [];

    final requested = preferredAudioType.trim().toLowerCase().replaceFirst(
      RegExp(r'^\.'),
      '',
    );
    candidates.sort((a, b) {
      if (preferEffectsFolder && a.isEffectsFolder != b.isEffectsFolder) {
        return a.isEffectsFolder ? -1 : 1;
      }
      final aTypeRank = _audioTypeRank(a.audioFiles, requested);
      final bTypeRank = _audioTypeRank(b.audioFiles, requested);
      final typeOrder = aTypeRank.compareTo(bTypeRank);
      if (typeOrder != 0) return typeOrder;
      // Prefer the narrowest matching folder so the user lands close to the
      // playable files rather than opening a large top-level collection.
      final depthOrder = b.depth.compareTo(a.depth);
      if (depthOrder != 0) return depthOrder;
      final sourceOrder = a.folder.sortOrder.compareTo(b.folder.sortOrder);
      return sourceOrder != 0 ? sourceOrder : a.index.compareTo(b.index);
    });

    return _pathTo(candidates.first.folder, tracks);
  }

  static List<TrackNode> _descendantAudio(
    TrackNode parent,
    Map<String?, List<TrackNode>> childrenByParent,
  ) {
    final result = <TrackNode>[];
    final visited = <String>{};
    void visit(TrackNode node) {
      if (!visited.add(node.trackKey)) return;
      final children = childrenByParent[node.trackKey];
      if (children == null || children.isEmpty) {
        if (classifyMedia(node) == MediaKind.audio) result.add(node);
        return;
      }
      for (final child in children) {
        visit(child);
      }
    }

    for (final child in childrenByParent[parent.trackKey] ?? const []) {
      visit(child);
    }
    return result;
  }

  static bool _hasEffectMarker(
    TrackNode folder,
    Map<String?, List<TrackNode>> childrenByParent,
  ) {
    if (_looksLikeEffects(folder.title)) return true;
    for (final audio in _descendantAudio(folder, childrenByParent)) {
      if (_looksLikeEffects(audio.title)) return true;
    }
    return false;
  }

  static bool _looksLikeEffects(String value) {
    final normalized = value.toLowerCase();
    if (const ['効果音', '効果', '效果音', '效果', '音效'].any(normalized.contains)) {
      return true;
    }
    return RegExp(
      r'(^|[\s_\-./()[\]　])(sound[\s_-]*effects?|sfx|se)(?=$|[\s_\-./()[\]　])',
    ).hasMatch(normalized);
  }

  static int _audioTypeRank(List<TrackNode> tracks, String requested) {
    final extensions = tracks.map(_audioExtension).toSet();
    if (requested != 'all') {
      return extensions.contains(requested) ? 0 : 100;
    }
    for (var index = 0; index < _audioTypePriority.length; index++) {
      if (extensions.contains(_audioTypePriority[index])) return index;
    }
    return 100;
  }

  static String? _audioExtension(TrackNode track) {
    final uri = Uri.tryParse(track.streamUrl ?? track.downloadUrl ?? '');
    final path = uri?.path ?? track.title;
    final dot = path.lastIndexOf('.');
    if (dot >= 0 && dot + 1 < path.length) {
      final extension = path.substring(dot + 1).toLowerCase();
      if (_audioTypePriority.contains(extension)) return extension;
    }
    final mime = (track.mimeType ?? '').toLowerCase().split(';').first.trim();
    return switch (mime) {
      'audio/mpeg' || 'audio/mp3' => 'mp3',
      'audio/flac' || 'audio/x-flac' => 'flac',
      'audio/wav' || 'audio/wave' || 'audio/x-wav' => 'wav',
      'audio/opus' => 'opus',
      'audio/mp4' || 'audio/x-m4a' => 'm4a',
      'audio/aac' || 'audio/aacp' => 'aac',
      _ => null,
    };
  }

  static int _depth(TrackNode node, List<TrackNode> tracks) {
    final byKey = {for (final track in tracks) track.trackKey: track};
    var depth = 0;
    var current = node;
    final visited = <String>{node.trackKey};
    while (current.parentKey != null && visited.add(current.parentKey!)) {
      final parent = byKey[current.parentKey];
      if (parent == null) break;
      depth++;
      current = parent;
    }
    return depth;
  }

  static List<String> _pathTo(TrackNode folder, List<TrackNode> tracks) {
    final byKey = {for (final track in tracks) track.trackKey: track};
    final reversed = <String>[];
    var current = folder;
    final visited = <String>{};
    while (visited.add(current.trackKey)) {
      reversed.add(current.trackKey);
      final parentKey = current.parentKey;
      if (parentKey == null) break;
      final parent = byKey[parentKey];
      if (parent == null) break;
      current = parent;
    }
    return reversed.reversed.toList(growable: false);
  }
}

class _FolderCandidate {
  const _FolderCandidate({
    required this.folder,
    required this.audioFiles,
    required this.isEffectsFolder,
    required this.depth,
    required this.index,
  });

  final TrackNode folder;
  final List<TrackNode> audioFiles;
  final bool isEffectsFolder;
  final int depth;
  final int index;
}
