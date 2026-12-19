// v127: «راهنمای تصویری» — دکمهٔ راهنما در نوار بالای هر صفحه، صفحهٔ آموزش هر بخش
// (نمودار جریان کار، تصویر نمونهٔ صفحه با شماره‌گذاری، گام‌ها، فیلدها، نکته‌ها و پرسش‌های رایج)
// و «مرکز راهنما» با جستجو در همهٔ بخش‌ها. محتوا در guide_topics_*.dart است.
import 'package:flutter/material.dart';

import 'guide_model.dart';
import 'guide_topics_start.dart';
import 'guide_topics_trade.dart';
import 'guide_topics_stock.dart';
import 'guide_topics_process.dart';
import 'guide_topics_money.dart';
import 'guide_topics_accounting.dart';
import 'guide_topics_admin.dart';
import 'guide_topics_fx.dart';

export 'guide_model.dart';

/// همهٔ بخش‌های راهنما
final List<GuideTopic> kGuideTopics = <GuideTopic>[
  ...kGuideTopicsStart,
  ...kGuideTopicsTrade,
  ...kGuideTopicsStock,
  ...kGuideTopicsProcess,
  ...kGuideTopicsMoney,
  ...kGuideTopicsAccounting,
  ...kGuideTopicsFx,
  ...kGuideTopicsAdmin,
];

final Map<String, GuideTopic> _byId = <String, GuideTopic>{for (final GuideTopic t in kGuideTopics) t.id: t};

GuideTopic? guideTopic(String id) => _byId[id];

/// صفحهٔ راهنمای یک بخش را باز می‌کند؛ اگر شناسه پیدا نشود «مرکز راهنما» باز می‌شود.
Future<void> openGuide(BuildContext context, [String? id]) {
  final GuideTopic? t = id == null ? null : _byId[id];
  return Navigator.push(
    context,
    MaterialPageRoute<void>(builder: (_) => t == null ? const GuideCenterScreen() : GuideScreen(topic: t)),
  );
}

/// دکمهٔ «راهنمای این بخش» برای actions نوار بالای صفحه
class GuideButton extends StatelessWidget {
  final String topicId;
  const GuideButton(this.topicId, {super.key});

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: 'راهنمای این بخش',
        icon: const Icon(Icons.help_outline),
        onPressed: () => openGuide(context, topicId),
      );
}

// ───────────────────────────── مرکز راهنما ─────────────────────────────

class GuideCenterScreen extends StatefulWidget {
  const GuideCenterScreen({super.key});
  @override
  State<GuideCenterScreen> createState() => _GuideCenterScreenState();
}

class _GuideCenterScreenState extends State<GuideCenterScreen> {
  String _q = '';

  static String _norm(String s) =>
      s.replaceAll('ي', 'ی').replaceAll('ك', 'ک').replaceAll('‌', ' ').replaceAll('ـ', '').toLowerCase().trim();

  bool _match(GuideTopic t) {
    if (_q.isEmpty) return true;
    final String hay = _norm(<String>[t.title, t.summary, t.where, ...t.keywords, ...t.steps.map((GuideStep s) => s.title)].join(' '));
    return _norm(_q).split(RegExp(r'\s+')).where((String w) => w.isNotEmpty).every(hay.contains);
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final List<GuideTopic> hits = kGuideTopics.where(_match).toList();
    final List<Widget> children = <Widget>[
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
        child: TextField(
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            hintText: 'جستجو در راهنما (مثلاً: چک، فراوری، تسعیر)',
            border: OutlineInputBorder(),
            isDense: true,
          ),
          onChanged: (String v) => setState(() => _q = v),
        ),
      ),
    ];
    if (_q.isEmpty) {
      children.add(Card(
        margin: const EdgeInsets.all(12),
        color: cs.primaryContainer,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
            Row(children: <Widget>[
              Icon(Icons.school_outlined, color: cs.onPrimaryContainer),
              const SizedBox(width: 8),
              Expanded(
                child: Text('آموزش کامل پسته بازار',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: cs.onPrimaryContainer)),
              ),
            ]),
            const SizedBox(height: 8),
            Text(
              'هر بخش را باز کنید تا نمودار کار، تصویر نمونهٔ صفحه با شماره‌گذاری و گام‌به‌گام کار با آن را ببینید. '
              'در هر صفحهٔ برنامه هم دکمهٔ ؟ بالای صفحه راهنمای همان صفحه را باز می‌کند.\n'
              'اگر تازه شروع کرده‌اید، بخش‌های «شروع کار» را به ترتیب بخوانید.',
              style: TextStyle(height: 1.7, color: cs.onPrimaryContainer),
            ),
          ]),
        ),
      ));
    }
    for (final String g in <String>[...kGuideGroups, ...hits.map((GuideTopic t) => t.group).where((String g) => !kGuideGroups.contains(g)).toSet()]) {
      final List<GuideTopic> list = hits.where((GuideTopic t) => t.group == g).toList();
      if (list.isEmpty) continue;
      children.add(Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
        child: Text(g, style: TextStyle(fontWeight: FontWeight.bold, color: cs.primary, fontSize: 15)),
      ));
      for (final GuideTopic t in list) {
        children.add(ListTile(
          leading: CircleAvatar(backgroundColor: cs.secondaryContainer, child: Icon(t.icon, color: cs.onSecondaryContainer, size: 20)),
          title: Text(t.title),
          subtitle: Text(t.summary, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
          trailing: const Icon(Icons.chevron_left),
          onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => GuideScreen(topic: t))),
        ));
      }
    }
    if (hits.isEmpty) {
      children.add(const Padding(padding: EdgeInsets.all(32), child: Center(child: Text('چیزی پیدا نشد. واژهٔ دیگری بنویسید.'))));
    }
    return Scaffold(
      appBar: AppBar(title: const Text('راهنمای برنامه')),
      body: ListView(padding: const EdgeInsets.only(bottom: 24), children: children),
    );
  }
}

// ───────────────────────────── صفحهٔ راهنمای یک بخش ─────────────────────────────

class GuideScreen extends StatefulWidget {
  final GuideTopic topic;
  const GuideScreen({super.key, required this.topic});
  @override
  State<GuideScreen> createState() => _GuideScreenState();
}

class _GuideScreenState extends State<GuideScreen> {
  /// شمارهٔ گام انتخاب‌شده (برای پررنگ کردن جزء هم‌شماره در تصویر نمونه)
  int? _sel;
  final ScrollController _sc = ScrollController();
  final GlobalKey _mockKey = GlobalKey();

  @override
  void dispose() {
    _sc.dispose();
    super.dispose();
  }

  void _select(int? mark, {bool scroll = false}) {
    setState(() => _sel = _sel == mark ? null : mark);
    if (scroll && _mockKey.currentContext != null) {
      Scrollable.ensureVisible(_mockKey.currentContext!, duration: const Duration(milliseconds: 300), alignment: 0.05);
    }
  }

  @override
  Widget build(BuildContext context) {
    final GuideTopic t = widget.topic;
    final ColorScheme cs = Theme.of(context).colorScheme;
    final bool wide = MediaQuery.of(context).size.width >= 900;

    final Widget header = Card(
      color: cs.primaryContainer,
      margin: const EdgeInsets.fromLTRB(12, 12, 12, 6),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
          Row(children: <Widget>[
            CircleAvatar(radius: 22, backgroundColor: cs.primary, child: Icon(t.icon, color: cs.onPrimary)),
            const SizedBox(width: 12),
            Expanded(
                child: Text(t.title,
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: cs.onPrimaryContainer))),
          ]),
          const SizedBox(height: 10),
          Text(t.summary, style: TextStyle(height: 1.75, color: cs.onPrimaryContainer)),
          const SizedBox(height: 10),
          _InfoLine(icon: Icons.place_outlined, label: 'کجاست', text: t.where, color: cs.onPrimaryContainer),
          if (t.access != null && t.access!.isNotEmpty)
            _InfoLine(icon: Icons.lock_outline, label: 'چه کسی می‌بیند', text: t.access!, color: cs.onPrimaryContainer),
        ]),
      ),
    );

    final List<Widget> flowAndMock = <Widget>[
      if (t.flow.isNotEmpty) ...<Widget>[
        const _SectionTitle(Icons.account_tree_outlined, 'مسیر کار'),
        Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: GuideFlowView(nodes: t.flow)),
      ],
      if (t.mock.isNotEmpty) ...<Widget>[
        _SectionTitle(Icons.phone_android, 'تصویر نمونهٔ صفحه', key: _mockKey,
            hint: t.steps.any((GuideStep s) => s.mark != null) ? 'روی شماره‌ها یا گام‌ها بزنید' : null),
        Center(
          child: GuideMockView(parts: t.mock, selected: _sel, onMark: (int m) => _select(m)),
        ),
      ],
    ];

    final List<Widget> details = <Widget>[
      if (t.steps.isNotEmpty) ...<Widget>[
        const _SectionTitle(Icons.format_list_numbered, 'گام‌به‌گام'),
        for (int i = 0; i < t.steps.length; i++)
          _StepTile(
            index: i + 1,
            step: t.steps[i],
            selected: t.steps[i].mark != null && t.steps[i].mark == _sel,
            onTap: t.steps[i].mark == null ? null : () => _select(t.steps[i].mark, scroll: !wide),
          ),
      ],
      if (t.fields.isNotEmpty) ...<Widget>[
        const _SectionTitle(Icons.text_fields, 'فیلدها و معنی هر کدام'),
        Card(
          margin: const EdgeInsets.symmetric(horizontal: 12),
          child: Column(children: <Widget>[
            for (int i = 0; i < t.fields.length; i++) ...<Widget>[
              if (i > 0) const Divider(height: 1),
              _FieldTile(field: t.fields[i]),
            ],
          ]),
        ),
      ],
      if (t.tips.isNotEmpty) ...<Widget>[
        const _SectionTitle(Icons.lightbulb_outline, 'نکته‌ها'),
        for (final String s in t.tips) _Bullet(text: s, icon: Icons.lightbulb, color: Colors.green.shade700),
      ],
      if (t.warnings.isNotEmpty) ...<Widget>[
        const _SectionTitle(Icons.warning_amber_outlined, 'حواستان باشد'),
        for (final String s in t.warnings) _Bullet(text: s, icon: Icons.warning_amber_rounded, color: Colors.orange.shade800),
      ],
      if (t.faq.isNotEmpty) ...<Widget>[
        const _SectionTitle(Icons.quiz_outlined, 'پرسش‌های رایج'),
        Card(
          margin: const EdgeInsets.symmetric(horizontal: 12),
          child: Column(children: <Widget>[
            for (final GuideFaq f in t.faq)
              ExpansionTile(
                title: Text(f.q, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                expandedCrossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[Text(f.a, style: const TextStyle(height: 1.7))],
              ),
          ]),
        ),
      ],
      if (t.related.any(_byId.containsKey)) ...<Widget>[
        const _SectionTitle(Icons.link, 'بخش‌های مرتبط'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
            for (final String id in t.related)
              if (_byId[id] != null)
                ActionChip(
                  avatar: Icon(_byId[id]!.icon, size: 18),
                  label: Text(_byId[id]!.title),
                  onPressed: () => Navigator.pushReplacement(
                      context, MaterialPageRoute<void>(builder: (_) => GuideScreen(topic: _byId[id]!))),
                ),
          ]),
        ),
      ],
    ];

    Widget body;
    if (wide) {
      // ویندوز / صفحهٔ پهن: تصویر نمونه سمت راست ثابت، توضیحات سمت چپ
      body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
        header,
        Expanded(
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
            SizedBox(width: 440, child: ListView(padding: const EdgeInsets.only(bottom: 24), children: flowAndMock)),
            const VerticalDivider(width: 1),
            Expanded(child: ListView(controller: _sc, padding: const EdgeInsets.only(bottom: 24), children: details)),
          ]),
        ),
      ]);
    } else {
      body = ListView(
          controller: _sc, padding: const EdgeInsets.only(bottom: 32), children: <Widget>[header, ...flowAndMock, ...details]);
    }

    return Scaffold(
      appBar: AppBar(title: Text('راهنما: ${t.title}'), actions: <Widget>[
        IconButton(
          tooltip: 'همهٔ راهنماها',
          icon: const Icon(Icons.menu_book_outlined),
          onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const GuideCenterScreen())),
        ),
      ]),
      body: body,
    );
  }
}

class _InfoLine extends StatelessWidget {
  final IconData icon;
  final String label;
  final String text;
  final Color color;
  const _InfoLine({required this.icon, required this.label, required this.text, required this.color});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 6),
          Expanded(
            child: Text.rich(TextSpan(children: <InlineSpan>[
              TextSpan(text: '$label: ', style: const TextStyle(fontWeight: FontWeight.bold)),
              TextSpan(text: text),
            ]), style: TextStyle(color: color, fontSize: 13, height: 1.6)),
          ),
        ]),
      );
}

class _SectionTitle extends StatelessWidget {
  final IconData icon;
  final String text;
  final String? hint;
  const _SectionTitle(this.icon, this.text, {super.key, this.hint});

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
      child: Row(children: <Widget>[
        Icon(icon, size: 20, color: cs.primary),
        const SizedBox(width: 8),
        Text(text, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: cs.primary)),
        if (hint != null) ...<Widget>[
          const SizedBox(width: 8),
          Flexible(child: Text('($hint)', style: TextStyle(fontSize: 11.5, color: cs.outline))),
        ],
      ]),
    );
  }
}

class _StepTile extends StatelessWidget {
  final int index;
  final GuideStep step;
  final bool selected;
  final VoidCallback? onTap;
  const _StepTile({required this.index, required this.step, required this.selected, this.onTap});

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: selected ? Colors.red.shade400 : cs.outlineVariant, width: selected ? 2 : 1),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
            Column(children: <Widget>[
              CircleAvatar(
                radius: 15,
                backgroundColor: step.mark != null ? Colors.red.shade400 : cs.primary,
                child: Text('${step.mark ?? index}'.toFaDigits(),
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
              ),
              const SizedBox(height: 6),
              Icon(step.icon, size: 20, color: cs.primary),
            ]),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                Text(step.title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5)),
                const SizedBox(height: 4),
                Text(step.body, style: const TextStyle(height: 1.75, fontSize: 13.5)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

class _FieldTile extends StatelessWidget {
  final GuideField field;
  const _FieldTile({required this.field});

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
        Text(field.name, style: TextStyle(fontWeight: FontWeight.bold, color: cs.primary)),
        const SizedBox(height: 3),
        Text(field.what, style: const TextStyle(height: 1.7, fontSize: 13.5)),
        if (field.example != null)
          Container(
            margin: const EdgeInsets.only(top: 6),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(6)),
            child: Text('مثال: ${field.example}', style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant)),
          ),
      ]),
    );
  }
}

class _Bullet extends StatelessWidget {
  final String text;
  final IconData icon;
  final Color color;
  const _Bullet({required this.text, required this.icon, required this.color});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
          Padding(padding: const EdgeInsets.only(top: 3), child: Icon(icon, size: 18, color: color)),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: const TextStyle(height: 1.75, fontSize: 13.5))),
        ]),
      );
}

extension _FaDigits on String {
  String toFaDigits() {
    const String en = '0123456789';
    const String fa = '۰۱۲۳۴۵۶۷۸۹';
    final StringBuffer b = StringBuffer();
    for (final int c in runes) {
      final int i = en.indexOf(String.fromCharCode(c));
      b.write(i >= 0 ? fa[i] : String.fromCharCode(c));
    }
    return b.toString();
  }
}

// ───────────────────────────── نمودار جریان کار ─────────────────────────────

class GuideFlowView extends StatelessWidget {
  final List<FlowNode> nodes;
  const GuideFlowView({super.key, required this.nodes});

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final List<Widget> items = <Widget>[];
    for (int i = 0; i < nodes.length; i++) {
      items.add(Container(
        width: 92,
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        decoration: BoxDecoration(
          color: cs.secondaryContainer,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: cs.secondary.withValues(alpha: 0.4)),
        ),
        child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
          Icon(nodes[i].icon, color: cs.onSecondaryContainer, size: 24),
          const SizedBox(height: 4),
          Text(nodes[i].label,
              textAlign: TextAlign.center, style: TextStyle(fontSize: 11.5, color: cs.onSecondaryContainer, height: 1.4)),
        ]),
      ));
      if (i < nodes.length - 1) {
        // جهت راست‌به‌چپ: فلش به سمت چپ
        items.add(Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Icon(Icons.arrow_back, color: cs.primary, size: 20),
        ));
      }
    }
    return Wrap(crossAxisAlignment: WrapCrossAlignment.center, runSpacing: 8, children: items);
  }
}

// ───────────────────────────── تصویر نمونهٔ صفحه ─────────────────────────────

/// ماکت سادهٔ یک صفحه داخل قاب گوشی؛ اجزای شماره‌دار با گام‌ها جفت می‌شوند.
class GuideMockView extends StatelessWidget {
  final List<MockPart> parts;
  final int? selected;
  final ValueChanged<int>? onMark;
  const GuideMockView({super.key, required this.parts, this.selected, this.onMark});

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final MockPart? bar = parts.where((MockPart p) => p.kind == MockKind.appBar).firstOrNull;
    final List<MockPart> fabs = parts.where((MockPart p) => p.kind == MockKind.fab).toList();
    final List<MockPart> body = parts.where((MockPart p) => p.kind != MockKind.appBar && p.kind != MockKind.fab).toList();

    return Container(
      width: 340,
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: Colors.grey.shade800,
        borderRadius: BorderRadius.circular(26),
        boxShadow: const <BoxShadow>[BoxShadow(blurRadius: 10, color: Colors.black26, offset: Offset(0, 4))],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: Container(
          color: cs.surface,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
            if (bar != null) _wrap(context, bar, _appBar(context, bar)),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
                for (final MockPart p in body) Padding(padding: const EdgeInsets.only(bottom: 6), child: _wrap(context, p, _part(context, p))),
                if (fabs.isNotEmpty)
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: Wrap(spacing: 6, children: <Widget>[for (final MockPart f in fabs) _wrap(context, f, _fab(context, f))]),
                  ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _wrap(BuildContext context, MockPart p, Widget child) {
    if (p.mark == null) return child;
    final bool on = p.mark == selected;
    return GestureDetector(
      onTap: onMark == null ? null : () => onMark!(p.mark!),
      child: Stack(clipBehavior: Clip.none, children: <Widget>[
        AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: on ? Colors.red.shade400 : Colors.transparent, width: 2.5),
            boxShadow: on ? <BoxShadow>[BoxShadow(color: Colors.red.withValues(alpha: 0.25), blurRadius: 8)] : null,
          ),
          child: child,
        ),
        PositionedDirectional(
          top: -4,
          start: -4,
          child: Container(
            width: 20,
            height: 20,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Colors.red.shade400,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 1.5),
            ),
            child: Text('${p.mark}'.toFaDigits(), style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.bold)),
          ),
        ),
      ]),
    );
  }

  Widget _appBar(BuildContext context, MockPart p) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Container(
      color: cs.primaryContainer,
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
      child: Row(children: <Widget>[
        Icon(Icons.arrow_forward, size: 18, color: cs.onPrimaryContainer),
        const SizedBox(width: 8),
        Expanded(
            child: Text(p.label,
                maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.bold, color: cs.onPrimaryContainer))),
        for (final IconData i in p.icons) Padding(padding: const EdgeInsetsDirectional.only(start: 8), child: Icon(i, size: 18, color: cs.onPrimaryContainer)),
      ]),
    );
  }

  Widget _fab(BuildContext context, MockPart p) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(color: cs.primaryContainer, borderRadius: BorderRadius.circular(14)),
      child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
        Icon(p.icon ?? Icons.add, size: 18, color: cs.onPrimaryContainer),
        const SizedBox(width: 4),
        Text(p.label, style: TextStyle(fontSize: 12, color: cs.onPrimaryContainer, fontWeight: FontWeight.w600)),
      ]),
    );
  }

  Widget _part(BuildContext context, MockPart p) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    const TextStyle small = TextStyle(fontSize: 11.5);
    switch (p.kind) {
      case MockKind.tabs:
        return Container(
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: cs.outlineVariant))),
          child: Row(children: <Widget>[
            for (int i = 0; i < p.items.length; i++)
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  decoration: BoxDecoration(
                      border: Border(bottom: BorderSide(color: i == 0 ? cs.primary : Colors.transparent, width: 2.5))),
                  child: Text(p.items[i],
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: i == 0 ? cs.primary : cs.onSurfaceVariant, fontWeight: i == 0 ? FontWeight.bold : null)),
                ),
              ),
          ]),
        );
      case MockKind.search:
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(20)),
          child: Row(children: <Widget>[
            Icon(Icons.search, size: 16, color: cs.onSurfaceVariant),
            const SizedBox(width: 6),
            Expanded(child: Text(p.label, style: small.copyWith(color: cs.onSurfaceVariant))),
          ]),
        );
      case MockKind.field:
        return InputDecorator(
          decoration: InputDecoration(
            labelText: p.label,
            isDense: true,
            border: const OutlineInputBorder(),
            contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            suffixIcon: p.icon == null ? null : Icon(p.icon, size: 18),
            suffixIconConstraints: const BoxConstraints(minWidth: 30, minHeight: 20),
          ),
          child: Text(p.sub ?? ' ', style: small.copyWith(color: p.sub == null ? null : cs.onSurface)),
        );
      case MockKind.fieldRow:
        return Row(children: <Widget>[
          for (int i = 0; i < p.items.length; i++) ...<Widget>[
            if (i > 0) const SizedBox(width: 6),
            Expanded(
              child: InputDecorator(
                decoration: InputDecoration(
                  labelText: p.items[i],
                  isDense: true,
                  border: const OutlineInputBorder(),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                ),
                child: const Text(' ', style: small),
              ),
            ),
          ],
        ]);
      case MockKind.listItem:
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
          decoration: BoxDecoration(border: Border.all(color: cs.outlineVariant), borderRadius: BorderRadius.circular(8)),
          child: Row(children: <Widget>[
            if (p.icon != null) ...<Widget>[
              CircleAvatar(radius: 13, backgroundColor: cs.secondaryContainer, child: Icon(p.icon, size: 15, color: cs.onSecondaryContainer)),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                Text(p.label, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                if (p.sub != null) Text(p.sub!, style: small.copyWith(color: cs.onSurfaceVariant)),
              ]),
            ),
            if (p.trailing != null) Text(p.trailing!, style: small.copyWith(fontWeight: FontWeight.bold)),
          ]),
        );
      case MockKind.card:
        return Container(
          padding: const EdgeInsets.all(9),
          decoration: BoxDecoration(color: cs.surfaceContainerLow, border: Border.all(color: cs.outlineVariant), borderRadius: BorderRadius.circular(10)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
            Row(children: <Widget>[
              if (p.icon != null) ...<Widget>[Icon(p.icon, size: 16, color: cs.primary), const SizedBox(width: 6)],
              Expanded(child: Text(p.label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: cs.primary))),
            ]),
            for (final String l in p.items) Padding(padding: const EdgeInsets.only(top: 3), child: Text(l, style: small)),
          ]),
        );
      case MockKind.button:
        return Container(
          padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 10),
          decoration: BoxDecoration(
            color: p.filled ? cs.primary : null,
            border: p.filled ? null : Border.all(color: cs.outline),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: <Widget>[
            if (p.icon != null) ...<Widget>[Icon(p.icon, size: 16, color: p.filled ? cs.onPrimary : cs.primary), const SizedBox(width: 6)],
            Flexible(
              child: Text(p.label,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: p.filled ? cs.onPrimary : cs.primary)),
            ),
          ]),
        );
      case MockKind.buttonRow:
        return Row(children: <Widget>[
          for (int i = 0; i < p.items.length; i++) ...<Widget>[
            if (i > 0) const SizedBox(width: 6),
            Expanded(
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                decoration: BoxDecoration(border: Border.all(color: cs.outline), borderRadius: BorderRadius.circular(18)),
                child: Text(p.items[i],
                    textAlign: TextAlign.center, style: TextStyle(fontSize: 11.5, color: cs.primary, fontWeight: FontWeight.w600)),
              ),
            ),
          ],
        ]);
      case MockKind.chips:
        return Wrap(spacing: 5, runSpacing: 5, children: <Widget>[
          for (int i = 0; i < p.items.length; i++)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(
                color: i == 0 ? cs.secondaryContainer : null,
                border: Border.all(color: cs.outlineVariant),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(p.items[i], style: small),
            ),
        ]);
      case MockKind.total:
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(color: cs.tertiaryContainer, borderRadius: BorderRadius.circular(8)),
          child: Row(children: <Widget>[
            Expanded(child: Text(p.label, style: TextStyle(fontSize: 12.5, color: cs.onTertiaryContainer, fontWeight: FontWeight.w600))),
            Text(p.trailing ?? '', style: TextStyle(fontSize: 12.5, color: cs.onTertiaryContainer, fontWeight: FontWeight.bold)),
          ]),
        );
      case MockKind.note:
        return Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(color: Colors.amber.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(8)),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
            const Icon(Icons.info_outline, size: 15, color: Colors.amber),
            const SizedBox(width: 6),
            Expanded(child: Text(p.label, style: small.copyWith(height: 1.5))),
          ]),
        );
      case MockKind.table:
        return Table(
          border: TableBorder.all(color: cs.outlineVariant, borderRadius: BorderRadius.circular(6)),
          children: <TableRow>[
            TableRow(
              decoration: BoxDecoration(color: cs.surfaceContainerHighest),
              children: <Widget>[
                for (final String h in p.items)
                  Padding(padding: const EdgeInsets.all(4), child: Text(h, textAlign: TextAlign.center, style: small.copyWith(fontWeight: FontWeight.bold))),
              ],
            ),
            for (final String r in p.rows)
              TableRow(children: <Widget>[
                for (int i = 0; i < p.items.length; i++)
                  Padding(
                    padding: const EdgeInsets.all(4),
                    child: Text(i < r.split('|').length ? r.split('|')[i].trim() : '', textAlign: TextAlign.center, style: small),
                  ),
              ]),
          ],
        );
      case MockKind.appBar:
      case MockKind.fab:
        return const SizedBox.shrink();
    }
  }
}
