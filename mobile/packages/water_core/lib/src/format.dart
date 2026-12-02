import 'i18n.dart';
import 'package:intl/intl.dart';

final _money = NumberFormat('#,##0', 'en_US');

/// 1234.5 -> "Rs 1,235"
String rs(dynamic n) => Lang.isUrdu ? '${_money.format(num0(n).round())} روپے' : 'Rs ${_money.format(num0(n).round())}';

/// Numbers arrive as numbers or strings ("1250.00").
num num0(dynamic v) {
  if (v == null) return 0;
  if (v is num) return v;
  return num.tryParse('$v') ?? 0;
}

int int0(dynamic v) => num0(v).toInt();

DateTime? parseTime(dynamic v) {
  if (v == null) return null;
  final s = '$v';
  // a plain date: read it as a local day, not UTC midnight
  if (s.length == 10) {
    final p = s.split('-');
    if (p.length == 3) return DateTime(int.parse(p[0]), int.parse(p[1]), int.parse(p[2]));
  }
  return DateTime.tryParse(s)?.toLocal();
}

/// "17 Oct"
String dayShort(dynamic v) {
  final d = parseTime(v);
  return d == null ? '' : DateFormat('d MMM').format(d);
}

/// "17 Oct, 5:24 pm"
String when(dynamic v) {
  final d = parseTime(v);
  return d == null ? '' : DateFormat('d MMM, h:mm a').format(d).replaceAll('AM', 'am').replaceAll('PM', 'pm');
}

/// "Today", "Yesterday", "Sat, 14 Oct"
String dayLabel(DateTime d) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final that = DateTime(d.year, d.month, d.day);
  final diff = today.difference(that).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Yesterday';
  return DateFormat(d.year == now.year ? 'EEE, d MMM' : 'EEE, d MMM y').format(d);
}

/// "yyyy-mm-dd" for today + [plusDays]
String isoDay([int plusDays = 0]) => DateFormat('yyyy-MM-dd').format(DateTime.now().add(Duration(days: plusDays)));

/// Balance in words: owes / advance / clear
({String text, int tone}) balanceText(dynamic b) {
  final n = num0(b);
  if (n > 0.5) return (text: 'You owe ${rs(n)}', tone: 1);
  if (n < -0.5) return (text: 'Advance ${rs(-n)}', tone: 2);
  return (text: 'Account clear', tone: 0);
}
