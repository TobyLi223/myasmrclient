import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

class PickedSubtitleArchive {
  const PickedSubtitleArchive({required this.name, required this.bytes});

  final String name;
  final Uint8List bytes;
}

/// Opens the Android system document picker for a single subtitle ZIP.
///
/// Android uses the Storage Access Framework document picker, so the app does
/// not need broad storage or media permissions.
Future<PickedSubtitleArchive?> pickSubtitleArchive() async {
  final file = await FilePicker.pickFile(
    dialogTitle: '选择本地字幕 ZIP',
    type: FileType.custom,
    allowedExtensions: const ['zip'],
  );
  if (file == null) return null;
  if (file.extension?.toLowerCase() != 'zip') {
    throw const FormatException('请选择 ZIP 格式的字幕包');
  }
  return PickedSubtitleArchive(
    name: file.name,
    bytes: await file.readAsBytes(),
  );
}
