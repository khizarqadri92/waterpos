import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:water_core/water_core.dart';

/// The rider's session and today's work, shared by all screens.
class RiderState extends ChangeNotifier with PhonePrefs {
  RiderState(this.store) : api = ApiClient(baseUrl: store.serverUrl ?? '', token: store.token);

  @override
  final AppStore store;
  final ApiClient api;
  late final StaffSignIn auth = StaffSignIn(api, store);

  Map<String, dynamic>? shop;
  Map<String, dynamic>? user;
  Map<String, dynamic>? branch;
  List<Map<String, dynamic>> orders = [];
  Map<String, dynamic>? me;                 // full / empties on the vehicle, cash with the rider
  Map<String, dynamic>? notes;              // my notifications
  String? error;
  bool loaded = false;
  Set<int>? _seenAssigned;
  int _lastNote = -1;
  String? notice;

  int get branchId => int0(branch?['branch_id']);
  List<Map<String, dynamic>> get todo => orders.where((o) => o['status'] == 'ASSIGNED').toList();
  List<Map<String, dynamic>> get done => orders.where((o) => o['status'] != 'ASSIGNED').toList();
  int get unread => int0(notes?['unread']);

  /// App start: the shop's name and colour, and the saved sign-in
  Future<void> start() async {
    await loadShop();
    final saved = store.getString('user');
    final b = store.getString('branch');
    if (store.token != null && saved != null) {
      user = Map<String, dynamic>.from(jsonDecode(saved) as Map);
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

  /// After the password (and code): keep the user; one branch opens by itself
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
    _seenAssigned = null;
    _lastNote = -1;
    notifyListeners();
  }

  /// After the profile is saved: show the new name everywhere
  Future<void> updateUser(Map<String, dynamic> changes) async {
    if (user == null) return;
    user = {...user!, ...changes};
    await store.setString('user', jsonEncode(user));
    notifyListeners();
  }

  Future<void> switchBranch() async {
    await store.setString('branch', null);
    branch = null;
    loaded = false;
    notifyListeners();
  }

  Future<void> signOut() async {
    api.token = null;
    await store.setToken(null);
    await store.setString('user', null);
    await store.setString('branch', null);
    user = null;
    branch = null;
    orders = [];
    me = null;
    loaded = false;
    notifyListeners();
  }

  Future<void> refresh() async {
    if (branch == null) return;
    try {
      final r = await Future.wait([
        api.get('/branches/$branchId/deliveries'),
        api.get('/branches/$branchId/riders'),
        api.get('/branches/$branchId/my-notifications'),
      ]);
      orders = ((r[0] as List?) ?? const []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
      final riders = (r[1] as List?) ?? const [];
      me = riders.isEmpty ? null : Map<String, dynamic>.from(riders.first as Map);
      notes = Map<String, dynamic>.from(r[2] as Map);

      // tell the rider when something new comes in
      final assigned = todo.map((o) => int0(o['order_id'])).toSet();
      final items = (notes?['items'] as List?) ?? const [];
      final top = items.isEmpty ? 0 : int0((items.first as Map)['id']);
      if (_seenAssigned != null) {
        final fresh = assigned.difference(_seenAssigned!).length;
        final newest = items.isEmpty ? null : items.first as Map;
        if (!popups) {
          // pop-ups switched off in Settings: the bell still counts them
        } else if (_lastNote >= 0 && top > _lastNote && newest != null && newest['kind'] != 'NEW_ORDER') {
          notice = '${newest['title']}${newest['body'] != null ? ': ${newest['body']}' : ''}';
        } else if (fresh > 0) {
          notice = '$fresh new order${fresh == 1 ? '' : 's'} for you';
        }
      }
      _seenAssigned = assigned;
      _lastNote = top;
      error = null;
      loaded = true;
    } on ApiException catch (e) {
      if (e.signedOut) {
        await signOut();
      } else {
        error = e.message;
      }
    } finally {
      notifyListeners();
    }
  }

  String? takeNotice() {
    final n = notice;
    notice = null;
    return n;
  }

  Future<void> markRead() async {
    try {
      await api.post('/branches/$branchId/my-notifications/read');
      notes?['unread'] = 0;
      notifyListeners();
    } catch (_) {}
  }
}
