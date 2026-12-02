import 'package:flutter/material.dart' hide Text;
import 'package:url_launcher/url_launcher.dart';
import 'i18n.dart';

import 'format.dart';
import 'theme.dart';

/// A number with − and + buttons.
class QtyStepper extends StatelessWidget {
  const QtyStepper({super.key, required this.value, required this.onChanged, this.min = 0, this.max = 99});
  final int value;
  final int min;
  final int max;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    Widget btn(IconData i, VoidCallback? f, String tip) => Material(
          color: f == null ? Colors.transparent : t.colorScheme.primary.withOpacity(.10),
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: f,
            child: Tooltip(
              message: tip,
              child: SizedBox(width: 38, height: 38, child: Icon(i, size: 20, color: f == null ? t.disabledColor : t.colorScheme.primary)),
            ),
          ),
        );
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: t.inputDecorationTheme.fillColor, borderRadius: BorderRadius.circular(99)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        btn(Icons.remove_rounded, value > min ? () => onChanged(value - 1) : null, 'One less'),
        SizedBox(width: 38, child: Text('$value', textAlign: TextAlign.center, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700))),
        btn(Icons.add_rounded, value < max ? () => onChanged(value + 1) : null, 'One more'),
      ]),
    );
  }
}

/// A list grouped under date headings (Today, Yesterday, Sat 14 Oct…). Items must be newest first.
class DayGroupedList<T> extends StatelessWidget {
  const DayGroupedList({super.key, required this.items, required this.dateOf, required this.itemBuilder, this.header});
  final List<T> items;
  final DateTime? Function(T) dateOf;
  final Widget Function(BuildContext, T) itemBuilder;
  final List<Widget>? header;

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[...?header];
    String? last;
    for (final it in items) {
      final d = dateOf(it);
      final label = d == null ? '' : dayLabel(d);
      if (label != last) {
        children.add(Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(4, 14, 4, 6),
          child: Text(label.toUpperCase(),
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: .6, color: Theme.of(context).hintColor)),
        ));
        last = label;
      }
      children.add(Padding(padding: const EdgeInsets.only(bottom: 8), child: itemBuilder(context, it)));
    }
    return ListView(padding: const EdgeInsetsDirectional.fromSTEB(14, 8, 14, 24), children: children);
  }
}

/// A small coloured label.
class Tag extends StatelessWidget {
  const Tag(this.text, {super.key, this.color});
  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? Theme.of(context).colorScheme.primary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: c.withOpacity(.11), borderRadius: BorderRadius.circular(99)),
      child: Text(text, style: TextStyle(color: c, fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: .1)),
    );
  }
}

/// Sent → Confirmed → On the way → Delivered
class ProgressSteps extends StatelessWidget {
  const ProgressSteps({super.key, required this.step, this.labels = const ['Ordered', 'Confirmed', 'On the way', 'Delivered']});
  final int step;
  final List<String> labels;

  @override
  Widget build(BuildContext context) {
    final on = Theme.of(context).colorScheme.primary;
    final off = Theme.of(context).dividerColor;
    return Row(children: [
      for (var i = 0; i < labels.length; i++)
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Column(children: [
              Container(height: 5, decoration: BoxDecoration(color: i <= step ? on : off, borderRadius: BorderRadius.circular(9))),
              const SizedBox(height: 4),
              Text(labels[i],
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 11, fontWeight: i <= step ? FontWeight.w700 : FontWeight.w400)),
            ]),
          ),
        ),
    ]);
  }
}

/// Loading / error / empty states.
class StateView extends StatelessWidget {
  const StateView({super.key, this.error, this.onRetry, this.empty});
  final String? error;
  final VoidCallback? onRetry;
  final String? empty;

  @override
  Widget build(BuildContext context) {
    if (error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.wifi_off_rounded, size: 40, color: kWarn),
            const SizedBox(height: 10),
            Text(error!, textAlign: TextAlign.center),
            if (onRetry != null) ...[const SizedBox(height: 12), OutlinedButton(onPressed: onRetry, child: const Text('Try again'))],
          ]),
        ),
      );
    }
    if (empty != null) {
      return Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(empty!, textAlign: TextAlign.center)));
    }
    return const Center(child: CircularProgressIndicator());
  }
}

/// Phone call / WhatsApp / map links.
Future<void> callNumber(String? phone) async {
  if (phone == null || phone.isEmpty) return;
  await launchUrl(Uri(scheme: 'tel', path: phone.replaceAll(RegExp(r'[^\d+]'), '')));
}

Future<void> openWhatsApp(String? phone, [String text = '']) async {
  if (phone == null || phone.isEmpty) return;
  var digits = phone.replaceAll(RegExp(r'\D'), '');
  if (digits.startsWith('0')) digits = '92${digits.substring(1)}';
  await launchUrl(Uri.parse('https://wa.me/$digits${text.isEmpty ? '' : '?text=${Uri.encodeComponent(text)}'}'),
      mode: LaunchMode.externalApplication);
}

Future<void> openMap(String query) async {
  await launchUrl(Uri.parse('https://www.google.com/maps/search/?api=1&query=${Uri.encodeComponent(query)}'),
      mode: LaunchMode.externalApplication);
}

void toast(BuildContext context, String message, {bool error = false}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message), backgroundColor: error ? kBad : null, behavior: SnackBarBehavior.floating));
}

/// A white rounded card with a soft shadow: the basic block of every screen.
class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.onTap, this.color, this.borderColor, this.padding = const EdgeInsets.all(16)});
  final Widget child;
  final VoidCallback? onTap;
  final Color? color;
  final Color? borderColor;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final dark = t.brightness == Brightness.dark;
    final r = BorderRadius.circular(16);
    return Container(
      decoration: BoxDecoration(
        borderRadius: r,
        boxShadow: dark || color != null
            ? null
            : const [
                BoxShadow(color: Color(0x0F101828), blurRadius: 3, offset: Offset(0, 1)),
                BoxShadow(color: Color(0x0A101828), blurRadius: 8, offset: Offset(0, 4)),
              ],
      ),
      child: Material(
        color: color ?? t.colorScheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: r,
          side: borderColor != null ? BorderSide(color: borderColor!, width: 1.4) : dark ? BorderSide(color: t.dividerColor) : BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(onTap: onTap, child: Padding(padding: padding, child: child)),
      ),
    );
  }
}

/// Section title with an optional action on the right
class SectionHeader extends StatelessWidget {
  const SectionHeader(this.title, {super.key, this.trailing, this.subtitle});
  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(2, 18, 2, 10),
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, letterSpacing: -.2)),
            if (subtitle != null) Padding(padding: const EdgeInsets.only(top: 2), child: Text(subtitle!, style: TextStyle(fontSize: 13, color: Theme.of(context).hintColor))),
          ]),
        ),
        if (trailing != null) trailing!,
      ]),
    );
  }
}

/// A figure with an icon: label, big value, small line under it
class KpiTile extends StatelessWidget {
  const KpiTile({super.key, required this.icon, required this.label, required this.value, this.sub, this.tone, this.onTap});
  final IconData icon;
  final String label;
  final String value;
  final String? sub;
  final Color? tone;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = tone ?? Theme.of(context).colorScheme.primary;
    return Panel(
      onTap: onTap,
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(color: c.withOpacity(.12), borderRadius: BorderRadius.circular(10)),
            child: Icon(icon, size: 19, color: c),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(label, maxLines: 2, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Theme.of(context).hintColor))),
        ]),
        const SizedBox(height: 12),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: Text(value, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -.4, color: tone)),
        ),
        if (sub != null) Padding(padding: const EdgeInsets.only(top: 2), child: Text(sub!, style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor))),
      ]),
    );
  }
}

/// Round initials (or an icon) in the shop's colour
class InitialsAvatar extends StatelessWidget {
  const InitialsAvatar(this.name, {super.key, this.size = 42, this.color});
  final String name;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? Theme.of(context).colorScheme.primary;
    final parts = name.trim().split(' ').where((w) => w.isNotEmpty).toList();
    final ini = parts.isEmpty ? '?' : parts.take(2).map((w) => w[0].toUpperCase()).join();
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: c.withOpacity(.12), shape: BoxShape.circle),
      child: Text(ini, style: TextStyle(color: c, fontWeight: FontWeight.w700, fontSize: size * .36)),
    );
  }
}

/// The coloured welcome card at the top of a home screen
class HeroCard extends StatelessWidget {
  const HeroCard({super.key, required this.child, this.color});
  final Widget child;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? Theme.of(context).colorScheme.primary;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color.lerp(c, kInk, .55)!, c],
        ),
        boxShadow: [BoxShadow(color: c.withOpacity(.25), blurRadius: 18, offset: const Offset(0, 8))],
      ),
      child: DefaultTextStyle.merge(style: const TextStyle(color: Colors.white), child: IconTheme.merge(data: const IconThemeData(color: Colors.white), child: child)),
    );
  }
}

/// A row in a list: avatar/icon, title, subtitle, and something on the right
class ListRow extends StatelessWidget {
  const ListRow({super.key, this.leading, required this.title, this.subtitle, this.trailing, this.onTap});
  final Widget? leading;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Panel(
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(children: [
        if (leading != null) ...[leading!, const SizedBox(width: 12)],
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
            if (subtitle != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(subtitle!, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: Theme.of(context).hintColor)),
              ),
          ]),
        ),
        if (trailing != null) ...[const SizedBox(width: 10), trailing!],
      ]),
    );
  }
}
