import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/remote/japanese_asmr_url_policy.dart';

const _japaneseAsmrBrowserChannel = MethodChannel(
  'com.asmrclient.asmr_client/japanese_asmr_browser',
);

class JapaneseAsmrBrowserException implements Exception {
  const JapaneseAsmrBrowserException();

  @override
  String toString() => '无法打开 Japanese ASMR 页面。';
}

Future<void> openJapaneseAsmrInBrowser(Uri uri) async {
  if (!isJapaneseAsmrPublicPageUri(uri)) {
    throw const JapaneseAsmrBrowserException();
  }
  try {
    await _japaneseAsmrBrowserChannel.invokeMethod<void>(
      'open',
      uri.toString(),
    );
  } on Object {
    throw const JapaneseAsmrBrowserException();
  }
}

Future<bool> verifyJapaneseAsmrChallenge(Uri uri) async {
  if (!isJapaneseAsmrPublicPageUri(uri)) return false;
  try {
    return await _japaneseAsmrBrowserChannel.invokeMethod<bool>(
          'verifyChallenge',
          uri.toString(),
        ) ==
        true;
  } on Object {
    return false;
  }
}

Future<void> openJapaneseAsmrPage(
  BuildContext context,
  Uri uri, {
  Future<void> Function(Uri) launch = openJapaneseAsmrInBrowser,
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (!isJapaneseAsmrPublicPageUri(uri)) {
    return;
  }
  try {
    await launch(uri);
  } on Object {
    if (!context.mounted) return;
    messenger?.showSnackBar(
      SnackBar(
        content: const Text('无法启动系统浏览器'),
        action: SnackBarAction(
          label: '复制链接',
          onPressed: () async {
            try {
              await Clipboard.setData(ClipboardData(text: uri.toString()));
            } on Object {
              if (messenger.mounted) {
                messenger.showSnackBar(const SnackBar(content: Text('复制链接失败')));
              }
            }
          },
        ),
      ),
    );
  }
}
