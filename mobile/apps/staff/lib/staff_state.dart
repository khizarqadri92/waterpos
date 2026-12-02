import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:water_core/water_core.dart';

/// The signed-in person, the branch, the bell. Screens load their own data.
class StaffState extends ChangeNotifier with PhonePrefs {
  StaffState(this.store) : api = ApiClient(baseUrl: store.serverUrl ?? '', token: store.token);

  @override
  final AppStore store;
  final ApiClient api;
  late final StaffSignIn auth = StaffSignIn(api, store);

  Map<String, dynamic>? shop;
  Map<String, dynamic>? user;
  Map<String, dynamic>? branch;
  Map<String, dynamic>? notes;
  int _lastNote = -1;
  String? notice;
  int dataVersion = 0;                 // bumped after a sale, payment… so open screens reload

  int get branchId => int0(branch?['branch_id']);

  /// After the profile is saved: show the new name everywhere
  Future<void> updateUser(Map<String, dynamic> changes) async {
    if (user == null) return;
    user = {...user!, ...changes};
    await store.setString('user', jsonEncode(user));
    notifyListeners();
  }
  bool get isOwner => user?['role'] == 'OWNER';
  int get unread => int0(notes?['unread']);

  /// Same rule as the website: the owner can do everything, others need the permission.
  bool can(List<String> codes) {
    if (user == null) return false;
    if (isOwner) return true;
    final perms = ((user!['permissions'] as List?) ?? const []).map((e) => '$e').toSet();
    return codes.any(perms.contains);
  }

  Future<void> start() async {
    await loadShop();
    final u = store.getString('user');
    final b = store.getString('branch');
    if (store.token != null && u != null) {
      user = Map<String, dynamic>.from(jsonDecode(u) as Map);
      branch = b == null ? null : Map<String, dynamic>.from(jsonDecode(b) as Map);
      notifyListeners();
    }
  }

  Future<void> loadShop() async {
    if (store.serverUrl == null) return;
    try {
      shop = Map<String, dynamic>.from(await api.get('/public/company') as Map);
      notifyListeners();
    } catch (_) {}
  }

  Future<void> setServer(String url) async {
    await store.setServerUrl(url);
    api.baseUrl = store.serverUrl!;
    await loadShop();
    notifyListeners();
  }

  Future<void> changeShop() async {
    await signOut();
    await store.clearServer();
    shop = null;
    notifyListeners();
  }

  Future<void> signedIn(Map<String, dynamic> u) async {
    user = u;
    await store.setString('user', jsonEncode(u));
    final branches = (u['branches'] as List?) ?? const [];
    if (branches.length == 1) await pickBranch(Map<String, dynamic>.from(branches.first as Map));
    notifyListeners();
  }

  Future<void> pickBranch(Map<String, dynamic> b) async {
    branch = b;
    await store.setString('branch', jsonEncode(b));
    _lastNote = -1;
    notes = null;
    notifyListeners();
  }

  Future<void> switchBranch() async {
    await store.setString('branch', null);
    branch = null;
    notifyListeners();
  }

  Future<void> signOut() async {
    api.token = null;
    await store.setToken(null);
    await store.setString('user', null);
    await store.setString('branch', null);
    user = null;
    branch = null;
    notes = null;
    notifyListeners();
  }

  void changed() {
    dataVersion++;
    notifyListeners();
  }

  /// The golden bell: rider deliveries, customer-app orders and payments
  Future<void> pollBell() async {
    if (branch == null || !can(['deliveries.view', 'riders.settle', 'billing.view'])) return;
    try {
      notes = Map<String, dynamic>.from(await api.get('/branches/$branchId/notifications') as Map);
      final items = (notes?['items'] as List?) ?? const [];
      final top = items.isEmpty ? 0 : int0((items.first as Map)['id']);
      if (_lastNote >= 0 && top > _lastNote) {
        final n = items.first as Map;
        if (popups) notice = '${n['title']}${n['body'] != null ? ': ${n['body']}' : ''}';
        dataVersion++;
      }
      _lastNote = top;
      notifyListeners();
    } on ApiException catch (e) {
      if (e.signedOut) await signOut();
    }
  }

  String? takeNotice() {
    final n = notice;
    notice = null;
    return n;
  }

  Future<void> markRead() async {
    try {
      await api.post('/branches/$branchId/notifications/read', {'up_to': null});
      notes?['unread'] = 0;
      notifyListeners();
    } catch (_) {}
  }
}
