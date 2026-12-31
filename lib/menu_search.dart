// v129 — جستجوی منوی کناری (فایل مشترک اندروید و ویندوز). فقط بین گزینه‌هایی می‌گردد که همین کاربر در منو دارد
// (منو قبلاً با مجوزها فیلتر شده)، به‌علاوهٔ بخش‌های اصلی و راهنمای تصویری هر بخش.
import 'package:flutter/material.dart';

import 'edition.dart' show FeatureGate;
import 'guide.dart' show GuideScreen, kGuideTopics;
import 'guide_model.dart' show GuideTopic;
import 'tech_features.dart' show TechGate;

/// یکسان‌سازی برای جستجو: ی/ک عربی، نیم‌فاصله، کشیده، «آ» و همزه، ارقام فارسی.
String menuNorm(String s) {
  const String fa = '۰۱۲۳۴۵۶۷۸۹';
  String o = s.toLowerCase();
  const Map<String, String> m = <String, String>{'ي': 'ی', 'ك': 'ک', '\u200c': ' ', 'ـ': '', 'آ': 'ا', 'أ': 'ا', 'إ': 'ا', 'ؤ': 'و', 'ئ': 'ی', 'ۀ': 'ه', 'ة': 'ه', 'ٔ': ''};
  m.forEach((String a, String b) => o = o.replaceAll(a, b));
  for (int i = 0; i < 10; i++) {
    o = o.replaceAll(fa[i], '$i');
  }
  return o.replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// همهٔ واژه‌های [q] در [text] هستند؟ فاصله و نیم‌فاصله مهم نیست («طرف حساب» = «طرف‌حساب» = «طرفحساب»).
bool menuMatches(String q, String text) {
  final String hay = menuNorm(text), tight = hay.replaceAll(' ', '');
  final String nq = menuNorm(q);
  if (nq.isEmpty) return true;
  return nq.split(' ').every((String w) => hay.contains(w) || tight.contains(w));
}

String _plain(Widget? w) => w is Text ? (w.data ?? '') : '';

/// متن قابل جستجوی یک ردیف منو (عنوان + زیرعنوان)؛ null = ردیف نیست (سرتیتر، جداکننده).
String? menuItemText(Widget w) {
  Widget x = w;
  if (x is FeatureGate) x = x.child;
  if (x is TechGate) x = x.child;
  if (x is ListTile) return '${_plain(x.title)} ${_plain(x.subtitle)}';
  return null;
}

/// واژه‌های هم‌معنی برای گزینه‌هایی که کاربر با نام دیگری دنبالشان می‌گردد.
const Map<String, String> kMenuSynonyms = <String, String>{
  'خرید': 'فاکتور خرید باسکول فروشنده بار چک‌لیست خرید',
  'فروش': 'فاکتور فروش خریدار مشتری صادرات چک‌لیست مدارک صادراتی',
  'موجودی': 'انبار کالا لات مانده',
  'انبار': 'موجودی کالا لات مانده',
};

/// نتیجهٔ جستجو: اول آن‌ها که عنوانشان می‌خورد، بعد بقیه. [items] = ردیف‌های منوی همین کاربر.
List<Widget> searchMenu(String q, List<Widget> items) {
  final List<Widget> byTitle = <Widget>[], rest = <Widget>[];
  for (final Widget w in items) {
    final String? t = menuItemText(w);
    if (t == null) continue;
    final Widget x = w is FeatureGate ? w.child : (w is TechGate ? w.child : w);
    final String title = x is ListTile ? _plain(x.title) : '';
    if (menuMatches(q, title)) {
      byTitle.add(w);
    } else if (menuMatches(q, '$t ${kMenuSynonyms[title.trim()] ?? ''}')) {
      rest.add(w);
    }
  }
  return <Widget>[...byTitle, ...rest];
}

List<GuideTopic> searchGuides(String q) => menuNorm(q).length < 2
    ? const <GuideTopic>[]
    : kGuideTopics.where((GuideTopic t) => menuMatches(q, '${t.title} ${t.keywords.join(' ')}')).take(8).toList();

/// کادر جستجو بالای منو + منوی عادی؛ با نوشتن، به‌جای منو نتیجه‌ها می‌آید.
class SearchableMenu extends StatefulWidget {
  final List<Widget> items; // ردیف‌های خام منو (قبل از پین / «سایر»)
  final List<Widget> tabs; // بخش‌های اصلی (خانه، خرید، فروش، …)
  final List<Widget> Function() menu; // منوی چیده‌شدهٔ عادی
  final void Function(Widget screen) open;
  final bool autofocus;
  const SearchableMenu({super.key, this.autofocus = false, required this.items, required this.tabs, required this.menu, required this.open});

  @override
  State<SearchableMenu> createState() => _SearchableMenuState();
}

class _SearchableMenuState extends State<SearchableMenu> {
  final TextEditingController _c = TextEditingController();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  List<Widget> _results(BuildContext context) {
    final String q = _c.text;
    final List<Widget> hits = searchMenu(q, <Widget>[...widget.tabs, ...widget.items]);
    final List<GuideTopic> guides = searchGuides(q);
    final TextStyle hint = TextStyle(fontSize: 12, color: Theme.of(context).hintColor);
    return <Widget>[
      ...hits,
      if (guides.isNotEmpty) ...<Widget>[
        const Divider(height: 1),
        Padding(padding: const EdgeInsets.fromLTRB(16, 10, 16, 2), child: Text('در راهنمای برنامه', style: hint)),
        for (final GuideTopic t in guides)
          ListTile(
            leading: const Icon(Icons.help_outline),
            title: Text(t.title),
            subtitle: Text(t.where, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5)),
            onTap: () => widget.open(GuideScreen(topic: t)),
          ),
      ],
      if (hits.isEmpty && guides.isEmpty)
        Padding(padding: const EdgeInsets.all(24), child: Text('چیزی پیدا نشد. واژهٔ دیگری بنویسید.', textAlign: TextAlign.center, style: hint)),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final bool on = _c.text.trim().isNotEmpty;
    return Column(children: <Widget>[
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        child: TextField(
          key: const ValueKey<String>('menu_search'),
          controller: _c,
          autofocus: widget.autofocus,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            isDense: true,
            hintText: 'جستجو در منو',
            prefixIcon: const Icon(Icons.search, size: 20),
            suffixIcon: _c.text.isEmpty ? null : IconButton(tooltip: 'پاک کردن', icon: const Icon(Icons.close, size: 18), onPressed: () => setState(_c.clear)),
            border: const OutlineInputBorder(),
          ),
          onChanged: (_) => setState(() {}),
        ),
      ),
      Expanded(
        child: Material(
          type: MaterialType.transparency,
          clipBehavior: Clip.hardEdge,
          child: ListView(key: ValueKey<bool>(on), padding: EdgeInsets.zero, children: on ? _results(context) : widget.menu()),
        ),
      ),
    ]);
  }
}
