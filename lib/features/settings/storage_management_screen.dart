import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/local/app_settings_repository.dart';
import '../../data/local/storage_usage.dart';
import 'app_settings_controller.dart';
import 'storage_management_service.dart';

class StorageManagementScreen extends StatefulWidget {
  const StorageManagementScreen({
    super.key,
    required this.service,
    required this.settings,
  });

  final StorageManagementService service;
  final AppSettingsController settings;

  @override
  State<StorageManagementScreen> createState() =>
      _StorageManagementScreenState();
}

class _StorageManagementScreenState extends State<StorageManagementScreen> {
  late Future<StorageManagementSnapshot> _snapshot = widget.service.collect();
  bool _busy = false;
  bool _clearTagObservations = false;

  void _refresh() {
    setState(() {
      _snapshot = widget.service.collect();
    });
  }

  Future<void> _confirmClear(
    String title,
    String message,
    Future<int> Function() action,
  ) async {
    if (_busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('清理'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final removed = await action();
      _refresh();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('清理完成，处理 $removed 项')));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('清理失败，请查看开发者日志')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _compactDatabase() async {
    if (_busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('压缩数据库'),
        content: const Text('VACUUM 会重写整个数据库文件，可能需要一些时间。作品、收藏、播放进度和设置会保留。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('开始压缩'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final compacted = await widget.service.compactDatabase();
      _refresh();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(compacted ? '数据库压缩完成' : '数据库无需压缩')),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('数据库压缩失败，请查看开发者日志')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setLimit(CacheManagementSettings next) async {
    try {
      await widget.settings.setCacheManagement(next);
      if (mounted) _refresh();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('缓存设置保存失败，请重试')),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('缓存与数据库管理'),
      actions: [
        IconButton(
          key: const ValueKey('storage-management-refresh'),
          tooltip: '刷新占用统计',
          onPressed: _busy ? null : _refresh,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: AnimatedBuilder(
      animation: widget.settings,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
        children: [
          _UsageSection(snapshot: _snapshot),
          const SizedBox(height: 20),
          Text('自动保留上限', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          _LimitField(
            key: const ValueKey('cache-limit-images'),
            title: '图片磁盘缓存',
            value: widget.settings.settings.cacheManagement.imageCacheMegabytes,
            options: CacheManagementSettings.imageCacheChoices,
            suffix: 'MB',
            onChanged: (value) => _setLimit(
              widget.settings.settings.cacheManagement.copyWith(
                imageCacheMegabytes: value,
              ),
            ),
          ),
          _LimitField(
            key: const ValueKey('cache-limit-database-covers'),
            title: '数据库封面字节',
            value:
                widget.settings.settings.cacheManagement.databaseCoverMegabytes,
            options: CacheManagementSettings.databaseCoverChoices,
            suffix: 'MB',
            onChanged: (value) => _setLimit(
              widget.settings.settings.cacheManagement.copyWith(
                databaseCoverMegabytes: value,
              ),
            ),
          ),
          _LimitField(
            key: const ValueKey('cache-limit-ja-pages'),
            title: 'JA 列表页数量',
            value: widget.settings.settings.cacheManagement.japanesePageEntries,
            options: CacheManagementSettings.japanesePageEntryChoices,
            suffix: '页',
            onChanged: (value) => _setLimit(
              widget.settings.settings.cacheManagement.copyWith(
                japanesePageEntries: value,
              ),
            ),
          ),
          _LimitField(
            key: const ValueKey('cache-limit-ja-page-bytes'),
            title: 'JA 列表缓存容量',
            value:
                widget.settings.settings.cacheManagement.japanesePageMegabytes,
            options: CacheManagementSettings.japanesePageMegabyteChoices,
            suffix: 'MB',
            onChanged: (value) => _setLimit(
              widget.settings.settings.cacheManagement.copyWith(
                japanesePageMegabytes: value,
              ),
            ),
          ),
          _LimitField(
            key: const ValueKey('cache-limit-ja-details'),
            title: 'JA 详情数量',
            value:
                widget.settings.settings.cacheManagement.japaneseDetailEntries,
            options: CacheManagementSettings.japaneseDetailEntryChoices,
            suffix: '条',
            onChanged: (value) => _setLimit(
              widget.settings.settings.cacheManagement.copyWith(
                japaneseDetailEntries: value,
              ),
            ),
          ),
          _LimitField(
            key: const ValueKey('cache-limit-ja-detail-bytes'),
            title: 'JA 详情缓存容量',
            value: widget
                .settings
                .settings
                .cacheManagement
                .japaneseDetailMegabytes,
            options: CacheManagementSettings.japaneseDetailMegabyteChoices,
            suffix: 'MB',
            onChanged: (value) => _setLimit(
              widget.settings.settings.cacheManagement.copyWith(
                japaneseDetailMegabytes: value,
              ),
            ),
          ),
          _LimitField(
            key: const ValueKey('cache-limit-ja-directory'),
            title: 'JA 标签目录容量',
            value: widget
                .settings
                .settings
                .cacheManagement
                .japaneseDirectoryMegabytes,
            options: CacheManagementSettings.japaneseDirectoryMegabyteChoices,
            suffix: 'MB',
            onChanged: (value) => _setLimit(
              widget.settings.settings.cacheManagement.copyWith(
                japaneseDirectoryMegabytes: value,
              ),
            ),
          ),
          _LimitField(
            key: const ValueKey('cache-limit-ja-observations'),
            title: 'JA 数字标签观察记录',
            value: widget
                .settings
                .settings
                .cacheManagement
                .japaneseObservationEntries,
            options: CacheManagementSettings.japaneseObservationEntryChoices,
            suffix: '条',
            onChanged: (value) => _setLimit(
              widget.settings.settings.cacheManagement.copyWith(
                japaneseObservationEntries: value,
              ),
            ),
          ),
          _LimitField(
            key: const ValueKey('cache-limit-ja-observation-bytes'),
            title: 'JA 观察记录容量',
            value: widget
                .settings
                .settings
                .cacheManagement
                .japaneseObservationKilobytes,
            options: CacheManagementSettings.japaneseObservationKilobyteChoices,
            suffix: 'KB',
            onChanged: (value) => _setLimit(
              widget.settings.settings.cacheManagement.copyWith(
                japaneseObservationKilobytes: value,
              ),
            ),
          ),
          _LimitField(
            key: const ValueKey('cache-limit-sync-history'),
            title: '每个来源的同步历史',
            value: widget.settings.settings.cacheManagement.syncRunsPerSource,
            options: CacheManagementSettings.syncRunChoices,
            suffix: '条',
            onChanged: (value) => _setLimit(
              widget.settings.settings.cacheManagement.copyWith(
                syncRunsPerSource: value,
              ),
            ),
          ),
          _LimitField(
            key: const ValueKey('cache-limit-audio-idle'),
            title: '闲置音频自动清理时间',
            value: widget.settings.settings.cacheManagement.audioIdleMinutes,
            options: CacheManagementSettings.audioIdleMinuteChoices,
            suffix: '分钟',
            onChanged: (value) => _setLimit(
              widget.settings.settings.cacheManagement.copyWith(
                audioIdleMinutes: value,
              ),
            ),
          ),
          const SizedBox(height: 20),
          Text('手动维护', style: Theme.of(context).textTheme.titleMedium),
          ListTile(
            key: const ValueKey('storage-clear-images'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.image_not_supported_outlined),
            title: const Text('清理图片缓存'),
            subtitle: const Text('移除已缓存的封面图片'),
            onTap: _busy
                ? null
                : () => _confirmClear(
                    '清理图片缓存',
                    '清理后封面会在再次显示时重新下载。',
                    widget.service.clearImageCache,
                  ),
          ),
          ListTile(
            key: const ValueKey('storage-clear-database-covers'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('清理数据库封面字节'),
            subtitle: const Text('保留作品条目和封面地址，仅移除内嵌封面数据'),
            onTap: _busy
                ? null
                : () => _confirmClear(
                    '清理数据库封面',
                    '封面字节可从来源重新获取，作品记录不会删除。',
                    widget.service.clearDatabaseCovers,
                  ),
          ),
          ListTile(
            key: const ValueKey('storage-clear-ja-cache'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.language_outlined),
            title: const Text('清理 Japanese ASMR 缓存'),
            subtitle: const Text('列表、详情和标签目录会在下次访问时重新获取'),
            onTap: _busy
                ? null
                : () => _confirmClear(
                    '清理 Japanese ASMR 缓存',
                    _clearTagObservations
                        ? '同时清除数字标签观察记录；作品数据库和用户数据不会删除。'
                        : '保留已学习的数字标签观察记录；作品数据库和用户数据不会删除。',
                    () => widget.service.clearJapaneseCache(
                      includeObservations: _clearTagObservations,
                    ),
                  ),
          ),
          CheckboxListTile(
            key: const ValueKey('storage-clear-ja-observations'),
            contentPadding: EdgeInsets.zero,
            title: const Text('同时清除数字标签观察记录'),
            subtitle: const Text('仅在需要重建标签映射时启用'),
            value: _clearTagObservations,
            onChanged: _busy
                ? null
                : (value) =>
                      setState(() => _clearTagObservations = value ?? false),
          ),
          ListTile(
            key: const ValueKey('storage-clear-audio-cache'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.audio_file_outlined),
            title: const Text('清理闲置播放缓存'),
            subtitle: const Text('保留当前正在播放的音轨'),
            onTap: _busy
                ? null
                : () => _confirmClear(
                    '清理闲置播放缓存',
                    '当前播放中的音轨会保留，其他缓存音频和 HLS 片段会被清理。',
                    widget.service.clearIdleAudioCache,
                  ),
          ),
          ListTile(
            key: const ValueKey('storage-compact-database'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.compress_outlined),
            title: const Text('压缩数据库'),
            subtitle: const Text('重写数据库文件以回收空闲页'),
            onTap: _busy ? null : _compactDatabase,
          ),
          if (_busy)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: LinearProgressIndicator(),
            ),
          const SizedBox(height: 8),
          Text(
            '以上清理不会删除作品条目、收藏、播放进度、设置或已下载的媒体文件。',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    ),
  );
}

class _UsageSection extends StatelessWidget {
  const _UsageSection({required this.snapshot});

  final Future<StorageManagementSnapshot> snapshot;

  @override
  Widget build(BuildContext context) =>
      FutureBuilder<StorageManagementSnapshot>(
        future: snapshot,
        builder: (context, state) {
          if (state.hasError) {
            return ListTile(
              key: const ValueKey('storage-management-stats-error'),
              title: const Text('占用统计暂不可用'),
              subtitle: const Text('点右上角重新统计'),
            );
          }
          final value = state.data;
          if (value == null) {
            return const ListTile(
              key: ValueKey('storage-management-stats-loading'),
              title: Text('正在统计本地占用…'),
            );
          }
          final lines = <String, int>{
            '图片缓存': value.imageCacheBytes,
            '数据库封面字节': value.databaseCoverBytes,
            'JA 列表缓存': value.japaneseCache.bytesFor('page'),
            'JA 详情缓存': value.japaneseCache.bytesFor('detail'),
            'JA 标签目录': value.japaneseCache.bytesFor('directory'),
            'JA 数字标签观察记录': value.japaneseCache.bytesFor('observation'),
            '渐进式播放缓存': value.audioCacheBytes,
            'HLS 播放缓存': value.hlsCacheBytes,
            '数据库文件': value.databaseBytes,
            '数据库可回收页': value.databaseReclaimableBytes,
          };
          return Column(
            key: const ValueKey('storage-management-stats'),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('当前占用', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              for (final entry in lines.entries)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(entry.key),
                  trailing: Text(formatStorageBytes(entry.value)),
                ),
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: const Text('同步历史记录'),
                trailing: Text('${value.syncRunCount} 条'),
              ),
            ],
          );
        },
      );
}

class _LimitField extends StatelessWidget {
  const _LimitField({
    super.key,
    required this.title,
    required this.value,
    required this.options,
    required this.suffix,
    required this.onChanged,
  });

  final String title;
  final int value;
  final List<int> options;
  final String suffix;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => DropdownButtonFormField<int>(
    key: ValueKey('${key ?? title}-$value'),
    isExpanded: true,
    initialValue: value,
    decoration: InputDecoration(labelText: title),
    items: [
      for (final option in options)
        DropdownMenuItem(value: option, child: Text('$option $suffix')),
    ],
    onChanged: (selected) {
      if (selected != null) onChanged(selected);
    },
  );
}
