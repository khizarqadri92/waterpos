// Urdu for the three apps.
//
// Each person picks English or اردو in Settings (or on the sign-in screen); it is saved on the phone.
// In Urdu the app turns right-to-left, Urdu letters use the Nastaleeq font, and every English text
// on screen is swapped for its Urdu translation as it is drawn (the [Text] widget below does this
// for the whole app). Names, phone numbers and other data stay as they are. Amounts show as
// "1,250 روپے". The same dictionary is used by the website.
import 'package:flutter/material.dart' as m;
import 'package:flutter/material.dart' hide Text;
import 'package:flutter_localizations/flutter_localizations.dart';

import 'i18n_ur.dart';

/// The language this phone uses for this app: 'en' or 'ur'
class Lang {
  Lang._();
  static final ValueNotifier<String> current = ValueNotifier<String>('en');
  static bool get isUrdu => current.value == 'ur';
  static Locale get locale => Locale(current.value);

  static const List<Locale> supportedLocales = [Locale('en'), Locale('ur')];
  static const List<LocalizationsDelegate<dynamic>> delegates = [
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ];

  static void set(String? lang) {
    final v = lang == 'ur' ? 'ur' : 'en';
    if (current.value != v) {
      _cache.clear();
      current.value = v;
    }
  }
}

/// Puts the language above the screens, so every [Text] redraws when it changes (also `const` ones)
class LangScope extends InheritedWidget {
  const LangScope({super.key, required this.lang, required super.child});
  final String lang;

  static String of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LangScope>()?.lang ?? Lang.current.value;

  @override
  bool updateShouldNotify(LangScope old) => old.lang != lang;
}

// ---------------------------------------------------------------------------------------------
// Translation

class _Template {
  _Template(this.re, this.order, this.out, this.weight);
  final RegExp re;
  final List<int> order;   // which {n} each regex group is
  final String out;
  final int weight;
}

final List<_Template> _templates = () {
  final list = <_Template>[];
  kUrduTemplates.forEach((en, out) {
    final order = <int>[];
    final re = StringBuffer('^');
    var last = 0;
    for (final mt in RegExp(r'\{(\d)\}').allMatches(en)) {
      re.write(RegExp.escape(en.substring(last, mt.start)));
      re.write('(.*?)');
      order.add(int.parse(mt.group(1)!));
      last = mt.end;
    }
    re.write(RegExp.escape(en.substring(last)));
    re.write(r'$');
    list.add(_Template(RegExp(re.toString(), dotAll: true), order, out, en.replaceAll(RegExp(r'\{\d\}'), '').length));
  });
  list.sort((a, b) => b.weight.compareTo(a.weight));   // the most specific sentence wins
  return list;
}();

const _months = {
  'Jan': 'جنوری', 'Feb': 'فروری', 'Mar': 'مارچ', 'Apr': 'اپریل', 'May': 'مئی', 'Jun': 'جون',
  'Jul': 'جولائی', 'Aug': 'اگست', 'Sep': 'ستمبر', 'Oct': 'اکتوبر', 'Nov': 'نومبر', 'Dec': 'دسمبر',
};
const _long = {
  'January': 'جنوری', 'February': 'فروری', 'March': 'مارچ', 'April': 'اپریل', 'June': 'جون', 'July': 'جولائی',
  'August': 'اگست', 'September': 'ستمبر', 'October': 'اکتوبر', 'November': 'نومبر', 'December': 'دسمبر',
  'Monday': 'پیر', 'Tuesday': 'منگل', 'Wednesday': 'بدھ', 'Thursday': 'جمعرات', 'Friday': 'جمعہ',
  'Saturday': 'ہفتہ', 'Sunday': 'اتوار', 'Mon': 'پیر', 'Tue': 'منگل', 'Wed': 'بدھ', 'Thu': 'جمعرات',
  'Fri': 'جمعہ', 'Sat': 'ہفتہ', 'Sun': 'اتوار',
};
const _rupees = 'روپے';
final _money = RegExp(r'(-|−)?(?:\bRs\.?|\bPKR)\s?(-|−)?\s?(\d[\d,]*(?:\.\d+)?)');
final _dayMonth = RegExp(r'\b(\d{1,2})[\s-](Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\b');
final _monthDay = RegExp(r'\b(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\s(\d{1,2}|\d{4})\b');
final _longRe = RegExp('\\b(${_long.keys.join('|')})\\b');
final _ampm = RegExp(r'\b(\d{1,2}:\d{2})\s?(am|AM|pm|PM)\b');
final _dashed = RegExp(r'\b[A-Za-z0-9]+(?:[\-/][A-Za-z0-9]+)+\b');
final _hasLatin = RegExp(r'[A-Za-z]');
final _endPunct = RegExp(r'^(.*?)\s*([:.?!…]+)$', dotAll: true);

/// "Rs 1,250" -> "1,250 روپے", "2 Dec" -> "2 دسمبر"; everything else is left as it is
String _plain(String s) => s
    .replaceAllMapped(_money, (x) => '${x[1] != null || x[2] != null ? '-' : ''}${x[3]} $_rupees')
    .replaceAllMapped(_dayMonth, (x) => '${x[1]} ${_months[x[2]]}')
    .replaceAllMapped(_monthDay, (x) => '${_months[x[1]]} ${x[2]}')
    .replaceAllMapped(_longRe, (x) => _long[x[1]]!)
    .replaceAllMapped(_ampm, (x) => '${x[1]} ${x[2]!.toLowerCase() == 'am' ? 'صبح' : 'شام'}')
    .replaceAllMapped(RegExp(r'(\d{4}|[\u0600-\u06FF]),\s'), (x) => '${x[1]}، ');

/// phone numbers and dates with - or / stay in one piece, left to right, inside Urdu text
String _isolate(String s) => s.replaceAllMapped(_dashed, (x) => RegExp(r'\d').hasMatch(x[0]!) ? '\u2066${x[0]}\u2069' : x[0]!);

String? _lookup(String core, int depth) {
  final hit = kUrduExact[core];
  if (hit != null) return hit;
  final p = _endPunct.firstMatch(core);
  if (p != null) {
    final base = kUrduExact[p[1]];
    if (base != null) return base + p[2]!.replaceAll('.', '۔').replaceAll('?', '؟');
  }
  if (depth < 2) {
    for (final t in _templates) {
      final mt = t.re.firstMatch(core);
      if (mt == null) continue;
      final values = <int, String>{};
      for (var i = 0; i < t.order.length; i++) {
        values[t.order[i]] = mt.group(i + 1) ?? '';
      }
      return t.out.replaceAllMapped(RegExp(r'\{(\d)\}'), (x) {
        final v = values[int.parse(x[1]!)] ?? '';
        return v.isEmpty ? '' : _translate(v, depth + 1);
      });
    }
  }
  return null;
}

final Map<String, String> _cache = {};

String _translate(String text, int depth) {
  if (text.isEmpty) return text;
  final lead = text.length - text.trimLeft().length;
  final trail = text.length - text.trimRight().length;
  if (lead == text.length) return text;
  final core = text.substring(lead, text.length - trail).replaceAll(RegExp(r'\s+'), ' ');
  if (!_hasLatin.hasMatch(core)) return text;
  String? r = depth == 0 ? _cache[core] : null;
  if (r == null) {
    r = _lookup(core, depth) ?? _plain(core);
    if (depth == 0) {
      if (r != core) r = _isolate(r);
      if (_cache.length > 3000) _cache.clear();
      _cache[core] = r;
    }
  }
  return text.substring(0, lead) + r + text.substring(text.length - trail);
}

/// Translate a text into the language this phone uses (unchanged in English)
String tr(String text) => Lang.isUrdu ? _translate(text, 0) : text;

/// Short form for code that builds text itself: `'Saved'.tr`
extension TrString on String {
  String get tr => Lang.isUrdu ? _translate(this, 0) : this;
}

// ---------------------------------------------------------------------------------------------

/// Text that follows the language: used everywhere instead of Flutter's own Text
/// (the apps import material.dart `hide Text` and get this one from water_core).
class Text extends StatelessWidget {
  const Text(
    this.data, {
    super.key,
    this.style,
    this.strutStyle,
    this.textAlign,
    this.textDirection,
    this.locale,
    this.softWrap,
    this.overflow,
    this.textScaler,
    this.maxLines,
    this.semanticsLabel,
    this.textWidthBasis,
    this.textHeightBehavior,
    this.selectionColor,
  });

  final String data;
  final TextStyle? style;
  final StrutStyle? strutStyle;
  final TextAlign? textAlign;
  final TextDirection? textDirection;
  final Locale? locale;
  final bool? softWrap;
  final TextOverflow? overflow;
  final TextScaler? textScaler;
  final int? maxLines;
  final String? semanticsLabel;
  final TextWidthBasis? textWidthBasis;
  final TextHeightBehavior? textHeightBehavior;
  final Color? selectionColor;

  @override
  Widget build(BuildContext context) {
    final urdu = LangScope.of(context) == 'ur';
    return m.Text(
      urdu ? _translate(data, 0) : data,
      style: urdu ? _urduStyle(style) : style,
      strutStyle: strutStyle,
      textAlign: textAlign,
      textDirection: textDirection,
      locale: locale,
      softWrap: softWrap,
      overflow: overflow,
      textScaler: textScaler,
      maxLines: maxLines,
      semanticsLabel: semanticsLabel == null || !urdu ? semanticsLabel : _translate(semanticsLabel!, 0),
      textWidthBasis: textWidthBasis,
      textHeightBehavior: textHeightBehavior,
      selectionColor: selectionColor,
    );
  }
}

/// Urdu letters use the Nastaleeq font (English names and numbers keep DM Sans), and lines are taller
/// because Nastaleeq letters reach far above and below the line
TextStyle _urduStyle(TextStyle? s) => (s ?? const TextStyle()).copyWith(
      fontFamilyFallback: const [kUrduFont],
      height: s?.height == null ? 1.55 : (s!.height! < 1.4 ? 1.4 : s.height),
      letterSpacing: 0,
    );

/// English / اردو, for Settings and the sign-in screens
class LanguageSwitch extends StatelessWidget {
  const LanguageSwitch({super.key, required this.value, required this.onChanged, this.dense = false});
  final String value;
  final ValueChanged<String> onChanged;
  final bool dense;

  @override
  Widget build(BuildContext context) => SegmentedButton<String>(
        showSelectedIcon: false,
        style: dense ? const ButtonStyle(visualDensity: VisualDensity.compact) : null,
        segments: const [
          // the names of the two languages are written in their own language and never translated
          ButtonSegment(value: 'en', label: m.Text('English', textDirection: TextDirection.ltr)),
          ButtonSegment(value: 'ur', label: m.Text('اردو', textDirection: TextDirection.rtl, style: TextStyle(fontFamily: kUrduFont))),
        ],
        selected: {value},
        onSelectionChanged: (s) => onChanged(s.first),
      );
}

/// Font family for Urdu letters (Jameel Noori Nastaleeq, see water_core/fonts)
const String kUrduFont = 'packages/water_core/UrduNastaleeq';
