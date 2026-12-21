const asmrOneApiHosts = {
  'api.asmr.one',
  'api.asmr-100.com',
  'api.asmr-200.com',
  'api.asmr-300.com',
};

bool maySendAsmrOneToken({required String sourceKey, required Uri uri}) =>
    sourceKey == 'asmr-one' &&
    uri.scheme.toLowerCase() == 'https' &&
    asmrOneApiHosts.contains(uri.host.toLowerCase()) &&
    (uri.port == 443 || !uri.hasPort) &&
    uri.userInfo.isEmpty;
