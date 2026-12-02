import 'package:flutter/material.dart';

import 'i18n.dart';

/// The shop's colour (Settings > Company > Theme) as a Flutter colour.
Color brandColor(String? theme) {
  switch (theme) {
    case 'ocean':
      return const Color(0xFF1D4ED8);
    case 'teal':
      return const Color(0xFF0F766E);
    case 'emerald':
      return const Color(0xFF047857);
    case 'indigo':
      return const Color(0xFF4338CA);
    case 'violet':
      return const Color(0xFF6D28D9);
    case 'rose':
      return const Color(0xFFBE123C);
    case 'amber':
      return const Color(0xFFB45309);
    case 'slate':
      return const Color(0xFF334155);
    default:
      return const Color(0xFF0E7490); // aqua
  }
}

// fixed colours used across the apps
const kInk = Color(0xFF0B2530);       // deep teal-black (headers, hero)
const kGold = Color(0xFFF4C542);
const kOk = Color(0xFF0F9D58);
const kWarn = Color(0xFFD97706);
const kBad = Color(0xFFDC2626);
const kFont = 'packages/water_core/DMSans';

/// One design for all three apps: calm light surfaces, the shop's colour for actions, DM Sans type.
ThemeData buildTheme(Color seed, Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme = ColorScheme.fromSeed(seedColor: seed, brightness: brightness).copyWith(
    primary: dark ? Color.lerp(seed, Colors.white, .35) : seed,
    surface: dark ? const Color(0xFF131C2B) : Colors.white,
    outlineVariant: dark ? const Color(0xFF243246) : const Color(0xFFE6E9EE),
  );
  final ground = dark ? const Color(0xFF0B1220) : const Color(0xFFF4F6F9);
  final ink = dark ? const Color(0xFFE7ECF3) : const Color(0xFF101828);
  final soft = dark ? const Color(0xFF94A3B8) : const Color(0xFF667085);
  final fill = dark ? const Color(0xFF1A2536) : const Color(0xFFF2F4F7);
  final radius = BorderRadius.circular(14);
  final urdu = Lang.isUrdu;

  final base = ThemeData(useMaterial3: true, colorScheme: scheme, brightness: brightness, fontFamily: kFont, fontFamilyFallback: const [kUrduFont]);
  final text = base.textTheme.apply(bodyColor: ink, displayColor: ink).copyWith(
        headlineSmall: base.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -.3, color: ink),
        titleLarge: base.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -.2, color: ink),
        titleMedium: base.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600, color: ink),
      );

  return base.copyWith(
    scaffoldBackgroundColor: ground,
    hintColor: soft,
    dividerColor: scheme.outlineVariant,
    textTheme: text,
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      foregroundColor: ink,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: .6,
      shadowColor: Colors.black26,
      centerTitle: false,
      titleTextStyle: TextStyle(fontFamily: kFont, fontFamilyFallback: const [kUrduFont], fontSize: 18, fontWeight: FontWeight.w700, color: ink),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      // Urdu (Nastaleeq) letters are much taller: a higher bar so the names under the icons show in full
      height: urdu ? 86 : 68,
      indicatorColor: scheme.primary.withOpacity(dark ? .22 : .12),
      labelTextStyle: WidgetStateProperty.resolveWith((s) => TextStyle(
            fontFamily: kFont,
            fontFamilyFallback: const [kUrduFont],
            fontSize: urdu ? 12.5 : 12,
            height: urdu ? 1.25 : null,
            fontWeight: s.contains(WidgetState.selected) ? FontWeight.w700 : FontWeight.w500,
            color: s.contains(WidgetState.selected) ? scheme.primary : soft,
          )),
      iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(color: s.contains(WidgetState.selected) ? scheme.primary : soft)),
    ),
    drawerTheme: DrawerThemeData(backgroundColor: scheme.surface, surfaceTintColor: Colors.transparent, width: 300),
    listTileTheme: ListTileThemeData(
      iconColor: soft,
      shape: RoundedRectangleBorder(borderRadius: radius),
      selectedColor: scheme.primary,
      selectedTileColor: scheme.primary.withOpacity(.08),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: fill,
      isDense: false,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: OutlineInputBorder(borderRadius: radius, borderSide: BorderSide.none),
      enabledBorder: OutlineInputBorder(borderRadius: radius, borderSide: BorderSide.none),
      focusedBorder: OutlineInputBorder(borderRadius: radius, borderSide: BorderSide(color: scheme.primary, width: 1.6)),
      errorBorder: OutlineInputBorder(borderRadius: radius, borderSide: const BorderSide(color: kBad)),
      labelStyle: TextStyle(color: soft),
      hintStyle: TextStyle(color: soft),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(64, 52),
        shape: RoundedRectangleBorder(borderRadius: radius),
        textStyle: const TextStyle(fontFamily: kFont, fontSize: 16, fontWeight: FontWeight.w700),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(64, 48),
        shape: RoundedRectangleBorder(borderRadius: radius),
        side: BorderSide(color: scheme.outlineVariant),
        foregroundColor: ink,
        textStyle: const TextStyle(fontFamily: kFont, fontSize: 15, fontWeight: FontWeight.w600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(textStyle: const TextStyle(fontFamily: kFont, fontSize: 15, fontWeight: FontWeight.w600)),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: scheme.surface,
      selectedColor: scheme.primary.withOpacity(.14),
      side: BorderSide(color: scheme.outlineVariant),
      shape: const StadiumBorder(),
      labelStyle: TextStyle(fontFamily: kFont, fontWeight: FontWeight.w600, color: ink),
      showCheckmark: false,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: radius)),
        textStyle: const WidgetStatePropertyAll(TextStyle(fontFamily: kFont, fontWeight: FontWeight.w600)),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: dark ? const Color(0xFF243246) : kInk,
      contentTextStyle: const TextStyle(fontFamily: kFont, color: Colors.white, fontWeight: FontWeight.w500),
      shape: RoundedRectangleBorder(borderRadius: radius),
    ),
    bottomSheetTheme: BottomSheetThemeData(backgroundColor: scheme.surface, surfaceTintColor: Colors.transparent, showDragHandle: true),
  );
}
