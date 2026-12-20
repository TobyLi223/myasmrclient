import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../../domain/rj_number.dart';

/// A subtitle imported from a local ZIP package.
class LocalSubtitleEntry {
  const LocalSubtitleEntry({
    required this.rj,
    required this.path,
    required this.text,
  });

  final String rj;
  final String path;
  final String text;

  String get fileName => _fileName(path);

  Map<String, Object?> toJson() => {'rj': rj, 'path': path, 'text': text};

  factory LocalSubtitleEntry.fromJson(Map<String, dynamic> json) =>
      LocalSubtitleEntry(
        rj: normalizeRj(json['rj'] as String),
        path: json['path'] as String,
        text: json['text'] as String,
      );
}

/// Stores imported subtitle text locally and indexes it by RJ number.
///
/// Call [load] once when constructing the app service. [importZip] also loads
/// the existing index first so imports made before an explicit load are safe.
class LocalSubtitleLibrary {
  LocalSubtitleLibrary({required this.storageDirectory});

  final Directory storageDirectory;
  final List<LocalSubtitleEntry> _entries = [];
  bool _loaded = false;

  int get subtitleCount => _entries.length;
  Set<String> get workRjs => _entries.map((entry) => entry.rj).toSet();

  Future<void> load() async {
    if (_loaded) return;
    final file = _indexFile;
    if (!await file.exists()) {
      _loaded = true;
      return;
    }
    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! List) return;
    final entries = <LocalSubtitleEntry>[];
    for (final item in decoded) {
      if (item is! Map<String, dynamic>) continue;
      try {
        entries.add(LocalSubtitleEntry.fromJson(item));
      } on Object {
        // Skip entries written by older or incomplete index formats.
      }
    }
    _entries.addAll(entries);
    _loaded = true;
  }

  /// Imports supported subtitle text files from [zipBytes].
  ///
  /// RJ numbers are read from each ZIP member path. When a package contains
  /// only bare filenames, its archive filename may supply the RJ for all files.
  /// Returns the number of accepted subtitle members, including members that
  /// replace an existing entry with the same RJ and path.
  Future<int> importZip(
    Uint8List zipBytes, {
    String archiveName = 'subtitles.zip',
  }) async {
    await load();
    final archive = ZipDecoder().decodeBytes(zipBytes, verify: true);
    final archiveRj = _rjFrom(archiveName);
    var imported = 0;

    for (final file in archive.files) {
      if (!file.isFile || !_isSubtitlePath(file.name)) continue;
      final rj = _rjFrom(file.name) ?? archiveRj;
      if (rj == null) continue;

      var bytes = file.content;
      if (bytes.length >= 3 &&
          bytes[0] == 0xef &&
          bytes[1] == 0xbb &&
          bytes[2] == 0xbf) {
        bytes = Uint8List.sublistView(bytes, 3);
      }
      final text = utf8.decode(bytes, allowMalformed: true);
      if (text.trim().isEmpty) continue;

      final path = file.name.replaceAll('\\', '/');
      final entry = LocalSubtitleEntry(rj: rj, path: path, text: text);
      final duplicateIndex = _entries.indexWhere(
        (item) =>
            item.rj == entry.rj &&
            item.path.toLowerCase() == entry.path.toLowerCase(),
      );
      if (duplicateIndex < 0) {
        _entries.add(entry);
      } else {
        _entries[duplicateIndex] = entry;
      }
      imported++;
    }

    await _save();
    return imported;
  }

  /// Returns imported subtitle files whose body contains [query].
  List<LocalSubtitleEntry> searchBody(String query) {
    final needle = query.trim().toLowerCase();
    if (needle.isEmpty) return const [];
    return List.unmodifiable(
      _entries.where((entry) => entry.text.toLowerCase().contains(needle)),
    );
  }

  /// Returns the most appropriate subtitle for an audio track, if indexed.
  ///
  /// Matching first uses the audio filename (ignoring its extension). If a
  /// work has one subtitle total, it is used as the work's default transcript.
  String? textForTrack({required String rj, required String trackPath}) {
    final normalizedRj = _rjFrom(rj);
    if (normalizedRj == null) return null;
    final workEntries = _entries
        .where((entry) => entry.rj == normalizedRj)
        .toList(growable: false);
    if (workEntries.isEmpty) return null;

    final audioName = _withoutExtension(_fileName(trackPath)).toLowerCase();
    final exact = workEntries.where(
      (entry) => _withoutExtension(entry.fileName).toLowerCase() == audioName,
    );
    final matches = exact.toList(growable: false);
    if (matches.length == 1) return matches.single.text;
    if (matches.length > 1) return null;
    return workEntries.length == 1 ? workEntries.single.text : null;
  }

  Future<void> clear() async {
    _entries.clear();
    _loaded = true;
    await _save();
  }

  File get _indexFile =>
      File('${storageDirectory.path}${Platform.pathSeparator}subtitles.json');

  Future<void> _save() async {
    await storageDirectory.create(recursive: true);
    await _indexFile.writeAsString(
      jsonEncode(_entries.map((entry) => entry.toJson()).toList()),
      flush: true,
    );
  }
}

bool _isSubtitlePath(String path) => const {
  '.ass',
  '.lrc',
  '.srt',
  '.ssa',
  '.txt',
  '.vtt',
}.any(path.toLowerCase().endsWith);

String? _rjFrom(String value) {
  final match = RegExp(
    r'RJ[\s_-]?(\d{5,10})',
    caseSensitive: false,
  ).firstMatch(value);
  if (match == null) return null;
  return normalizeRj('RJ${match.group(1)}');
}

String _fileName(String path) => path.replaceAll('\\', '/').split('/').last;

String _withoutExtension(String path) {
  final fileName = _fileName(path);
  final dot = fileName.lastIndexOf('.');
  return dot < 0 ? fileName : fileName.substring(0, dot);
}
