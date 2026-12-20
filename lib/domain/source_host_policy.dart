bool isJapaneseAsmrHost(Uri uri) {
  final host = uri.host.toLowerCase();
  return host == 'japaneseasmr.com' || host.endsWith('.japaneseasmr.com');
}

bool isJapaneseAsmrRefererHost(Uri uri) {
  final host = uri.host.toLowerCase();
  return host == 'japaneseasmr.com' ||
      host == 'weeab0o.xyz' ||
      host.endsWith('.weeab0o.xyz');
}
