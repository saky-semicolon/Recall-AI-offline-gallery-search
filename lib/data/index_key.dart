import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// The index's encryption key, guarded by Android Keystore or the iOS Keychain.
class IndexKey {
  static const _name = 'index_key';
  static const _storage = FlutterSecureStorage(
    iOptions: IOSOptions(
      // Readable by background indexing once the phone has been unlocked, and
      // never copied to another device or a backup.
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
  );

  static Future<String?> read() => _storage.read(key: _name);

  /// Creates and stores a fresh 256-bit key, replacing any other.
  static Future<String> create() async {
    final random = Random.secure();
    final key = [
      for (var i = 0; i < 32; i++)
        random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
    await _storage.write(key: _name, value: key);
    if (await _storage.read(key: _name) != key) {
      throw StateError('The secure key store did not keep the key');
    }
    return key;
  }

  static Future<void> delete() => _storage.deleteAll();
}
