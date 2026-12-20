bool maySendAsmrOneToken({required String sourceKey, required Uri uri}) =>
    sourceKey == 'asmr-one' &&
    uri.scheme.toLowerCase() == 'https' &&
    uri.host.toLowerCase() == 'api.asmr.one' &&
    (uri.port == 443 || !uri.hasPort) &&
    uri.userInfo.isEmpty;
