import 'dart:async';

Future<T> runStartupSequence<T>({
  required Future<void> Function() initializeSystemUi,
  required Future<void> Function() initializePlayerService,
  required Future<T> Function() loadDependencies,
  required void Function(Object error, StackTrace stackTrace) onSystemUiError,
}) async {
  try {
    unawaited(
      initializeSystemUi().then<void>((_) {}, onError: onSystemUiError),
    );
  } catch (error, stackTrace) {
    onSystemUiError(error, stackTrace);
  }

  await initializePlayerService();
  return loadDependencies();
}
