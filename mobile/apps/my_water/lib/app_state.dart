import 'package:flutter/foundation.dart';
import 'package:water_core/water_core.dart';

/// Everything the screens share: the server, the sign-in and the customer's data.
class AppState extends ChangeNotifier with PhonePrefs {
  AppState(this.store) : api = ApiClient(baseUrl: store.serverUrl ?? '', token: store.token);

  @override
  final AppStore store;
  final ApiClient api;

  Map<String, dynamic>? shop;          // public company info: name, theme, phone, logo
  Map<String, dynamic>? home;          // everything on the customer's screens
  String? error;
  bool loading = false;
  int _lastNote = -1;
  String? newNotice;                   // shown once as a banner when something new arrives

  Future<void> setServer(String url) async {
    await store.setServerUrl(url);
    api.baseUrl = store.serverUrl!;
    shop = null;
    await loadShop();
    notifyListeners();
  }

  /// "Another shop?": forget the address and the sign-in
  Future<void> changeShop() async {
    await store.clearServer();
    await store.setToken(null);
    api.token = null;
    shop = null;
    home = null;
    notifyListeners();
  }

  Future<void> loadShop() async {
    if (store.serverUrl == null) return;
    try {
      shop = Map<String, dynamic>.from(await api.get('/public/company') as Map);
      notifyListeners();
    } catch (_) {/* the sign-in screen shows the problem */}
  }

  Future<void> signIn(String phone, String pin) async {
    final r = await api.post('/customer/login', {'phone': phone, 'pin': pin}) as Map;
    api.token = r['access_token'] as String;
    await store.setToken(api.token);
    _lastNote = -1;
    notifyListeners();
    await refresh();
  }

  Future<void> signOut() async {
    api.token = null;
    await store.setToken(null);
    home = null;
    notifyListeners();
  }

  Future<void> refresh() async {
    if (api.token == null) return;
    loading = home == null;
    try {
      final h = Map<String, dynamic>.from(await api.get('/customer/home') as Map);
      final notes = (h['notifications']?['items'] as List?) ?? const [];
      final top = notes.isEmpty ? 0 : int0((notes.first as Map)['id']);
      if (popups && _lastNote >= 0 && top > _lastNote) {
        final n = notes.first as Map;
        newNotice = '${n['title']}${n['body'] != null ? '  ${n['body']}' : ''}';
      }
      _lastNote = top;
      home = h;
      error = null;
    } on ApiException catch (e) {
      if (e.signedOut) {
        await signOut();
        error = 'Please sign in again.';
      } else {
        error = e.message;
      }
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  String? takeNotice() {
    final n = newNotice;
    newNotice = null;
    return n;
  }

  Future<void> markNotificationsRead() async {
    try {
      await api.post('/customer/notifications/read');
      if (home != null) {
        (home!['notifications'] as Map)['unread'] = 0;
        notifyListeners();
      }
    } catch (_) {}
  }

  // shortcuts used by many screens
  List<Map<String, dynamic>> list(String key) =>
      ((home?[key] as List?) ?? const []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
  Map<String, dynamic> get customer => Map<String, dynamic>.from((home?['customer'] as Map?) ?? const {});
  Map<String, dynamic> get shopInfo => Map<String, dynamic>.from((home?['shop'] as Map?) ?? const {});
  int get unread => int0(home?['notifications']?['unread']);
  bool get hasKhata => (customer['khata'] ?? 'PAY_NOW') != 'PAY_NOW';
}
