import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'i18n.dart';
import 'store.dart';

/// This phone's own choices, the same in all three apps: theme, text size, pop-up messages.
mixin PhonePrefs on ChangeNotifier {
  AppStore get store;

  ThemeMode get themeMode => switch (store.getString('theme')) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };
  Future<void> setThemeMode(ThemeMode m) async {
    await store.setString('theme', m == ThemeMode.light ? 'light' : m == ThemeMode.dark ? 'dark' : 'auto');
    notifyListeners();
  }

  bool get largeText => store.getString('largeText') == '1';
  Future<void> setLargeText(bool v) async {
    await store.setString('largeText', v ? '1' : null);
    notifyListeners();
  }

  /// Unlock the app with fingerprint / face (or the phone's PIN) when it opens
  bool get biometricLock => store.getString('biometric') == '1';
  Future<void> setBiometricLock(bool v) async {
    await store.setString('biometric', v ? '1' : null);
    notifyListeners();
  }

  /// 'en' or 'ur': the language of this app on this phone
  String get lang => Lang.current.value;
  Locale get locale => Lang.locale;
  Future<void> setLang(String v) async {
    await store.setString('lang', v == 'ur' ? 'ur' : null);
    Lang.set(v);
    notifyListeners();
  }

  bool get popups => store.getString('popups') != '0';
  Future<void> setPopups(bool v) async {
    await store.setString('popups', v ? null : '0');
    notifyListeners();
  }

  /// For MaterialApp.builder (all three apps):
  ///  * keeps every screen above the phone's own buttons / gesture bar at the bottom, so no button or text
  ///    ends up under them (newer Android phones draw apps edge to edge);
  ///  * colours that bottom strip and the system bars to match the app;
  ///  * bigger text when the person asked for it in Settings.
  Widget applyTextSize(BuildContext context, Widget? child) {
    final mq = MediaQuery.of(context);
    final t = Theme.of(context);
    final dark = t.brightness == Brightness.dark;
    // while the keyboard is open it already covers the bottom bar: no extra space then
    final bottom = mq.viewInsets.bottom > 0 ? 0.0 : mq.viewPadding.bottom;
    Widget app = MediaQuery(
      data: mq.removePadding(removeBottom: true).removeViewPadding(removeBottom: true).copyWith(
            textScaler: largeText ? const TextScaler.linear(1.15) : mq.textScaler,
          ),
      child: LangScope(lang: Lang.current.value, child: child!),
    );
    app = ColoredBox(
      color: t.colorScheme.surface,
      child: Padding(padding: EdgeInsets.only(bottom: bottom), child: app),
    );
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: t.colorScheme.surface,
        systemNavigationBarDividerColor: Colors.transparent,
        systemNavigationBarIconBrightness: dark ? Brightness.light : Brightness.dark,
      ),
      child: app,
    );
  }
}
