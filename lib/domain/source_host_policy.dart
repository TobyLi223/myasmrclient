bool isJapaneseAsmrHost(Uri uri) {
  final host = uri.host.toLowerCase();
  return host == 'japaneseasmr.com' || host.endsWith('.japaneseasmr.com');
}

bool isJapaneseAsmrSharedMediaHost(Uri uri) {
  final host = uri.host.toLowerCase();
  return host == 'pic.weeabo0.xyz' ||
      host == 'weeab0o.xyz' ||
      host.endsWith('.weeab0o.xyz');
}

bool isJapaneseAsmrRefererHost(Uri uri) {
  return isJapaneseAsmrHost(uri) || isJapaneseAsmrSharedMediaHost(uri);
}
