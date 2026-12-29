import 'package:flutter/widgets.dart';

import '../../data/translation_service.dart';

class TranslationServiceScope extends InheritedWidget {
  const TranslationServiceScope({
    super.key,
    required this.service,
    required super.child,
  });

  final TranslationService service;

  static TranslationService? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<TranslationServiceScope>()
      ?.service;

  @override
  bool updateShouldNotify(TranslationServiceScope oldWidget) =>
      !identical(service, oldWidget.service);
}

bool containsJapaneseText(String text) =>
    RegExp(r'[\u3040-\u30ff\u31f0-\u31ff]').hasMatch(text);
