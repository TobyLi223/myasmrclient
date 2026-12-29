import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/developer_log.dart';
import 'external_file_export_service.dart';
import 'media_download_service.dart';

class MediaDownloadsScreen extends StatefulWidget {
  const MediaDownloadsScreen({
    super.key,
    this.downloads = mediaDownloadService,
    this.exports,
    this.developerLogs,
  });

  final MediaDownloadService downloads;
  final ExternalFileExportService? exports;
  final DeveloperLogService? developerLogs;

  @override
  State<MediaDownloadsScreen> createState() => _MediaDownloadsScreenState();
}

class _MediaDownloadsScreenState extends State<MediaDownloadsScreen> {
  late Future<List<MediaDownloadRecord>> _records;
  final Set<String> _selectedForExport = {};
  Timer? _refreshTimer;
  bool _exporting = false;
  bool _refreshInFlight = false;
  List<MediaDownloadRecord>? _lastRecords;

  ExternalFileExportService get _exports =>
      widget.exports ?? externalFileExportService;
  DeveloperLogService? get _logs =>
      widget.developerLogs ??
      MediaDownloadService.globalDeveloperLogs ??
      ExternalFileExportService.globalDeveloperLogs;

  @override
  void initState() {
    super.initState();
    _records = _loadInitialRecords();
    _refreshTimer = Timer.periodic(
      const Duration(seconds: 3),
      (_) => _refresh(silent: true),
    );
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    super.dispose();
  }

  Future<List<MediaDownloadRecord>> _loadInitialRecords() async {
    try {
      final records = await widget.downloads.list();
      _lastRecords = records;
      return records;
    } catch (error, stackTrace) {
      await recordDeveloperLog(
        _logs,
        '下载管理页首次读取失败',
        level: DeveloperLogLevel.warning,
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  Future<void> _refresh({bool silent = false}) async {
    if (!mounted || _refreshInFlight) return;
    _refreshInFlight = true;
    try {
      final next = await widget.downloads.list();
      if (_sameRecords(_lastRecords, next)) return;
      _lastRecords = next;
      if (mounted) {
        setState(
          () => _records = Future<List<MediaDownloadRecord>>.value(next),
        );
      }
    } catch (error, stackTrace) {
      await recordDeveloperLog(
        _logs,
        '下载管理页刷新失败 silent=$silent',
        level: DeveloperLogLevel.warning,
        error: error,
        stackTrace: stackTrace,
      );
    } finally {
      _refreshInFlight = false;
    }
  }

  Future<String?> _chooseExportDirectory() async {
    final existing = await _exports.selectedDirectory;
    if (existing != null && existing.isNotEmpty) return existing;
    return _exports.selectDirectory();
  }

  Future<void> _exportSelected(List<MediaDownloadRecord> records) async {
    if (_exporting) return;
    final selected = records
        .where(
          (record) =>
              record.canExport && _selectedForExport.contains(record.id),
        )
        .toList(growable: false);
    if (selected.isEmpty) return;
    setState(() => _exporting = true);
    try {
      final directory = await _chooseExportDirectory();
      if (directory == null || directory.isEmpty) return;
      var completed = 0;
      Object? lastError;
      for (final record in selected) {
        try {
          await widget.downloads.export(record.id, directoryUri: directory);
          completed++;
        } on Object catch (error) {
          lastError = error;
        }
      }
      if (!mounted) return;
      setState(() => _selectedForExport.clear());
      await recordDeveloperLog(
        _logs,
        '下载管理页导出完成 count=$completed failed=${selected.length - completed}',
      );
      if (!mounted) return;
      final message = lastError == null
          ? '已导出 $completed 个文件及对应作品详情'
          : '已导出 $completed 个文件，另有 ${selected.length - completed} 个失败：$lastError';
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    } catch (error) {
      await recordDeveloperLog(
        _logs,
        '下载管理页导出失败',
        level: DeveloperLogLevel.warning,
        error: error,
      );
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('导出失败：$error')));
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _exportOne(MediaDownloadRecord record) =>
      _exportSelectedFor([record]);

  Future<void> _exportSelectedFor(List<MediaDownloadRecord> selected) async {
    if (_exporting || selected.isEmpty) return;
    setState(() => _exporting = true);
    try {
      final directory = await _chooseExportDirectory();
      if (directory == null || directory.isEmpty) return;
      for (final record in selected) {
        await widget.downloads.export(record.id, directoryUri: directory);
      }
      if (!mounted) return;
      await recordDeveloperLog(
        _logs,
        '下载管理页导出完成 count=${selected.length} failed=0',
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已导出 ${selected.length} 个文件及对应作品详情')),
      );
    } catch (error) {
      await recordDeveloperLog(
        _logs,
        '下载管理页导出失败 count=${selected.length}',
        level: DeveloperLogLevel.warning,
        error: error,
      );
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('导出失败：$error')));
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _cancel(MediaDownloadRecord record) async {
    try {
      await widget.downloads.cancel(record.id);
      await _refresh();
      await recordDeveloperLog(_logs, '下载管理页取消任务完成 id=${record.id}');
    } catch (error) {
      await recordDeveloperLog(
        _logs,
        '下载管理页取消任务失败 id=${record.id}',
        level: DeveloperLogLevel.warning,
        error: error,
      );
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('取消失败：$error')));
      }
    }
  }

  Future<void> _remove(MediaDownloadRecord record) async {
    try {
      await widget.downloads.remove(record.id);
      if (!mounted) return;
      setState(() {
        _selectedForExport.remove(record.id);
      });
      await _refresh();
      await recordDeveloperLog(_logs, '下载管理页删除任务完成 id=${record.id}');
    } catch (error) {
      await recordDeveloperLog(
        _logs,
        '下载管理页删除任务失败 id=${record.id}',
        level: DeveloperLogLevel.warning,
        error: error,
      );
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('删除失败：$error')));
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('下载管理'),
      actions: [
        FutureBuilder<List<MediaDownloadRecord>>(
          future: _records,
          builder: (context, snapshot) {
            final records = snapshot.data ?? const <MediaDownloadRecord>[];
            final exportableCount = records
                .where(
                  (record) =>
                      record.canExport &&
                      _selectedForExport.contains(record.id),
                )
                .length;
            return TextButton(
              onPressed: exportableCount == 0 || _exporting
                  ? null
                  : () => _exportSelected(records),
              child: Text(_exporting ? '导出中' : '导出所选（$exportableCount）'),
            );
          },
        ),
      ],
    ),
    body: FutureBuilder<List<MediaDownloadRecord>>(
      future: _records,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('下载列表读取失败：${snapshot.error}'),
                TextButton(onPressed: _refresh, child: const Text('重试')),
              ],
            ),
          );
        }
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final records = snapshot.data ?? const <MediaDownloadRecord>[];
        if (records.isEmpty) {
          return RefreshIndicator(
            onRefresh: () async => _refresh(),
            child: ListView(
              children: const [
                SizedBox(height: 180),
                Icon(Icons.download_done_outlined, size: 48),
                SizedBox(height: 12),
                Center(child: Text('暂无下载任务')),
              ],
            ),
          );
        }
        return RefreshIndicator(
          onRefresh: () async => _refresh(),
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
            itemCount: records.length,
            separatorBuilder: (_, _) => const SizedBox(height: 6),
            itemBuilder: (context, index) => _downloadTile(records[index]),
          ),
        );
      },
    ),
  );

  Widget _downloadTile(MediaDownloadRecord record) {
    final active = switch (record.state) {
      MediaDownloadState.pending ||
      MediaDownloadState.running ||
      MediaDownloadState.paused => true,
      _ => false,
    };
    final complete = record.state == MediaDownloadState.complete;
    final subtitle = StringBuffer()
      ..write('${record.sourceName} · ${record.rj}')
      ..write(
        record.isHlsCache ? '\n应用内 HLS 区间缓存' : '\n${record.relativePath}',
      );
    if (active) {
      subtitle
        ..write(
          '\n${_stateLabel(record.state, isHlsCache: record.isHlsCache)} · ',
        )
        ..write(_formatBytes(record.bytesDownloaded));
      if (record.totalBytes > 0) {
        subtitle
          ..write(' / ')
          ..write(_formatBytes(record.totalBytes));
      }
    } else if (complete) {
      subtitle.write(
        record.isHlsCache
            ? '\n已缓存到应用数据 · 仅应用内播放'
            : '\n已完成 · ${_formatBytes(record.bytesDownloaded)}',
      );
    } else {
      subtitle.write(record.isHlsCache ? '\n缓存失败或已取消' : '\n下载失败或已取消');
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
        child: Column(
          children: [
            ListTile(
              leading: record.canExport
                  ? Checkbox(
                      value: _selectedForExport.contains(record.id),
                      onChanged: (selected) => setState(() {
                        if (selected == true) {
                          _selectedForExport.add(record.id);
                        } else {
                          _selectedForExport.remove(record.id);
                        }
                      }),
                    )
                  : Icon(_stateIcon(record.state)),
              title: Text(
                record.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                subtitle.toString(),
                maxLines: active ? 3 : 2,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: Wrap(
                spacing: 0,
                children: [
                  if (record.canExport)
                    IconButton(
                      tooltip: '导出到所选目录',
                      onPressed: _exporting ? null : () => _exportOne(record),
                      icon: const Icon(Icons.drive_folder_upload_outlined),
                    ),
                  IconButton(
                    tooltip: active
                        ? (record.isHlsCache ? '取消缓存' : '取消下载')
                        : (record.isHlsCache ? '清理缓存' : '删除下载文件'),
                    onPressed: () => active ? _cancel(record) : _remove(record),
                    icon: Icon(
                      active ? Icons.close_rounded : Icons.delete_outline,
                    ),
                  ),
                ],
              ),
            ),
            if (active && record.progress != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: LinearProgressIndicator(
                  value: record.progress!.clamp(0, 1),
                ),
              ),
          ],
        ),
      ),
    );
  }

  IconData _stateIcon(MediaDownloadState state) => switch (state) {
    MediaDownloadState.pending => Icons.schedule_rounded,
    MediaDownloadState.running => Icons.downloading_rounded,
    MediaDownloadState.paused => Icons.pause_circle_outline_rounded,
    MediaDownloadState.complete => Icons.download_done_rounded,
    MediaDownloadState.failed => Icons.error_outline_rounded,
  };

  String _stateLabel(MediaDownloadState state, {required bool isHlsCache}) =>
      switch (state) {
        MediaDownloadState.pending => '等待中',
        MediaDownloadState.running => isHlsCache ? '缓存中' : '下载中',
        MediaDownloadState.paused => '已暂停',
        MediaDownloadState.complete => isHlsCache ? '已缓存' : '已完成',
        MediaDownloadState.failed => isHlsCache ? '缓存失败' : '失败',
      };

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }

  bool _sameRecords(
    List<MediaDownloadRecord>? previous,
    List<MediaDownloadRecord> next,
  ) {
    if (previous == null || previous.length != next.length) return false;
    for (var index = 0; index < next.length; index++) {
      final a = previous[index];
      final b = next[index];
      if (a.id != b.id ||
          a.state != b.state ||
          a.bytesDownloaded != b.bytesDownloaded ||
          a.totalBytes != b.totalBytes ||
          a.reason != b.reason ||
          a.localUri != b.localUri) {
        return false;
      }
    }
    return true;
  }
}
