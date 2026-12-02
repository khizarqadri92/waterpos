import 'api.dart';
import 'store.dart';

/// Sign-in for shop staff and riders (username + password, and the 6-digit code when two-step sign-in is on).
class StaffSignIn {
  StaffSignIn(this.api, this.store);
  final ApiClient api;
  final AppStore store;

  /// Returns the signed-in user, or throws [MfaNeeded] when a code is still needed.
  Future<Map<String, dynamic>> signIn(String username, String password) async {
    final name = username.trim().toLowerCase();
    final r = Map<String, dynamic>.from(await api.post('/auth/login', {
      'username': name,
      'password': password,
      'device_token': store.getString('device.$name'),
    }) as Map);
    if (r['mfa_required'] != null) {
      throw MfaNeeded(type: '${r['mfa_required']}', challenge: '${r['challenge'] ?? ''}', username: name);
    }
    return _finish(r, name);
  }

  Future<Map<String, dynamic>> verifyCode(MfaNeeded m, String code, {bool trust = true}) async {
    final r = Map<String, dynamic>.from(await api.post('/auth/login/mfa', {'challenge': m.challenge, 'code': code.trim(), 'trust_device': trust}) as Map);
    return _finish(r, m.username);
  }

  Future<Map<String, dynamic>> _finish(Map<String, dynamic> r, String name) async {
    api.token = r['access_token'] as String;
    await store.setToken(api.token);
    if (r['device_token'] != null) await store.setString('device.$name', '${r['device_token']}');
    final user = Map<String, dynamic>.from(r['user'] as Map);
    return user;
  }
}

/// Password was right; the authenticator code is still needed (VERIFY) or must first be set up on the website (SETUP).
class MfaNeeded implements Exception {
  MfaNeeded({required this.type, required this.challenge, required this.username});
  final String type;
  final String challenge;
  final String username;
}
