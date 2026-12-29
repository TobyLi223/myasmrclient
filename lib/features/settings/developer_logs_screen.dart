import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/developer_log.dart';
import '../media/external_file_export_service.dart';

class DeveloperLogsScreen extends StatelessWidget {
  const DeveloperLogsScreen({
    super.key,
    required this.logs,
    this.exportService,
  });

  final DeveloperLogService logs;
  final ExternalFileExportService? exportService;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('开发者日志'),
      actions: [
        IconButton(
          key: const ValueKey('developer-logs-copy'),
          tooltip: '复制日志',
          onPressed: logs.entries.isEmpty
              ? null
              : () async {
                  await Clipboard.setData(
                    ClipboardData(text: logs.exportText()),
                  );
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context)
                      .showSnackBar(const SnackBar(content: Text('日志已复制')));
                },
          icon: const Icon(Icons.copy_outlined),
        ),
        IconButton(
          key: const ValueKey('developer-logs-export'),
          tooltip: '导出日志',
          onPressed: logs.entries.isEmpty ? null : () => _exportLogs(context),
          icon: const Icon(Icons.save_alt_outlined),
        ),
        IconButton(
          key: const ValueKey('developer-logs-clear'),
          tooltip: '清空日志',
          onPressed: logs.entries.isEmpty ? null : () => logs.clear(),
          icon: const Icon(Icons.delete_outline),
        ),
      ],
    ),
    body: AnimatedBuilder(
      animation: logs,
      builder: (context, _) {
        if (logs.entries.isEmpty) {
          return const Center(child: Text('暂无日志'));
        }
        return ListView.separated(
          itemCount: logs.entries.length,
          separatorBuilder: (_, _) => const Divider(height: 1),
          itemBuilder: (context, index) {
            final entry = logs.entries[index];
            return ListTile(
              dense: true,
              leading: Icon(
                switch (entry.level) {
                  DeveloperLogLevel.info => Icons.info_outline,
                  DeveloperLogLevel.warning => Icons.warning_amber_outlined,
                  DeveloperLogLevel.error => Icons.error_outline,
                },
                color: switch (entry.level) {
                  DeveloperLogLevel.info => Theme.of(
                    context,
                  ).colorScheme.primary,
                  DeveloperLogLevel.warning => Theme.of(
                    context,
                  ).colorScheme.tertiary,
                  DeveloperLogLevel.error => Theme.of(
                    context,
                  ).colorScheme.error,
                },
              ),
              title: Text(
                '${entry.level.name.toUpperCase()} · '
                '${entry.timestamp.toLocal().toString().split('.').first}',
              ),
              subtitle: SelectableText(entry.message),
            );
          },
        );
      },
    ),
  );

  Future<void> _exportLogs(BuildContext context) async {
    final now = DateTime.now();
    final timestamp =
        '${now.year.toString().padLeft(4, '0')}'
        '${now.month.toString().padLeft(2, '0')}'
        '${now.day.toString().padLeft(2, '0')}-'
        '${now.hour.toString().padLeft(2, '0')}'
        '${now.minute.toString().padLeft(2, '0')}'
        '${now.second.toString().padLeft(2, '0')}';
    try {
      final uri = await (exportService ?? externalFileExportService).writeBytes(
        fileName: 'developer-logs-$timestamp.txt',
        mimeType: 'text/plain',
        bytes: Uint8List.fromList(utf8.encode(logs.exportText())),
      );
      if (!context.mounted || uri == null) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('日志已导出')));
    } on Object catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('导出日志失败：$error')));
    }
  }
}
