import 'package:flutter_secure_storage/flutter_secure_storage.dart';

abstract interface class AccountTokenStore {
  Future<String?> readToken();
  Future<void> saveToken(String token);
  Future<void> clear();
}

class AccountSessionStore implements AccountTokenStore {
  AccountSessionStore({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  static const _tokenKey = 'asmr-one.session-token';
  final FlutterSecureStorage _storage;

  @override
  Future<String?> readToken() => _storage.read(key: _tokenKey);
  @override
  Future<void> saveToken(String token) =>
      _storage.write(key: _tokenKey, value: token);
  @override
  Future<void> clear() => _storage.delete(key: _tokenKey);
}
