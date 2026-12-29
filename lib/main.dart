import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app/asmr_app.dart';
import 'app/developer_log.dart';
import 'app/main_shell.dart';
import 'app/startup_sequence.dart';
import 'features/player/audio_playback_service.dart';

Future<void>? _playerInitialization;
Future<AsmrAppDependencies>? _dependencyInitialization;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await _startApplication();
}

Future<void> _startApplication({DeveloperLogService? existingLogs}) async {
  DeveloperLogService? logs = existingLogs;
  var stage = '初始化本地诊断日志';
  try {
    logs ??= await createProductionDeveloperLogs().timeout(
      const Duration(seconds: 15),
    );
    logs.installFlutterErrorHandler();
    await logs.record('应用启动');

    stage = '初始化系统界面';
    final dependencies = await runStartupSequence<AsmrAppDependencies>(
      initializeSystemUi: () =>
          SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge),
      onSystemUiError: (error, stackTrace) {
        unawaited(
          logs!
              .record(
                '系统界面模式设置未确认，继续启动',
                level: DeveloperLogLevel.warning,
                error: error,
                stackTrace: stackTrace,
              )
              .catchError((_) {}),
        );
      },
      initializePlayerService: () async {
        stage = '初始化播放器服务';
        await logs!.record('启动阶段：初始化播放器服务');
        await _initializePlayerService();
        await logs!.record('启动阶段：播放器服务已初始化');
      },
      loadDependencies: () async {
        stage = '读取本地数据库';
        final dependencies = await _loadDependencies(logs!)
            .timeout(const Duration(seconds: 30));
        await logs!.record('启动阶段：依赖初始化完成');
        return dependencies;
      },
    );
    runApp(AsmrApp(dependencies: dependencies));
  } catch (error, stackTrace) {
    await logs
        ?.record(
          '启动失败 stage=$stage errorType=${error.runtimeType}',
          level: DeveloperLogLevel.error,
          error: error,
          stackTrace: stackTrace,
        )
        .timeout(const Duration(seconds: 2), onTimeout: () {});
    runApp(
      AsmrStartupError(
        error: error,
        stage: stage,
        logs: logs,
        onRetry: () => _startApplication(existingLogs: logs),
      ),
    );
  }
}

Future<void> _initializePlayerService() async {
  var pending = _playerInitialization;
  if (pending == null) {
    final initialization = JustAudioPlaybackService.initializeProduction();
    _playerInitialization = initialization;
    unawaited(
      initialization.then<void>(
        (_) {},
        onError: (Object _, StackTrace _) {
          if (identical(_playerInitialization, initialization)) {
            _playerInitialization = null;
          }
        },
      ),
    );
    pending = initialization;
  }
  try {
    await pending.timeout(const Duration(seconds: 20));
  } on TimeoutException {
    if (identical(_playerInitialization, pending)) {
      _playerInitialization = null;
    }
    rethrow;
  }
}

Future<AsmrAppDependencies> _loadDependencies(
  DeveloperLogService developerLogs,
) async {
  var pending = _dependencyInitialization;
  if (pending == null) {
    final initialization = createProductionDependencies(
      developerLogs: developerLogs,
    );
    _dependencyInitialization = initialization;
    unawaited(
      initialization.then<void>(
        (_) {},
        onError: (Object _, StackTrace _) {
          if (identical(_dependencyInitialization, initialization)) {
            _dependencyInitialization = null;
          }
        },
      ),
    );
    pending = initialization;
  }
  try {
    return await pending.timeout(const Duration(seconds: 30));
  } on TimeoutException {
    if (identical(_dependencyInitialization, pending)) {
      _dependencyInitialization = null;
    }
    rethrow;
  }
}

class AsmrStartupError extends StatefulWidget {
  const AsmrStartupError({
    super.key,
    required this.error,
    required this.stage,
    required this.onRetry,
    this.logs,
  });

  final Object error;
  final String stage;
  final DeveloperLogService? logs;
  final Future<void> Function() onRetry;

  @override
  State<AsmrStartupError> createState() => _AsmrStartupErrorState();
}

class _AsmrStartupErrorState extends State<AsmrStartupError> {
  bool _retrying = false;

  Future<void> _retry() async {
    setState(() => _retrying = true);
    try {
      await widget.onRetry();
    } on Object catch (error, stackTrace) {
      await recordDeveloperLog(
        widget.logs,
        '启动重试失败',
        level: DeveloperLogLevel.warning,
        error: error,
        stackTrace: stackTrace,
      );
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)
            ?.showSnackBar(SnackBar(content: Text('重试失败：$error')));
      }
    } finally {
      if (mounted) setState(() => _retrying = false);
    }
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    home: Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline),
              const SizedBox(height: 12),
              const Text('应用启动未完成'),
              const SizedBox(height: 8),
              Text('停在：${widget.stage}'),
              const SizedBox(height: 8),
              Text('错误类型：${widget.error.runtimeType}'),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _retrying ? null : _retry,
                child: Text(_retrying ? '正在重试…' : '重试'),
              ),
              if (widget.logs != null)
                Text(
                  '诊断信息已保存在开发者日志中',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
            ],
          ),
        ),
      ),
    ),
  );
}
