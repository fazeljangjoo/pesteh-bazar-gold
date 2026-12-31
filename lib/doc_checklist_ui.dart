// v129 — صفحهٔ «چک‌لیست خرید» و «چک‌لیست مدارک صادراتی» (فایل مشترک اندروید و ویندوز). تعریف گزینه‌ها: doc_checklist.dart.
// ذخیره: فقط گزینه‌های تغییرکرده به سرور می‌رود (چند واحد هم‌زمان پر می‌کنند). بدون اینترنت یا با سرور قدیمی، تغییرها روی همین
// دستگاه می‌ماند و دفعهٔ بعد که چک‌لیستی باز شود فرستاده می‌شود.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'db.dart';
import 'doc_checklist.dart';
import 'guide.dart';
import 'license_service.dart';
import 'perms.dart';
import 'utils.dart';
import 'warehouse_ui.dart' show StockApi, StockApiException;
import 'widgets.dart' show parseJalaliInput, pickDate, snack;

/// تغییرهای هنوز نفرستادهٔ هر سند روی دستگاه؛ جدا برای هر حساب و هر کارمند.
class ChecklistStore {
  ChecklistStore._();

  /// نام نوع سند در نگاشت شناسه‌های AppDb
  static String _kind(String type) => type == 'sale' ? 'sale' : 'pur';

  static Future<int?> serverId(String type, int id) => AppDb.I.serverIdOf(_kind(type), id);

  static Future<String> _prefix() async {
    final (String, String)? cred = await LicenseService.I.credentials();
    final Map<String, dynamic>? s = StaffPerms.I.current.value;
    return 'doc_checklist.${cred?.$1 ?? '-'}.${s == null ? 'owner' : 'staff_${s['id'] ?? '?'}'}.';
  }

  static Map<String, String> _decode(String? raw) {
    try {
      final Object? j = raw == null ? null : jsonDecode(raw);
      if (j is Map) return <String, String>{for (final MapEntry<dynamic, dynamic> e in j.entries) '${e.key}': '${e.value ?? ''}'};
    } catch (_) {}
    return <String, String>{};
  }

  static Future<Map<String, String>> pending(String type, int id) async {
    final SharedPreferences sp = await SharedPreferences.getInstance();
    return _decode(sp.getString('${await _prefix()}$type.$id'));
  }

  static Future<void> setPending(String type, int id, Map<String, String> v) async {
    final SharedPreferences sp = await SharedPreferences.getInstance();
    final String k = '${await _prefix()}$type.$id';
    if (v.isEmpty) {
      await sp.remove(k);
    } else {
      await sp.setString(k, jsonEncode(v));
    }
  }

  /// سندی که آفلاین ثبت شده بود (شناسهٔ منفی) بعد از همگام‌سازی شناسهٔ واقعی می‌گیرد ⇒ تغییرهایش به شناسهٔ تازه می‌رود.
  static Future<void> adoptSynced() async {
    final SharedPreferences sp = await SharedPreferences.getInstance();
    final String pre = await _prefix();
    for (final String k in sp.getKeys().where((String k) => k.startsWith(pre)).toList()) {
      final List<String> p = k.substring(pre.length).split('.');
      final int? id = p.length == 2 ? int.tryParse(p[1]) : null;
      if (id == null || id >= 0) continue;
      final int? real = await AppDb.I.aliasOf(_kind(p[0]), id);
      if (real == null) continue;
      await setPending(p[0], real, <String, String>{..._decode(sp.getString(k)), ...await pending(p[0], real)});
      await sp.remove(k);
    }
  }

  /// فرستادن تغییرهای یک سند. خروجی = پاسخ سرور؛ null = سند هنوز به سرور نرسیده.
  static Future<Map<String, dynamic>?> push(String type, int id, Map<String, String> set) async {
    final int? sid = await serverId(type, id);
    if (sid == null) return null;
    final Map<String, dynamic> r = await StockApi.call('doc_checklist.${type}_save', <String, dynamic>{'id': sid, 'set': set});
    await setPending(type, id, <String, String>{});
    return r;
  }

  /// فرستادن مانده‌های سندهای دیگر (بی‌صدا).
  static Future<void> flushOthers(String type, int id) async {
    try {
      final SharedPreferences sp = await SharedPreferences.getInstance();
      final String pre = await _prefix();
      for (final String k in sp.getKeys().where((String k) => k.startsWith(pre)).toList()) {
        final List<String> p = k.substring(pre.length).split('.');
        final int? other = p.length == 2 ? int.tryParse(p[1]) : null;
        if (other == null || (p[0] == type && other == id)) continue;
        try {
          await push(p[0], other, _decode(sp.getString(k)));
        } on StockApiException catch (e) {
          if (e.network) return;
        }
      }
    } catch (_) {}
  }
}

/// وضعیت چک‌لیست یک سند. هم صفحهٔ جدا و هم فرم خرید / «اطلاعات صادراتی» از همین استفاده می‌کنند.
/// مقدارها اینجا نگه داشته می‌شوند (نه در ویجت) تا با اسکرول فرم پاک نشوند.
class DocChecklistController extends ChangeNotifier {
  DocChecklistController({required this.isSale, this.localId, this.doc});

  final bool isSale;
  int? localId; // null = سند تازه که هنوز ثبت نشده
  final Map<String, dynamic>? doc; // فقط برای صفحهٔ جدا: نمایش گزینه‌های خودکار
  Map<String, String> _saved = <String, String>{}; // آخرین وضعیت سرور
  Map<String, Map<String, dynamic>> meta = <String, Map<String, dynamic>>{}; // by / at
  Map<String, String> dirty = <String, String>{}; // تغییرهای نفرستاده؛ '' = پاک شده
  Map<String, String> auto = <String, String>{};
  final Map<String, TextEditingController> _c = <String, TextEditingController>{};
  final Set<int> open = <int>{}; // بخش‌های بازشده در فرم
  final Set<String> _dates = <String>{};
  bool loading = true, busy = false, unsaved = false;
  bool _disposed = false;
  String? notice;

  String get _type => isSale ? 'sale' : 'purchase';
  bool get canEdit => StaffPerms.I.can(isSale ? 'sales.update' : 'purchases.create');
  bool get canPrice => StaffPerms.I.canPriceIn(isSale ? 'sales' : 'purchases');
  Map<String, String> get values => <String, String>{..._saved, ...dirty};

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final TextEditingController c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController text(String key, String value) {
    if (key.endsWith('_date') || key.endsWith('_due')) _dates.add(key);
    return _c.putIfAbsent(key, () => TextEditingController(text: value));
  }

  /// ادامهٔ پیش‌نویس خرید
  void restore(Object? v) {
    if (v is Map) dirty = <String, String>{for (final MapEntry<dynamic, dynamic> e in v.entries) '${e.key}': '${e.value ?? ''}'};
  }

  void set(String key, String v, {bool keep = false}) {
    if (!keep && v == (_saved[key] ?? '')) {
      dirty.remove(key);
    } else {
      dirty[key] = v;
    }
    unsaved = true;
    _changed();
  }

  static String _num(Object? v) => v is num ? faNum(v) : (v == null ? '' : '$v');

  Future<Map<String, String>> _loadAuto() async {
    final Map<String, dynamic> d = <String, dynamic>{...doc!};
    if (!isSale) {
      try {
        // ستون‌های باسکول در فهرست خرید نیستند
        d.addAll(await AppDb.I.purchaseById(localId!) ?? const <String, dynamic>{});
      } catch (_) {}
      return <String, String>{
        'date': d['date'] == null ? '' : jalaliDate('${d['date']}'),
        'gross': _num(d['gross_kg'] ?? d['total_weight']),
        for (final String k in <String>['seller', 'driver_name', 'vehicle_plate', 'weigh_ticket_no', 'type_name', 'net_weight', 'ounce', 'gram', 'pct_dombest', 'pct_tuchin'])
          k: _num(d[k]),
      };
    }
    Map<String, dynamic> f = <String, dynamic>{};
    try {
      final int? sid = await AppDb.I.serverIdOf('sale', localId!);
      if (sid != null) {
        final Map<String, dynamic> r = await StockApi.call('sale_export.get', <String, dynamic>{'sale_id': sid});
        if (r['fields'] is Map) f = Map<String, dynamic>.from(r['fields'] as Map);
        final Object? def = r['defaults'];
        if (def is Map) f['ccy_code'] ??= def['ccy_code'];
      }
    } on StockApiException catch (_) {
      // آفلاین: فقط اطلاعات خود فروش
    }
    final Set<String> types = <String>{
      for (final dynamic i in (d['items'] as List?) ?? const <dynamic>[])
        if (i is Map && '${i['type_name'] ?? ''}'.trim().isNotEmpty) '${i['type_name']}',
    };
    return <String, String>{
      'buyer': _num(d['buyer']),
      'type_name': types.join('، '),
      'net_weight': _num(d['net_weight']),
      'gross': _num(num.tryParse('${f['gross_kg'] ?? ''}') ?? d['gross_kg'] ?? d['total_weight']),
      'incoterm': _num(f['incoterm']),
      'pkg_type': _num(f['pkg_type']),
      'ccy_code': _num(f['ccy_code'] ?? d['ccy']),
    };
  }

  void _apply(Map<String, dynamic> r) {
    final Object? v = r['values'];
    _saved = <String, String>{};
    meta = <String, Map<String, dynamic>>{};
    if (v is! Map) return; // PHP: فهرست خالی
    for (final MapEntry<dynamic, dynamic> e in v.entries) {
      if (e.value is! Map) continue;
      final Map<String, dynamic> m = Map<String, dynamic>.from(e.value as Map);
      _saved['${e.key}'] = '${m['v'] ?? ''}';
      meta['${e.key}'] = m;
    }
  }

  String _localOnly(StockApiException e) => e.network
      ? 'اینترنت وصل نیست؛ تغییرها روی همین دستگاه می‌ماند و بعداً فرستاده می‌شود.'
      : e.code == 404 || e.code == 403
          ? 'سرور چک‌لیست را نپذیرفت (شاید هنوز به‌روز نشده): ${e.message}. تغییرها فعلاً فقط روی همین دستگاه می‌ماند.'
          : '${e.message} — تغییرها روی همین دستگاه مانده است.';

  /// خانه‌های متنیِ ساخته‌شده را با مقدار تازهٔ سرور هماهنگ می‌کند
  void _syncText() {
    for (final MapEntry<String, TextEditingController> e in _c.entries) {
      String v = values[e.key] ?? '';
      if (_dates.contains(e.key)) {
        final DateTime? d = DateTime.tryParse(v);
        v = d == null ? '' : jalaliDateFromDt(d);
      }
      if (!dirty.containsKey(e.key) && e.value.text != v) e.value.text = v;
    }
  }

  Future<void> load() async {
    try {
      await ChecklistStore.adoptSynced();
      final int? id = localId;
      if (id == null) {
        ChecklistStore.flushOthers(_type, 0);
      } else {
        if (doc != null) auto = await _loadAuto();
        final Map<String, String> pending = await ChecklistStore.pending(_type, id);
        dirty = <String, String>{...pending, ...dirty};
        try {
          Map<String, dynamic>? r;
          if (pending.isNotEmpty && canEdit) {
            r = await ChecklistStore.push(_type, id, pending);
            if (r != null) dirty.removeWhere((String k, String v) => pending[k] == v);
          } else {
            final int? sid = await ChecklistStore.serverId(_type, id);
            if (sid != null) r = await StockApi.call('doc_checklist.${_type}_get', <String, dynamic>{'id': sid});
          }
          if (r == null) {
            notice = 'این سند هنوز همگام نشده؛ چک‌لیست تا همگام‌سازی روی همین دستگاه می‌ماند.';
          } else {
            _apply(r);
            notice = null;
            ChecklistStore.flushOthers(_type, id);
          }
        } on StockApiException catch (e) {
          notice = _localOnly(e);
        }
      }
    } catch (e) {
      notice = 'چک‌لیست خوانده نشد: $e';
    }
    if (_disposed) return;
    loading = false;
    _syncText();
    _changed();
  }

  /// ذخیرهٔ تغییرها (اول روی دستگاه). [id] برای سند تازه ثبت‌شده. خروجی: null = به سرور رسید؛ وگرنه توضیح.
  Future<String?> save([int? id]) async {
    localId = id ?? localId;
    final int? docId = localId;
    if (docId == null || dirty.isEmpty || !canEdit) {
      unsaved = false;
      return null;
    }
    busy = true;
    _changed();
    final Map<String, String> sent = <String, String>{...dirty};
    String? n;
    try {
      await ChecklistStore.setPending(_type, docId, <String, String>{...await ChecklistStore.pending(_type, docId), ...sent});
      final Map<String, dynamic>? r = await ChecklistStore.push(_type, docId, <String, String>{...await ChecklistStore.pending(_type, docId)});
      if (r == null) {
        n = 'این سند هنوز همگام نشده؛ چک‌لیست تا همگام‌سازی روی همین دستگاه می‌ماند.';
      } else {
        _apply(r);
        dirty.removeWhere((String k, String v) => sent[k] == v); // آنچه حین ذخیره عوض شده می‌ماند
      }
    } on StockApiException catch (e) {
      n = _localOnly(e);
    } catch (e) {
      n = 'چک‌لیست ذخیره نشد: $e';
    }
    busy = false;
    unsaved = dirty.entries.any((MapEntry<String, String> e) => sent[e.key] != e.value);
    notice = n;
    _changed();
    return n;
  }
}

/// بخش‌های چک‌لیست. [embedded] = داخل فرم: گزینه‌های خودکار (که در خود فرم هستند) نمی‌آیند و هر بخش باز و بسته می‌شود.
class DocChecklistPanel extends StatelessWidget {
  const DocChecklistPanel({super.key, required this.ctl, this.embedded = true, this.readOnly = false});

  final DocChecklistController ctl;
  final bool embedded;
  final bool readOnly;

  bool get _canEdit => !readOnly && ctl.canEdit;

  Widget _field(BuildContext context, DclItem i) {
    final String v = ctl.values[i.key] ?? '';
    switch (i.kind) {
      case DclKind.auto:
        final String a = i.gate != null && !StaffPerms.I.fieldShown(i.gate!) ? '' : (ctl.auto[i.key] ?? '');
        return InputDecorator(
          decoration: InputDecoration(labelText: i.label, border: const OutlineInputBorder(), isDense: true, filled: true, helperText: ctl.isSale ? 'از فروش / اطلاعات صادراتی' : 'از فرم خرید'),
          child: Text(a.isEmpty ? 'وارد نشده' : a, style: a.isEmpty ? TextStyle(color: Theme.of(context).hintColor) : null),
        );
      case DclKind.check:
        return CheckboxListTile(
          key: ValueKey<String>('dcl_${i.key}'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: Text(i.label),
          value: v == '1',
          onChanged: _canEdit ? (bool? x) => ctl.set(i.key, x == true ? '1' : '') : null,
        );
      case DclKind.choice:
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
          Text(i.label, style: const TextStyle(fontSize: 13)),
          const SizedBox(height: 4),
          Wrap(spacing: 6, children: <Widget>[
            for (final (String, String) o in i.options)
              ChoiceChip(
                key: ValueKey<String>('dcl_${i.key}_${o.$1}'),
                label: Text(o.$2),
                selected: v == o.$1,
                onSelected: _canEdit ? (bool on) => ctl.set(i.key, on ? o.$1 : '') : null,
              ),
          ]),
        ]);
      case DclKind.date:
        final DateTime? d = DateTime.tryParse(v);
        final TextEditingController c = ctl.text(i.key, d == null ? '' : jalaliDateFromDt(d));
        void put(DateTime x) => ctl.set(i.key, '${x.year.toString().padLeft(4, '0')}-${x.month.toString().padLeft(2, '0')}-${x.day.toString().padLeft(2, '0')}');
        return TextField(
          controller: c,
          readOnly: !_canEdit,
          decoration: InputDecoration(
            labelText: i.label,
            hintText: '۱۴۰۵/۱۰/۱۰',
            errorText: c.text.trim().isNotEmpty && parseJalaliInput(c.text) == null ? 'تاریخ شمسی معتبر نیست' : null,
            border: const OutlineInputBorder(),
            isDense: true,
            suffixIcon: _canEdit
                ? IconButton(
                    tooltip: 'تقویم',
                    icon: const Icon(Icons.calendar_month_outlined),
                    onPressed: () async {
                      final DateTime? x = await pickDate(context, initial: parseJalaliInput(c.text) ?? DateTime.now());
                      if (x == null || !context.mounted) return;
                      c.text = jalaliDateFromDt(x);
                      put(x);
                    },
                  )
                : null,
          ),
          onChanged: (String s) {
            final DateTime? x = parseJalaliInput(s);
            if (x != null) {
              put(x);
            } else {
              ctl.set(i.key, s.trim().isEmpty ? '' : (ctl._saved[i.key] ?? '')); // نیمه‌کاره ⇒ مقدار قبلی می‌ماند
            }
          },
        );
      case DclKind.text:
      case DclKind.note:
      case DclKind.number:
        final bool n = i.kind == DclKind.number;
        return TextField(
          key: ValueKey<String>('dcl_${i.key}'),
          controller: ctl.text(i.key, v),
          readOnly: !_canEdit,
          maxLines: i.kind == DclKind.note ? 3 : 1,
          keyboardType: n ? const TextInputType.numberWithOptions(decimal: true, signed: true) : null,
          decoration: InputDecoration(labelText: i.label, border: const OutlineInputBorder(), isDense: true),
          onChanged: (String s) => ctl.set(i.key, n ? toEnDigits(s).trim() : s.trim()),
        );
    }
  }

  Widget _sign(BuildContext context, DclSection s) {
    final bool on = (ctl.values[s.signKey] ?? '') == '1';
    final Map<String, dynamic>? m = ctl.dirty.containsKey(s.signKey) ? null : ctl.meta[s.signKey];
    // تغییر تازه در همین بخش، امضای قبلی را روی سرور باطل می‌کند
    final bool voided = m != null && ctl.dirty.keys.any((String k) => k.startsWith('s${s.no}_'));
    final String at = '${m?['at'] ?? ''}';
    return Row(children: <Widget>[
      Expanded(
        child: Text(
          !on
              ? 'امضا نشده'
              : voided
                  ? 'با ذخیرهٔ این تغییر، امضای «${m['by']}» باطل می‌شود'
                  : m == null
                      ? 'با ذخیره امضا می‌شود'
                      : 'امضا: ${m['by']}${at.length >= 16 ? ' — ${jalaliDate(at.substring(0, 10))}' : ''}',
          style: TextStyle(fontSize: 12.5, color: on && !voided ? Colors.green.shade700 : Theme.of(context).hintColor),
        ),
      ),
      if (_canEdit)
        TextButton.icon(
          key: ValueKey<String>('dcl_${s.signKey}'),
          onPressed: () => ctl.set(s.signKey, on && !voided ? '' : '1', keep: true),
          icon: Icon(on && !voided ? Icons.undo : Icons.draw_outlined),
          label: Text(on && !voided ? 'برداشتن امضا' : 'امضا'),
        ),
    ]);
  }

  Widget _section(BuildContext context, DclSection s, double width) {
    final List<DclItem> items = <DclItem>[
      for (final DclItem i in s.items)
        if ((!embedded || i.kind != DclKind.auto) && (!i.isPrice || ctl.canPrice)) i,
    ];
    final (int done, int all) = checklistProgress(items, ctl.values, canPrice: ctl.canPrice);
    final int cols = width >= 1000 ? 3 : (width >= 640 ? 2 : 1);
    final double w = (width - 24 - 8 - (cols - 1) * 12) / cols;
    final Widget title = Text('${toFaDigits('${s.no}')}- ${s.title}', style: TextStyle(fontWeight: FontWeight.bold, color: Theme.of(context).colorScheme.primary));
    final Widget count = Text(toFaDigits('$done از $all'), style: TextStyle(fontSize: 12.5, color: done == all ? Colors.green.shade700 : Theme.of(context).hintColor));
    final List<Widget> body = <Widget>[
      Wrap(spacing: 12, runSpacing: 12, children: <Widget>[
        for (final DclItem i in items) SizedBox(width: i.kind == DclKind.note ? width - 32 : w, child: _field(context, i)),
      ]),
      const Divider(height: 24),
      TextField(
        controller: ctl.text(s.respKey, ctl.values[s.respKey] ?? ''),
        readOnly: !_canEdit,
        decoration: const InputDecoration(labelText: 'مسئول', border: OutlineInputBorder(), isDense: true),
        onChanged: (String v) => ctl.set(s.respKey, v.trim()),
      ),
      _sign(context, s),
    ];
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: embedded
          ? ExpansionTile(
              key: ValueKey<String>('dcl_sec_${s.no}'),
              title: title,
              subtitle: count,
              initiallyExpanded: ctl.open.contains(s.no),
              onExpansionChanged: (bool x) => x ? ctl.open.add(s.no) : ctl.open.remove(s.no),
              childrenPadding: const EdgeInsets.all(12),
              expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
              children: body,
            )
          : Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
                Row(children: <Widget>[Expanded(child: title), count]),
                const SizedBox(height: 12),
                ...body,
              ]),
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ctl,
      builder: (BuildContext context, _) => LayoutBuilder(
        builder: (BuildContext context, BoxConstraints b) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
          if (embedded)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(ctl.isSale ? 'مدارک صادراتی' : 'چک‌لیست خرید', style: Theme.of(context).textTheme.titleMedium),
            ),
          if (ctl.notice != null)
            Card(
              color: Theme.of(context).colorScheme.tertiaryContainer,
              child: Padding(padding: const EdgeInsets.all(12), child: Text(ctl.notice!)),
            ),
          if (embedded && ctl.loading) const LinearProgressIndicator(),
          for (final DclSection s in checklistOf(isSale: ctl.isSale)) _section(context, s, b.maxWidth),
        ]),
      ),
    );
  }
}

class DocChecklistScreen extends StatefulWidget {
  final bool isSale;
  final Map<String, dynamic> doc; // ردیف خرید یا فروش (id محلی)
  const DocChecklistScreen({super.key, required this.isSale, required this.doc});

  @override
  State<DocChecklistScreen> createState() => _DocChecklistScreenState();
}

class _DocChecklistScreenState extends State<DocChecklistScreen> {
  late final DocChecklistController _ctl = DocChecklistController(isSale: widget.isSale, localId: widget.doc['id'] as int, doc: widget.doc);

  @override
  void initState() {
    super.initState();
    _ctl.load();
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_ctl.dirty.isEmpty) {
      await _ctl.save();
      if (mounted) snack(context, 'تغییری برای ذخیره نیست');
      return;
    }
    final String? n = await _ctl.save();
    if (mounted) snack(context, n == null ? 'چک‌لیست ذخیره شد' : 'روی همین دستگاه ذخیره شد');
  }

  Future<void> _onPop(bool didPop, Object? _) async {
    if (didPop) return;
    final bool? leave = await showDialog<bool>(
      context: context,
      builder: (BuildContext c) => AlertDialog(
        content: const Text('تغییرهای چک‌لیست ذخیره نشده است. بدون ذخیره بیرون می‌روید؟'),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('ماندن')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('خروج بدون ذخیره')),
        ],
      ),
    );
    if (leave != true || !mounted) return;
    setState(() => _ctl.unsaved = false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.pop(context);
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _ctl,
      builder: (BuildContext context, _) {
        final (int done, int all) = checklistProgress(<DclItem>[for (final DclSection s in checklistOf(isSale: widget.isSale)) ...s.items], _ctl.values, canPrice: _ctl.canPrice);
        return PopScope<Object?>(
          canPop: !_ctl.unsaved,
          onPopInvokedWithResult: _onPop,
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              appBar: AppBar(
                title: Text(widget.isSale ? 'چک‌لیست مدارک صادراتی' : 'چک‌لیست خرید'),
                actions: const <Widget>[GuideButton('doc_checklist')],
              ),
              bottomNavigationBar: _ctl.loading || !_ctl.canEdit
                  ? null
                  : SafeArea(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                        child: FilledButton.icon(
                          key: const ValueKey<String>('dcl_save'),
                          onPressed: _ctl.busy ? null : _save,
                          icon: const Icon(Icons.save_outlined),
                          label: Text(_ctl.busy ? 'در حال ذخیره…' : 'ذخیره'),
                        ),
                      ),
                    ),
              body: _ctl.loading
                  ? const Center(child: CircularProgressIndicator())
                  : ListView(
                      padding: const EdgeInsets.all(16),
                      children: <Widget>[
                        LinearProgressIndicator(value: all == 0 ? 0 : done / all),
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Text(toFaDigits('$done از $all گزینه پر شده'), style: const TextStyle(fontSize: 12.5)),
                        ),
                        DocChecklistPanel(ctl: _ctl, embedded: false),
                      ],
                    ),
            ),
          ),
        );
      },
    );
  }
}
