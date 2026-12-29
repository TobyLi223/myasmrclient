import 'package:material_ui/material_ui.dart';

import '../media/external_file_export_service.dart';

class ExternalStorageAccessTile extends StatefulWidget {
  const ExternalStorageAccessTile({super.key, this.service});

  final ExternalFileExportService? service;

  @override
  State<ExternalStorageAccessTile> createState() =>
      _ExternalStorageAccessTileState();
}

class _ExternalStorageAccessTileState extends State<ExternalStorageAccessTile> {
  String? _directory;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadDirectory();
  }

  Future<void> _loadDirectory() async {
    try {
      final directory =
          await (widget.service ?? externalFileExportService).selectedDirectory;
      if (!mounted) return;
      setState(() {
        _directory = directory;
        _loading = false;
      });
    } on Object {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  Future<void> _selectDirectory() async {
    setState(() => _loading = true);
    try {
      final directory = await (widget.service ?? externalFileExportService)
          .selectDirectory();
      if (!mounted) return;
      setState(() {
        if (directory != null) _directory = directory;
        _loading = false;
      });
      if (directory != null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('已授权外部保存目录')));
      }
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('选择目录失败：$error')));
    }
  }

  @override
  Widget build(BuildContext context) => ListTile(
    key: const ValueKey('settings-external-storage-access'),
    contentPadding: EdgeInsets.zero,
    leading: const Icon(Icons.folder_open_outlined),
    title: const Text('外部文件与日志保存'),
    subtitle: Text(
      _loading
          ? '正在读取授权状态'
          : _directory == null
          ? '选择目录后，下载文件和开发者日志可保存到此处'
          : '已授权目录；下载文件与开发者日志可保存到此处',
    ),
    trailing: TextButton(
      onPressed: _loading ? null : _selectDirectory,
      child: Text(_directory == null ? '选择目录' : '更改'),
    ),
    onTap: _loading ? null : _selectDirectory,
  );
}
