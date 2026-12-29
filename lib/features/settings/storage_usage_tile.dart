import 'package:material_ui/material_ui.dart';

import '../../app/developer_log.dart';
import '../../data/local/storage_usage.dart';

class StorageUsageTile extends StatefulWidget {
  const StorageUsageTile({super.key, this.developerLogs});

  final DeveloperLogService? developerLogs;

  @override
  State<StorageUsageTile> createState() => _StorageUsageTileState();
}

class _StorageUsageTileState extends State<StorageUsageTile> {
  final _service = const StorageUsageService();
  late Future<StorageUsage> _usage;

  @override
  void initState() {
    super.initState();
    _usage = _load();
  }

  Future<StorageUsage> _load() async {
    final stopwatch = Stopwatch()..start();
    try {
      final usage = await _service.collect();
      await widget.developerLogs?.record(
        '存储统计完成 dataBytes=${usage.dataBytes} '
        'cacheBytes=${usage.cacheBytes} elapsedMs=${stopwatch.elapsedMilliseconds}',
      );
      return usage;
    } on Object catch (error, stackTrace) {
      await widget.developerLogs?.record(
        '存储统计失败 errorType=${error.runtimeType}',
        level: DeveloperLogLevel.warning,
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  void _refresh() {
    setState(() => _usage = _load());
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<StorageUsage>(
    future: _usage,
    builder: (context, snapshot) {
      final usage = snapshot.data;
      final subtitle = snapshot.hasError
          ? '统计失败，点按重试'
          : usage == null
          ? '正在统计本地文件'
          : '应用数据 ${formatStorageBytes(usage.dataBytes)} · '
                '缓存 ${formatStorageBytes(usage.cacheBytes)}';
      return ListTile(
        key: const ValueKey('settings-storage-usage'),
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.storage_outlined),
        title: const Text('数据与缓存'),
        subtitle: Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis),
        trailing: IconButton(
          key: const ValueKey('settings-storage-refresh'),
          tooltip: '重新统计',
          onPressed: snapshot.connectionState == ConnectionState.waiting
              ? null
              : _refresh,
          icon: const Icon(Icons.refresh),
        ),
        onTap: usage == null
            ? _refresh
            : () => showDialog<void>(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('数据与缓存占用'),
                  content: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('应用数据：${formatStorageBytes(usage.dataBytes)}'),
                      Text('缓存：${formatStorageBytes(usage.cacheBytes)}'),
                      const SizedBox(height: 12),
                      for (final entry in usage.breakdown.entries)
                        Text('${entry.key}：${formatStorageBytes(entry.value)}'),
                    ],
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('关闭'),
                    ),
                  ],
                ),
              ),
      );
    },
  );
}
