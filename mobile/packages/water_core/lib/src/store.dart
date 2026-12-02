import 'package:shared_preferences/shared_preferences.dart';

import 'i18n.dart';

/// What the app remembers on the phone: the shop's address and the sign-in.
/// Each app uses its own [prefix], so the three apps never mix their sign-ins.
class AppStore {
  AppStore._(this._p, this.prefix);
  final SharedPreferences _p;
  final String prefix;

  static Future<AppStore> open(String prefix) async {
    final s = AppStore._(await SharedPreferences.getInstance(), prefix);
    Lang.set(s.getString('lang'));   // English or Urdu, as chosen on this phone
    return s;
  }

  String? get serverUrl => _p.getString('$prefix.server');
  Future<void> setServerUrl(String v) => _p.setString('$prefix.server', normaliseAddress(v));

  Future<void> clearServer() => _p.remove('$prefix.server');

  String? get token => _p.getString('$prefix.token');
  Future<void> setToken(String? v) => v == null ? _p.remove('$prefix.token') : _p.setString('$prefix.token', v);

  String? getString(String key) => _p.getString('$prefix.$key');
  Future<void> setString(String key, String? v) => v == null ? _p.remove('$prefix.$key') : _p.setString('$prefix.$key', v);

  /// "13-202-16-230.sslip.io" -> "https://13-202-16-230.sslip.io"; "192.168.1.5:8090" -> "http://192.168.1.5:8090"
  static String normaliseAddress(String v) {
    var s = v.trim();
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    if (s.endsWith('/my')) s = s.substring(0, s.length - 3);
    if (!s.startsWith('http://') && !s.startsWith('https://')) {
      final local = s.startsWith('localhost') || s.startsWith('127.') || s.startsWith('10.') || s.startsWith('192.168.');
      s = '${local ? 'http' : 'https'}://$s';
    }
    return s;
  }
}
