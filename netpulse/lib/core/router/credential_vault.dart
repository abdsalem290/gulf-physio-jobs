// Zero-trust storage for router admin credentials.
//
// * Default: credentials live only in memory for the current session.
// * "Remember on this device" (opt-in): flutter_secure_storage, which maps to
//   Android Keystore (AES-GCM key in hardware/TEE), iOS Keychain
//   (kSecAttrAccessibleWhenUnlockedThisDeviceOnly: never in backups) and
//   Windows Credential Manager (DPAPI-encrypted, bound to the user account).
// * Credentials are only ever sent to the router's own LAN address and
//   never to any external server; the app has no backend.

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class RouterCredentials {
  RouterCredentials(this.username, this.password);
  final String username;
  final String password;
}

class CredentialVault {
  CredentialVault._();
  static final instance = CredentialVault._();

  static const _storage = FlutterSecureStorage(
    iOptions: IOSOptions(accessibility: KeychainAccessibility.unlocked_this_device),
  );

  final Map<String, RouterCredentials> _session = {};

  String _key(String routerId) => 'router_cred_${routerId.replaceAll(RegExp('[^A-Za-z0-9]'), '_')}';

  Future<RouterCredentials?> get(String routerId) async {
    final mem = _session[routerId];
    if (mem != null) return mem;
    final user = await _storage.read(key: '${_key(routerId)}_u');
    final pass = await _storage.read(key: '${_key(routerId)}_p');
    if (pass == null) return null;
    return _session[routerId] = RouterCredentials(user ?? '', pass);
  }

  Future<void> put(String routerId, RouterCredentials c, {required bool remember}) async {
    _session[routerId] = c;
    if (remember) {
      await _storage.write(key: '${_key(routerId)}_u', value: c.username);
      await _storage.write(key: '${_key(routerId)}_p', value: c.password);
    } else {
      await forget(routerId, sessionToo: false);
    }
  }

  Future<void> forget(String routerId, {bool sessionToo = true}) async {
    if (sessionToo) _session.remove(routerId);
    await _storage.delete(key: '${_key(routerId)}_u');
    await _storage.delete(key: '${_key(routerId)}_p');
  }

  void clearSession() => _session.clear();
}
