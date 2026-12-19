import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'lot_chain_ui.dart' show LotChainScreen, editLotSpecs; // v86 + v87
import 'vouchers_links.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'barcode_utils.dart';
import 'guide.dart'; // v127: راهنما
import 'db.dart';
import 'pdf_output.dart';
import 'pdf_service.dart';
import 'perms.dart'; // v91 p3
import 'returns_ui.dart' show ReturnsHelp;
import 'sync_service.dart';
import 'fmt.dart' show Fmt;
import 'lot_search_picker.dart' show lotSearchMatch; // v103
import 'utils.dart';
import 'warehouse_ui.dart' show StockApi, StockApiException;
import 'form_layout.dart';
import 'widgets.dart';

/// S07.T07.3 — multi-output separation (جداسازی چندخروجی) + lineage (ردیابی).
/// Server actions: separations.create/get/list/delete/settings, lots.lineage, lots.find_code (separation.php).
/// Offline: a new job is queued (SharedPreferences, strictly ordered, idempotent through `uid`) and replayed
/// when the server is reachable; stock already promised to queued jobs is subtracted in the form so the same
/// lot cannot be separated twice while offline. No local SQLite table / schemaVersion change: output lots
/// (purchases.is_mix = 2) arrive through the normal pull after the job reaches the server.

double _d(dynamic v) => ReturnsHelp.d(v);

/// Queue + caches for separation jobs.
class SeparationStore {
  SeparationStore._();
  static const String _kOps = 'sep_ops_v1';
  static const String _kList = 'sep_list_v1';
  static const String _kCfg = 'sep_cfg_v1';

  static Future<List<Map<String, dynamic>>> pendingOps() async {
    final SharedPreferences sp = await SharedPreferences.getInstance();
    final String? raw = sp.getString(_kOps);
    if (raw == null) return <Map<String, dynamic>>[];
    try {
      return ReturnsHelp.maps(jsonDecode(raw));
    } catch (_) {
      return <Map<String, dynamic>>[];
    }
  }

  static Future<void> _saveOps(List<Map<String, dynamic>> ops) async {
    final SharedPreferences sp = await SharedPreferences.getInstance();
    await sp.setString(_kOps, jsonEncode(ops));
  }

  static Future<void> enqueue(Map<String, dynamic> op) async {
    final List<Map<String, dynamic>> ops = await pendingOps();
    ops.add(op);
    await _saveOps(ops);
  }

  static Future<void> dropOp(String uid) async {
    final List<Map<String, dynamic>> ops = await pendingOps();
    ops.removeWhere((Map<String, dynamic> o) => '${o['uid']}' == uid);
    await _saveOps(ops);
  }

  static bool isNetworkError(String m) => m.contains('اتصال به سرور') || m.contains('خطای سرور');

  static const String _kFailed = 'sep_failed_v1';

  static Future<List<Map<String, dynamic>>> failedOps() async {
    final SharedPreferences sp = await SharedPreferences.getInstance();
    final String? raw = sp.getString(_kFailed);
    if (raw == null) return <Map<String, dynamic>>[];
    try {
      return ReturnsHelp.maps(jsonDecode(raw));
    } catch (_) {
      return <Map<String, dynamic>>[];
    }
  }

  static Future<void> _saveFailed(List<Map<String, dynamic>> f) async {
    final SharedPreferences sp = await SharedPreferences.getInstance();
    await sp.setString(_kFailed, jsonEncode(f));
  }

  /// دوباره در انتهای صف می‌گذارد (بعد از رفع علت رد شدن).
  static Future<void> retryFailed(int i) async {
    final List<Map<String, dynamic>> failed = await failedOps();
    if (i < 0 || i >= failed.length) return;
    final Map<String, dynamic> op = Map<String, dynamic>.from(failed.removeAt(i))
      ..remove('error')
      ..remove('tries');
    await _saveFailed(failed);
    await enqueue(op);
  }

  static Future<void> dismissFailed(int i) async {
    final List<Map<String, dynamic>> failed = await failedOps();
    if (i < 0 || i >= failed.length) return;
    failed.removeAt(i);
    await _saveFailed(failed);
  }

  /// فرم باز است و کاربر همان لحظه پیام رد شدن را دیده؛ نسخهٔ ناموفقِ همین ثبت نباید در فهرست بماند.
  static Future<void> dismissFailedByUid(String uid) async {
    final List<Map<String, dynamic>> failed = await failedOps();
    failed.removeWhere((Map<String, dynamic> o) => '${o['uid']}' == uid);
    await _saveFailed(failed);
  }

  /// ۴۰۱ = نشست نامعتبر/منقضی (رد عملیات نیست): صف دست‌نخورده می‌ماند تا کاربر دوباره وارد شود.
  static bool _keepQueue(StockApiException e) =>
      e.network || e.code == 401 || e.message.contains('ورود مجدد') || e.message.contains('دوباره وارد شوید');

  /// پاسخ بدون پیام JSON (۵۰۲/صفحهٔ خطای هاست …): چند بار دوباره، بعد «ناموفق» تا صف برای همیشه قفل نشود.
  static bool _serverFault(StockApiException e) => e.message.startsWith('خطای سرور');

  /// Replays queued jobs in order. Stops at the first network/session failure. A definite server rejection is moved to the
  /// «ناموفق» list (with the server message) so it cannot block the following jobs and is never lost silently.
  static Future<List<String>> flush() async {
    final List<String> errors = <String>[];
    List<Map<String, dynamic>> ops = await pendingOps();
    bool sentAny = false;
    while (ops.isNotEmpty) {
      final Map<String, dynamic> op = ops.first;
      try {
        final dynamic payload = op['payload'];
        await StockApi.call('separations.create', payload is Map ? Map<String, dynamic>.from(payload) : <String, dynamic>{});
        sentAny = true;
      } on StockApiException catch (e) {
        if (_keepQueue(e)) break;
        if (_serverFault(e)) {
          final int tries = ((op['tries'] as num?) ?? 0).toInt() + 1;
          if (tries < 5) {
            ops[0] = <String, dynamic>{...op, 'tries': tries};
            await _saveOps(ops);
            break;
          }
        }
        errors.add('جداسازی ${op['label'] ?? ''}: ${e.message}');
        final List<Map<String, dynamic>> failed = await failedOps();
        failed.add(<String, dynamic>{...op, 'error': e.message});
        await _saveFailed(failed);
      }
      ops = ops.sublist(1);
      await _saveOps(ops);
    }
    if (sentAny) {
      SyncService.I.syncNow(pull: true); // fetch the new output lots (is_mix = 2) and the reduced input stock
    }
    return errors;
  }

  /// kg / small sacks / large sacks already promised to queued jobs, per input lot id.
  static Map<int, List<double>> reserved(List<Map<String, dynamic>> ops) {
    final Map<int, List<double>> m = <int, List<double>>{};
    for (final Map<String, dynamic> op in ops) {
      final dynamic p = op['payload'];
      if (p is! Map) continue;
      final dynamic ins = p['inputs'];
      if (ins is! List) continue;
      for (final dynamic i in ins) {
        if (i is! Map) continue;
        final int id = _d(i['purchase_id']).toInt();
        final List<double> r = m.putIfAbsent(id, () => <double>[0, 0, 0]);
        r[0] += _d(i['weight']);
        r[1] += _d(i['small_sacks']);
        r[2] += _d(i['large_sacks']);
      }
    }
    return m;
  }

  static Future<List<Map<String, dynamic>>> cachedList() async {
    final SharedPreferences sp = await SharedPreferences.getInstance();
    final String? raw = sp.getString(_kList);
    if (raw == null) return <Map<String, dynamic>>[];
    try {
      return ReturnsHelp.maps(jsonDecode(raw));
    } catch (_) {
      return <Map<String, dynamic>>[];
    }
  }

  static Future<void> saveList(List<Map<String, dynamic>> items) async {
    final SharedPreferences sp = await SharedPreferences.getInstance();
    await sp.setString(_kList, jsonEncode(items));
  }

  /// {tolerance_kg, abnormal_pct}; server values when reachable, else the last cached, else the server defaults.
  static Future<Map<String, double>> settings({bool refresh = true}) async {
    final SharedPreferences sp = await SharedPreferences.getInstance();
    Map<String, double> cur = <String, double>{'tolerance_kg': 0.0015, 'abnormal_pct': 5.0};
    final String? raw = sp.getString(_kCfg);
    if (raw != null) {
      try {
        final dynamic j = jsonDecode(raw);
        if (j is Map) {
          cur = <String, double>{'tolerance_kg': _d(j['tolerance_kg']), 'abnormal_pct': _d(j['abnormal_pct'])};
        }
      } catch (_) {}
    }
    if (!refresh) return cur;
    try {
      final Map<String, dynamic> r = await StockApi.call('separations.settings');
      cur = <String, double>{'tolerance_kg': _d(r['tolerance_kg']), 'abnormal_pct': _d(r['abnormal_pct'])};
      await sp.setString(_kCfg, jsonEncode(cur));
    } catch (_) {}
    return cur;
  }
}

class _InRow {
  final TextEditingController weight = TextEditingController();
  final TextEditingController small = TextEditingController();
  final TextEditingController large = TextEditingController();
  void dispose() {
    weight.dispose();
    small.dispose();
    large.dispose();
  }
}

class _OutRow {
  final TextEditingController name = TextEditingController();
  final TextEditingController kg = TextEditingController();
  final TextEditingController small = TextEditingController();
  final TextEditingController large = TextEditingController();
  final TextEditingController ounce = TextEditingController();
  final TextEditingController price = TextEditingController(); // alloc_price (only for by_value)
  // v95: مشخصات لات خروجی مثل فرم خرید
  final TextEditingController gram = TextEditingController();
  final TextEditingController tuchin = TextEditingController();
  final TextEditingController dombest = TextEditingController();
  final TextEditingController crooked = TextEditingController();
  final TextEditingController khandan = TextEditingController();
  final TextEditingController lotName = TextEditingController();

  /// v95: کلیدهای مشخصات (فقط پرشده‌ها)
  Map<String, dynamic> specs() => <String, dynamic>{
        for (final (String k, TextEditingController c) in <(String, TextEditingController)>[
          ('gram', gram), ('pct_tuchin', tuchin), ('pct_dombest', dombest), ('pct_crooked', crooked), ('pct_khandan', khandan),
        ])
          if (parseNum(c.text) != null) k: parseNum(c.text),
        if (lotName.text.trim().isNotEmpty) 'lot_name': lotName.text.trim(),
      };
  int? lotId; // v91 p3: لات خروجیِ موجود (ویرایش)
  void dispose() {
    name.dispose();
    kg.dispose();
    small.dispose();
    large.dispose();
    ounce.dispose();
    price.dispose();
    for (final TextEditingController c in <TextEditingController>[gram, tuchin, dombest, crooked, khandan, lotName]) {
      c.dispose();
    }
  }
}

class _Calc {
  double inKg = 0;
  double inCost = 0;
  double outKg = 0;
  double waste = 0;
  double labor = 0;
  double transport = 0;
  double diff = 0;
  double abKg = 0;
  double abCost = 0;
  double distributable = 0;
  double costPerKg = 0; // v95: هزینهٔ جداسازی هر کیلو ورودی
  double extra = 0; // v95: costPerKg × وزن ورودی
  List<double> outCost = <double>[];
}

/// New multi-output separation job. Cannot be saved while the mass balance is off (Σ input = Σ output + waste ± tolerance).
class SeparationForm extends StatefulWidget {
  /// v91 p3: [existing] = پاسخ separations.get ⇒ همین فرم در حالت ویرایش (همهٔ فیلدها قابل تغییر).
  const SeparationForm({super.key, this.existing});
  final Map<String, dynamic>? existing;
  @override
  State<SeparationForm> createState() => _SeparationFormState();
}

class _SeparationFormState extends State<SeparationForm> with EditGuard<SeparationForm> {
  List<Map<String, dynamic>> _lots = <Map<String, dynamic>>[];
  final Map<int, bool> _sel = <int, bool>{};
  final Map<int, _InRow> _rows = <int, _InRow>{};
  final List<_OutRow> _outs = <_OutRow>[_OutRow()];
  final TextEditingController _waste = TextEditingController();
  final TextEditingController _labor = TextEditingController();
  final TextEditingController _transport = TextEditingController();
  final TextEditingController _cpk = TextEditingController(); // v95: هزینهٔ جداسازی هر کیلو ورودی
  final TextEditingController _note = TextEditingController();
  String _alloc = 'by_weight';
  DateTime _date = DateTime.now();
  String _query = '';
  bool _loading = true;
  bool _saving = false;
  double _tol = 0.0015;
  double _abPct = 5.0;
  Map<int, List<double>> _reserved = <int, List<double>>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final _InRow r in _rows.values) {
      r.dispose();
    }
    for (final _OutRow o in _outs) {
      o.dispose();
    }
    _waste.dispose();
    _labor.dispose();
    _transport.dispose();
    _cpk.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final List<Map<String, dynamic>> all = await AppDb.I.lots();
    final List<Map<String, dynamic>> ops = await SeparationStore.pendingOps();
    final Map<int, List<double>> res = SeparationStore.reserved(ops);
    final Map<String, double> cfg = await SeparationStore.settings(refresh: false);
    if (!mounted) return;
    setState(() {
      // only lots already known to the server (positive id) can be an input of a queued job
      _lots = all.where((Map<String, dynamic> e) => _d(e['id']) > 0).toList();
      _reserved = res;
      _tol = cfg['tolerance_kg'] ?? 0.0015;
      _abPct = cfg['abnormal_pct'] ?? 5.0;
      _loading = false;
    });
    if (widget.existing != null) await _prefill(); // v91 p3
    final Map<String, double> fresh = await SeparationStore.settings();
    if (mounted) {
      setState(() {
        _tol = fresh['tolerance_kg'] ?? _tol;
        _abPct = fresh['abnormal_pct'] ?? _abPct;
      });
    }
  }

  double _avail(Map<String, dynamic> lot) {
    final List<double>? r = _reserved[_d(lot['id']).toInt()];
    return _d(lot['remaining']) - (r == null ? 0 : r[0]);
  }

  double _availSmall(Map<String, dynamic> lot) {
    final List<double>? r = _reserved[_d(lot['id']).toInt()];
    return _d(lot['small_left']) - (r == null ? 0 : r[1]);
  }

  double _availLarge(Map<String, dynamic> lot) {
    final List<double>? r = _reserved[_d(lot['id']).toInt()];
    return _d(lot['large_left']) - (r == null ? 0 : r[2]);
  }

  List<Map<String, dynamic>> get _selected =>
      _lots.where((Map<String, dynamic> e) => _sel[_d(e['id']).toInt()] ?? false).toList();

  double _r2(double v) => double.parse(v.toStringAsFixed(2));

  /// Same arithmetic as pb_sep_apply (cost preview is approximate: server adds broker commission to the lot cost).
  _Calc _calc() {
    final _Calc c = _Calc();
    for (final Map<String, dynamic> e in _selected) {
      final _InRow? r = _rows[_d(e['id']).toInt()];
      final double w = parseNum(r?.weight.text) ?? 0;
      if (w <= 0) continue;
      c.inKg += w;
      c.inCost += w * _d(e['price']);
    }
    c.waste = parseNum(_waste.text) ?? 0;
    c.labor = parseNum(_labor.text) ?? 0;
    c.transport = parseNum(_transport.text) ?? 0;
    final List<double> wts = <double>[];
    double sumW = 0;
    for (final _OutRow o in _outs) {
      final double kg = parseNum(o.kg.text) ?? 0;
      c.outKg += kg;
      final double wt = _alloc == 'by_value' ? kg * (parseNum(o.price.text) ?? 0) : kg;
      wts.add(wt);
      sumW += wt;
    }
    c.diff = double.parse((c.inKg - c.outKg - c.waste).toStringAsFixed(3));
    // v95: همهٔ ضایعات روی خروجی‌ها پخش می‌شود (بدون «ضایعات غیرعادی»)؛ + هزینهٔ جداسازی هر کیلو ورودی — همان pb_rc_sep_alloc سرور
    c.abKg = 0;
    c.abCost = 0;
    c.costPerKg = parseNum(_cpk.text) ?? 0;
    c.extra = _r2(c.costPerKg * c.inKg);
    c.distributable = _r2(_r2(c.inCost) + c.labor + c.transport + c.extra);
    c.outCost = <double>[];
    double acc = 0;
    int bigIdx = 0;
    for (int i = 0; i < wts.length; i++) {
      final double v = sumW > 0 ? _r2(c.distributable * wts[i] / sumW) : 0;
      c.outCost.add(v);
      acc += v;
      if (wts[i] > wts[bigIdx]) bigIdx = i;
    }
    if (c.outCost.isNotEmpty) c.outCost[bigIdx] = _r2(c.outCost[bigIdx] + (c.distributable - acc));
    return c;
  }

  /// First reason why the job cannot be saved, or null.
  String? _problem(_Calc c) {
    if (_selected.isEmpty || c.inKg <= 0) return 'حداقل یک ورودی با وزن بیشتر از صفر انتخاب کنید';
    for (final Map<String, dynamic> e in _selected) {
      final _InRow? r = _rows[_d(e['id']).toInt()];
      final double w = parseNum(r?.weight.text) ?? 0;
      if (w <= 0) return 'وزن برداشتی «${e['type_name']}» را وارد کنید';
      if (w > _avail(e) + 1e-6) return 'وزن برداشتی «${e['type_name']}» از موجودی (${faNum(_avail(e))} کیلو) بیشتر است';
      if ((parseNum(r?.small.text) ?? 0) > _availSmall(e) + 1e-6) return 'گونی کوچک مصرفی «${e['type_name']}» بیشتر از موجودی است';
      if ((parseNum(r?.large.text) ?? 0) > _availLarge(e) + 1e-6) return 'گونی بزرگ مصرفی «${e['type_name']}» بیشتر از موجودی است';
    }
    if (_outs.isEmpty) return 'حداقل یک خروجی ثبت کنید';
    for (final _OutRow o in _outs) {
      if (o.name.text.trim().isEmpty) return 'نام/نوع هر خروجی را وارد کنید';
      if ((parseNum(o.kg.text) ?? 0) <= 0) return 'وزن هر خروجی باید بیشتر از صفر باشد';
      if (_alloc == 'by_value' && (parseNum(o.price.text) ?? 0) <= 0) return 'برای تسهیم بر اساس ارزش، فی مبنای همهٔ خروجی‌ها را وارد کنید';
    }
    if (c.diff.abs() > _tol + 1e-9) {
      return c.diff > 0
          ? '${faNum(c.diff, dec: 3)} کیلو اختلاف ثبت‌نشده دارید؛ خروجی یا ضایعات را اصلاح کنید'
          : 'خروجی + ضایعات به اندازهٔ ${faNum(-c.diff, dec: 3)} کیلو از ورودی بیشتر است';
    }
    if (c.distributable < 0) return 'هزینهٔ قابل تسهیم منفی شد؛ ورودی‌ها را بررسی کنید';
    return null;
  }

  Future<void> _save() async {
    if (_saving) return;
    final _Calc c = _calc();
    final String? bad = _problem(c);
    if (bad != null) {
      snack(context, bad);
      return;
    }
    if (_isEdit) return _saveEdit(c); // v91 p3
    setState(() => _saving = true);
    try {
      final String uid = 'sep${DateTime.now().microsecondsSinceEpoch}';
      final List<Map<String, dynamic>> inputs = <Map<String, dynamic>>[];
      final List<String> codes = <String>[];
      for (final Map<String, dynamic> e in _selected) {
        final _InRow r = _rows[_d(e['id']).toInt()]!;
        inputs.add(<String, dynamic>{
          'purchase_id': _d(e['id']).toInt(),
          'weight': parseNum(r.weight.text) ?? 0,
          'small_sacks': parseNum(r.small.text) ?? 0,
          'large_sacks': parseNum(r.large.text) ?? 0,
        });
        codes.add('${e['code'] ?? e['id']}');
      }
      final List<Map<String, dynamic>> outputs = <Map<String, dynamic>>[];
      for (final _OutRow o in _outs) {
        final double? ounce = parseNum(o.ounce.text);
        final double? price = parseNum(o.price.text);
        outputs.add(<String, dynamic>{
          'type_name': o.name.text.trim(),
          'kg': parseNum(o.kg.text) ?? 0,
          'small_sacks': parseNum(o.small.text) ?? 0,
          'large_sacks': parseNum(o.large.text) ?? 0,
          if (ounce != null) 'ounce': ounce,
          ...o.specs(), // v95
          if (_alloc == 'by_value' && price != null) 'alloc_price': price,
        });
      }
      final Map<String, dynamic> payload = <String, dynamic>{
        'uid': uid,
        'date': ReturnsHelp.iso(_date),
        'cost_alloc': _alloc,
        'waste_kg': c.waste,
        'labor_cost': c.labor,
        'transport_cost': c.transport,
        'cost_per_kg': c.costPerKg, // v95
        'inputs': inputs,
        'outputs': outputs,
        if (_note.text.trim().isNotEmpty) 'note': _note.text.trim(),
      };
      await SeparationStore.enqueue(<String, dynamic>{
        'uid': uid,
        'label': codes.join('، '),
        'at': DateTime.now().toIso8601String(),
        'payload': payload,
      });
      final List<String> errs = await SeparationStore.flush();
      final bool stillQueued = (await SeparationStore.pendingOps()).any((Map<String, dynamic> o) => '${o['uid']}' == uid);
      if (!mounted) return;
      if (errs.isNotEmpty) {
        await SeparationStore.dismissFailedByUid(uid); // فرم باز و دادهٔ کاربر سالم است؛ بعد از اصلاح دوباره ثبت می‌کند
        if (!mounted) return;
        snack(context, errs.first);
        setState(() => _saving = false);
        return;
      }
      snack(context, stillQueued ? 'آفلاین هستید؛ جداسازی در صف ماند و پس از اتصال ثبت می‌شود' : 'جداسازی ثبت شد');
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      snack(context, friendlyError(e));
    }
  }

  bool get _isEdit => widget.existing != null;
  bool _outsFixed = false; // v91 p3: از خروجی‌ها مصرف شده ⇒ تعداد خروجی ثابت (وزن، نام، فی مبنا و بقیه قابل تغییر)
  final Set<int> _ownOut = <int>{};

  /// v91 p3: ویرایش جداسازی ثبت‌شده در همین فرم ثبت: همهٔ فیلدها از سرور (separations.get) پر می‌شوند؛
  /// موجودیِ ورودی‌ها = مانده + همان مقداری که این جداسازی برداشته بود.
  Future<void> _prefill() async {
    final Map<String, dynamic> s = widget.existing!;
    final List<Map<String, dynamic>> all = await AppDb.I.purchases();
    final Map<int, Map<String, dynamic>> byId = <int, Map<String, dynamic>>{for (final Map<String, dynamic> p in all) _d(p['id']).toInt(): p};
    if (!mounted) return;
    setState(() {
      _outsFixed = s['outputs_used'] == true;
      for (final Map<String, dynamic> o in ReturnsHelp.maps(s['outputs'])) {
        _ownOut.add(_d(o['lot_id']).toInt());
      }
      _lots.removeWhere((Map<String, dynamic> e) => _ownOut.contains(_d(e['id']).toInt()));
      for (final Map<String, dynamic> i in ReturnsHelp.maps(s['inputs'])) {
        final int id = _d(i['lot_id']).toInt();
        final double kg = _d(i['kg']), ss = _d(i['small_sacks']), ls = _d(i['large_sacks']);
        final int idx = _lots.indexWhere((Map<String, dynamic> e) => _d(e['id']).toInt() == id);
        final Map<String, dynamic>? p = byId[id];
        if (idx < 0 && p == null) continue;
        final Map<String, dynamic> base = idx >= 0
            ? _lots[idx]
            : <String, dynamic>{...p!, 'small_left': p['small_sacks_remaining'] ?? 0, 'large_left': p['large_sacks_remaining'] ?? 0};
        final Map<String, dynamic> lot = <String, dynamic>{...base, 'remaining': _d(base['remaining']) + kg, 'small_left': _d(base['small_left']) + ss, 'large_left': _d(base['large_left']) + ls};
        if (idx >= 0) {
          _lots[idx] = lot;
        } else {
          _lots.insert(0, lot);
        }
        _sel[id] = true;
        final _InRow r = _rows.putIfAbsent(id, () => _InRow());
        r.weight.text = plain(kg);
        r.small.text = ss == 0 ? '' : plain(ss);
        r.large.text = ls == 0 ? '' : plain(ls);
      }
      for (final _OutRow o in _outs) {
        o.dispose();
      }
      _outs.clear();
      for (final Map<String, dynamic> o in ReturnsHelp.maps(s['outputs'])) {
        final _OutRow r = _OutRow()..lotId = _d(o['lot_id']).toInt();
        r.name.text = '${o['type_name'] ?? ''}';
        r.kg.text = plain(_d(o['kg']));
        r.small.text = _d(o['small_sacks']) == 0 ? '' : plain(_d(o['small_sacks']));
        r.large.text = _d(o['large_sacks']) == 0 ? '' : plain(_d(o['large_sacks']));
        r.price.text = o['alloc_price'] == null ? '' : plain(_d(o['alloc_price']));
        // v95: مشخصات لات خروجی (سرور قدیمی ⇒ کلیدها غایب، خالی می‌ماند)
        for (final (String k, TextEditingController c) in <(String, TextEditingController)>[
          ('ounce', r.ounce), ('gram', r.gram), ('pct_tuchin', r.tuchin), ('pct_dombest', r.dombest), ('pct_crooked', r.crooked), ('pct_khandan', r.khandan),
        ]) {
          if (o[k] is num) c.text = plain(o[k] as num);
        }
        if (o['lot_name'] != null) r.lotName.text = '${o['lot_name']}';
        _outs.add(r);
      }
      if (_outs.isEmpty) _outs.add(_OutRow());
      _waste.text = _d(s['waste_kg']) == 0 ? '' : plain(_d(s['waste_kg']));
      _labor.text = _d(s['labor_cost']) == 0 ? '' : plain(_d(s['labor_cost']));
      _cpk.text = _d(s['cost_per_kg']) == 0 ? '' : plain(_d(s['cost_per_kg'])); // v95
      _transport.text = _d(s['transport_cost']) == 0 ? '' : plain(_d(s['transport_cost']));
      _note.text = '${s['note'] ?? ''}';
      _alloc = s['cost_alloc'] == 'by_value' ? 'by_value' : 'by_weight';
      _date = DateTime.tryParse('${s['date']}') ?? _date;
    });
  }

  /// v91 p3: ذخیرهٔ ویرایش (آنلاین؛ separations.update). سرور اگر از خروجی‌ها مصرف شده باشد درجا ویرایش می‌کند
  /// و بهای خروجی‌ها و همهٔ اسناد وابسته (فروش، کوت، فراوری، …) را دوباره حساب می‌کند.
  Future<void> _saveEdit(_Calc c) async {
    setState(() => _saving = true);
    try {
      final Map<String, dynamic> payload = <String, dynamic>{
        'id': _d(widget.existing!['id']).toInt(),
        'date': ReturnsHelp.iso(_date),
        'cost_alloc': _alloc,
        'waste_kg': c.waste,
        'labor_cost': c.labor,
        'transport_cost': c.transport,
        'cost_per_kg': c.costPerKg, // v95
        'note': _note.text.trim(),
        'inputs': <Map<String, dynamic>>[
          for (final Map<String, dynamic> e in _selected)
            <String, dynamic>{
              'purchase_id': _d(e['id']).toInt(),
              'weight': parseNum(_rows[_d(e['id']).toInt()]!.weight.text) ?? 0,
              'small_sacks': parseNum(_rows[_d(e['id']).toInt()]!.small.text) ?? 0,
              'large_sacks': parseNum(_rows[_d(e['id']).toInt()]!.large.text) ?? 0,
            },
        ],
        'outputs': <Map<String, dynamic>>[
          for (final _OutRow o in _outs)
            <String, dynamic>{
              if (o.lotId != null) 'lot_id': o.lotId,
              'type_name': o.name.text.trim(),
              'kg': parseNum(o.kg.text) ?? 0,
              'small_sacks': parseNum(o.small.text) ?? 0,
              'large_sacks': parseNum(o.large.text) ?? 0,
              if (parseNum(o.ounce.text) != null) 'ounce': parseNum(o.ounce.text),
              ...o.specs(), // v95
              if (_alloc == 'by_value' && parseNum(o.price.text) != null) 'alloc_price': parseNum(o.price.text),
            },
        ],
      };
      await StockApi.call('separations.update', payload);
      SyncService.I.syncNow(pull: true);
      if (!mounted) return;
      snack(context, 'ویرایش جداسازی ثبت شد؛ بهای خروجی‌ها و اسناد وابسته دوباره حساب شد');
      Navigator.pop(context, true);
    } on StockApiException catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      snack(context, e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      snack(context, friendlyError(e));
    }
  }

  Widget _num(TextEditingController c, String label, {String? suffix, bool wide = false, bool money = false}) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: TextField(
          controller: c,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: money ? [ThousandsInputFormatter()] : null,
          decoration: InputDecoration(labelText: label, suffixText: suffix, border: const OutlineInputBorder(), isDense: true),
          onChanged: (_) => setState(() {}),
        ),
      );

  Widget _inputCard(Map<String, dynamic> e) {
    final int id = _d(e['id']).toInt();
    final bool on = _sel[id] ?? false;
    final _InRow row = _rows.putIfAbsent(id, () => _InRow());
    return Card(
      child: Column(children: <Widget>[
        CheckboxListTile(
          dense: true,
          value: on,
          onChanged: (bool? v) => setState(() => _sel[id] = v ?? false),
          title: Text('${e['category_name']} - ${e['type_name']}'),
          subtitle: Text('کد ${e['code'] ?? '-'}  •  موجود ${faNum(_avail(e))} کیلو  •  فی ${Fmt.money(_d(e['price']), label: false)}'
              '  •  گونی ${faNum(_availSmall(e))}/${faNum(_availLarge(e))}'),
        ),
        if (on)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
            child: Row(children: <Widget>[
              Expanded(flex: 3, child: _num(row.weight, 'وزن برداشتی', suffix: 'کیلو')),
              const SizedBox(width: 6),
              Expanded(flex: 2, child: _num(row.small, 'گونی کوچک')),
              const SizedBox(width: 6),
              Expanded(flex: 2, child: _num(row.large, 'گونی بزرگ')),
            ]),
          ),
      ]),
    );
  }

  Widget _outputCard(int i, _Calc c) {
    final _OutRow o = _outs[i];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
          Row(children: <Widget>[
            Expanded(child: Text('خروجی ${faNum(i + 1, dec: 0)}', style: const TextStyle(fontWeight: FontWeight.bold))),
            if (_outs.length > 1 && !_outsFixed)
              IconButton(
                tooltip: 'حذف خروجی',
                icon: const Icon(Icons.delete_outline),
                onPressed: () => setState(() {
                  _outs.removeAt(i).dispose();
                }),
              ),
          ]),
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: TextField(
              controller: o.name,
              decoration: const InputDecoration(labelText: 'نوع / نام خروجی (مثلاً دمبست، خندان)', border: OutlineInputBorder(), isDense: true),
              onChanged: (_) => setState(() {}),
            ),
          ),
          Row(children: <Widget>[
            Expanded(flex: 3, child: _num(o.kg, 'وزن خالص', suffix: 'کیلو')),
            const SizedBox(width: 6),
            Expanded(flex: 2, child: _num(o.small, 'گونی کوچک')),
            const SizedBox(width: 6),
            Expanded(flex: 2, child: _num(o.large, 'گونی بزرگ')),
          ]),
          Row(children: <Widget>[
            Expanded(child: _num(o.ounce, 'انس (اختیاری)')),
            const SizedBox(width: 6),
            Expanded(child: _num(o.gram, 'گرم (اختیاری)')), // v95
            if (_alloc == 'by_value') ...<Widget>[
              const SizedBox(width: 6),
              Expanded(child: _num(o.price, 'فی مبنا (برای تسهیم)', money: true)),
            ],
          ]),
          Row(children: <Widget>[ // v95: درصدهای فرم خرید روی لات خروجی
            Expanded(child: _num(o.tuchin, 'توچین ٪')),
            const SizedBox(width: 6),
            Expanded(child: _num(o.dombest, 'دهن‌بست ٪')),
            const SizedBox(width: 6),
            Expanded(child: _num(o.crooked, 'کج ٪')),
            const SizedBox(width: 6),
            Expanded(child: _num(o.khandan, 'خندان ٪')),
          ]),
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: TextField(controller: o.lotName, decoration: const InputDecoration(labelText: 'نام لات (اختیاری)', border: OutlineInputBorder(), isDense: true)),
          ),
          if (i < c.outCost.length && (parseNum(o.kg.text) ?? 0) > 0)
            Text(
              'هزینهٔ تقریبی: ${Fmt.money(c.outCost[i])}  •  فی هر کیلو: ${Fmt.money(c.outCost[i] / (parseNum(o.kg.text) ?? 1))}',
              style: const TextStyle(color: Colors.black54, fontSize: 12),
            ),
        ]),
      ),
    );
  }

  /// v95: میانگین وزنی ورودی‌ها (مثل کوت‌ریزی): انس، گرم، درصدها و بهای هر کیلو. لاتِ بی‌مقدار در میانگین همان مشخصه شرکت نمی‌کند.
  Widget _avgCard(_Calc c) {
    String avg(String key) {
      double w = 0, v = 0;
      for (final Map<String, dynamic> e in _selected) {
        final double x = parseNum(_rows[_d(e['id']).toInt()]?.weight.text) ?? 0;
        final Object? val = e[key];
        if (x <= 0 || val is! num || (key == 'ounce' && val <= 0)) continue;
        w += x;
        v += val * x;
      }
      return w > 0 ? faNum(v / w, dec: 2) : '—';
    }

    return Card(
      color: Theme.of(context).colorScheme.secondaryContainer.withValues(alpha: 0.5),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
          Text(_selected.length > 1 ? 'میانگین حدودی ورودی‌ها (به نسبت وزن)' : 'مشخصات ورودی', style: const TextStyle(fontWeight: FontWeight.bold)),
          infoRow('وزن ورودی', '${faNum(c.inKg, dec: 3)} کیلو'),
          infoRow('بهای پستهٔ ورودی (هر کیلو)', c.inKg > 0 ? Fmt.money(c.inCost / c.inKg) : '—'),
          infoRow('انس', avg('ounce')),
          infoRow('گرم', avg('gram')),
          infoRow('توچین / دهن‌بست / کج / خندان ٪', '${avg('pct_tuchin')} / ${avg('pct_dombest')} / ${avg('pct_crooked')} / ${avg('pct_khandan')}'),
        ]),
      ),
    );
  }

  Widget _balanceCard(_Calc c, String? problem) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final bool balanced = c.inKg > 0 && c.diff.abs() <= _tol + 1e-9;
    return Card(
      color: balanced ? Colors.green.shade50 : scheme.errorContainer.withValues(alpha: 0.35),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
          infoRow('جمع ورودی', '${faNum(c.inKg, dec: 3)} کیلو'),
          infoRow('جمع خروجی', '${faNum(c.outKg, dec: 3)} کیلو'),
          infoRow('ضایعات/خاک', '${faNum(c.waste, dec: 3)} کیلو'),
          infoRow('اختلاف (ورودی − خروجی − ضایعات)', '${faNum(c.diff, dec: 3)} کیلو',
              valueColor: balanced ? Colors.green.shade700 : scheme.error),
          const Divider(),
          infoRow('ارزش ورودی‌ها (تقریبی)', Fmt.money(c.inCost)),
          infoRow('هزینه‌های سرشکن‌شده (دستمزد + حمل)', Fmt.money(c.labor + c.transport)),
          if (c.abCost > 0) infoRow('ضایعات غیرعادی (هزینهٔ دوره، سرشکن نمی‌شود)', Fmt.money(c.abCost)),
          if (c.extra > 0) infoRow('هزینهٔ جداسازی (${Fmt.money(c.costPerKg)} × ${faNum(c.inKg)} کیلو)', Fmt.money(c.extra)),
          if (c.inKg > 0 && c.outKg > 0 && _alloc == 'by_weight') ...<Widget>[ // v95: تفکیک بهای هر کیلو خروجی
            const Divider(),
            infoRow('بهای پستهٔ ورودی (میانگین هر کیلو)', Fmt.money(c.inCost / c.inKg)),
            infoRow('سهم ضایعات (هر کیلو)', Fmt.money(c.waste * (c.inCost / c.inKg) / c.outKg)),
            infoRow('سهم هزینه‌ها (هر کیلو)', Fmt.money((c.labor + c.transport + c.extra) / c.outKg)),
            infoRow('بهای تمام‌شدهٔ هر کیلو خروجی', Fmt.money(c.distributable / c.outKg), valueColor: Theme.of(context).colorScheme.primary),
          ],
          infoRow('قابل تسهیم روی خروجی‌ها', Fmt.money(c.distributable)),
          const SizedBox(height: 4),
          Text(
            problem == null ? '✓ وزن‌ها برابرند؛ آمادهٔ ثبت' : problem,
            style: TextStyle(color: problem == null ? Colors.green.shade800 : scheme.error, fontWeight: FontWeight.w600),
          ),
          if (c.abKg > 0)
            Text('ضایعات بیش از ${faNum(_abPct, dec: 1)}٪ وزن ورودی «غیرعادی» حساب می‌شود و جزو هزینهٔ خروجی‌ها نیست.',
                style: const TextStyle(fontSize: 12, color: Colors.black54)),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Scaffold(appBar: AppBar(title: const Text('جداسازی چندخروجی')), body: const Center(child: CircularProgressIndicator()));
    }
    final _Calc c = _calc();
    final String? problem = _problem(c);
    final String q = _query.trim();
    final List<Map<String, dynamic>> shown = _lots.where((Map<String, dynamic> e) {
      final int id = _d(e['id']).toInt();
      if (_ownOut.contains(id)) return false; // v91 p3: خروجیِ همین جداسازی ورودی آن نمی‌شود
      if (_sel[id] ?? false) return true;
      if (_avail(e) <= 0.0005) return false;
      return lotSearchMatch(q, '${e['code']} ${e['category_name']} ${e['type_name']} ${e['seller'] ?? ''}'); // v103: فروشنده هم
    }).toList();
    final double g = kFormGap;
    final bool wide = kWideForm(context);

    final Widget inputs = FormSection(title: '۱) ورودی‌ها (از انبار)', children: <Widget>[
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: TextField(
          decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'جست‌وجو: نام لات، فروشنده، نوع یا دسته', border: OutlineInputBorder(), isDense: true),
          onChanged: (String v) => setState(() => _query = v),
        ),
      ),
      if (shown.isEmpty) const Padding(padding: EdgeInsets.all(12), child: Text('بار موجودی برای انتخاب نیست (بارهایی که هنوز همگام نشده‌اند در این فرم دیده نمی‌شوند).')),
      for (final Map<String, dynamic> e in shown) _inputCard(e),
      if (_selected.isNotEmpty) _avgCard(c), // v95: میانگین‌های حدودی ورودی‌ها و بهای میانگین
    ]);
    final Widget outputs = FormSection(title: '۲) خروجی‌ها', children: <Widget>[
      for (int i = 0; i < _outs.length; i++) _outputCard(i, c),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: OutlinedButton.icon(
          onPressed: (_outs.length >= 100 || _outsFixed) ? null : () => setState(() => _outs.add(_OutRow())),
          icon: const Icon(Icons.add),
          label: const Text('افزودن خروجی'),
        ),
      ),
    ]);
    final Widget costs = FormSection(title: '۳) ضایعات و هزینه‌ها', children: <Widget>[
      FormGrid(gap: 12, minColWidth: 240, children: <Widget>[
        _num(_waste, 'ضایعات/خاک', suffix: 'کیلو'),
        _num(_labor, 'دستمزد'),
        _num(_transport, 'حمل'),
        _num(_cpk, 'هزینهٔ جداسازی هر کیلو ورودی'), // v95
        Padding(
          padding: EdgeInsets.only(bottom: g),
          child: DropdownButtonFormField<String>(
            value: _alloc,
            decoration: const InputDecoration(labelText: 'روش تسهیم هزینه بین خروجی‌ها', border: OutlineInputBorder(), isDense: true),
            items: const <DropdownMenuItem<String>>[
              DropdownMenuItem<String>(value: 'by_weight', child: Text('بر اساس وزن')),
              DropdownMenuItem<String>(value: 'by_value', child: Text('بر اساس ارزش (فی مبنا)')),
            ],
            onChanged: (String? v) => setState(() => _alloc = v ?? 'by_weight'),
          ),
        ),
        dateField(context, 'تاریخ', _date, (DateTime d) => setState(() => _date = d)),
        FormSpan(
          span: 2,
          child: Padding(
            padding: EdgeInsets.only(bottom: g),
            child: TextField(controller: _note, maxLines: wide ? 1 : 2, decoration: const InputDecoration(labelText: 'توضیحات', border: OutlineInputBorder(), isDense: true)),
          ),
        ),
      ]),
      Padding(
        padding: const EdgeInsetsDirectional.only(top: 2, bottom: 4),
        child: Text('بالانس جرم و هزینه', style: Theme.of(context).textTheme.labelLarge?.copyWith(color: Theme.of(context).colorScheme.primary)),
      ),
      _balanceCard(c, problem),
    ]);

    return FormPage(
      guideId: 'separation', // v127: راهنما
      title: 'جداسازی چندخروجی',
      actions: <Widget>[
        FilledButton.icon(
          onPressed: (problem == null && !_saving) ? _save : null,
          icon: _saving
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.check),
          label: Text(_isEdit ? 'ذخیره تغییرات' : 'ثبت جداسازی'),
        ),
      ],
      children: <Widget>[
        if (wide)
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
            Expanded(child: inputs),
            const SizedBox(width: 12),
            Expanded(child: outputs),
          ])
        else ...<Widget>[inputs, outputs],
        costs,
      ],
    );
  }
}

// ============================ list + detail ============================

/// List of separation jobs (server list cached for offline) + queued jobs waiting to be sent.
class SeparationsScreen extends StatefulWidget {
  const SeparationsScreen({super.key});
  @override
  State<SeparationsScreen> createState() => _SeparationsScreenState();
}

class _SeparationsScreenState extends State<SeparationsScreen> {
  List<Map<String, dynamic>> _items = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> _pending = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> _failed = <Map<String, dynamic>>[];
  bool _loading = true;
  String? _note;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    _items = await SeparationStore.cachedList();
    _pending = await SeparationStore.pendingOps();
    if (mounted) setState(() => _loading = false);
    final List<String> errs = await SeparationStore.flush();
    try {
      final Map<String, dynamic> r = await StockApi.call('separations.list');
      _items = ReturnsHelp.maps(r['items']);
      await SeparationStore.saveList(_items);
      _note = errs.isEmpty ? null : errs.first;
    } on StockApiException catch (e) {
      _note = SeparationStore.isNetworkError(e.message) ? 'آفلاین: فهرست ذخیره‌شدهٔ قبلی نمایش داده می‌شود' : e.message;
    }
    _pending = await SeparationStore.pendingOps();
    _failed = await SeparationStore.failedOps();
    if (mounted) setState(() {});
  }

  Future<void> _new() async {
    final bool? ok = await Navigator.push<bool>(context, MaterialPageRoute<bool>(builder: (_) => const SeparationForm()));
    if (ok == true) await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('جداسازی چندخروجی'),
        actions: <Widget>[
          IconButton(
            tooltip: 'ردیابی با کد',
            icon: const Icon(Icons.account_tree_outlined),
            onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const LotLineageScreen())),
          ),
          IconButton(tooltip: 'بروزرسانی', icon: const Icon(Icons.refresh), onPressed: _refresh),
          const GuideButton('separation'), // v127: راهنما
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(onPressed: _new, icon: const Icon(Icons.call_split), label: const Text('جداسازی جدید')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _refresh,
              child: ListView(padding: const EdgeInsets.all(12), children: <Widget>[
                if (_note != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(_note!, style: const TextStyle(color: Colors.black54))),
                for (int i = 0; i < _failed.length; i++)
                  Card(
                    color: Theme.of(context).colorScheme.errorContainer,
                    child: ListTile(
                      leading: const Icon(Icons.error_outline),
                      title: Text('رد شد: ${_failed[i]['label'] ?? ''}'),
                      subtitle: Text('${_failed[i]['error'] ?? ''}'),
                      isThreeLine: true,
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
                        IconButton(
                          tooltip: 'تلاش دوباره',
                          icon: const Icon(Icons.refresh),
                          onPressed: () async {
                            await SeparationStore.retryFailed(i);
                            await _refresh();
                          },
                        ),
                        IconButton(
                          tooltip: 'حذف',
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () async {
                            if (!await confirm(context, 'این مورد ناموفق حذف شود؟ اطلاعاتش از بین می‌رود.')) return;
                            await SeparationStore.dismissFailed(i);
                            await _refresh();
                          },
                        ),
                      ]),
                    ),
                  ),
                for (final Map<String, dynamic> op in _pending)
                  Card(
                    color: Colors.amber.shade50,
                    child: ListTile(
                      leading: const Icon(Icons.schedule),
                      title: Text('در صف ارسال: ${op['label'] ?? ''}'),
                      subtitle: Text('ثبت‌شده در حالت آفلاین؛ پس از اتصال ارسال می‌شود'),
                      trailing: IconButton(
                        tooltip: 'لغو این جداسازی',
                        icon: const Icon(Icons.close),
                        onPressed: () async {
                          if (!await confirm(context, 'این جداسازیِ ارسال‌نشده لغو شود؟')) return;
                          await SeparationStore.dropOp('${op['uid']}');
                          await _refresh();
                        },
                      ),
                    ),
                  ),
                if (_items.isEmpty && _pending.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('هنوز جداسازی ثبت نشده است'))),
                for (final Map<String, dynamic> s in _items)
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.call_split),
                      title: Text('${jalaliDate('${s['date']}')}  •  ${faNum(_d(s['input_kg']), dec: 3)} کیلو ورودی'),
                      subtitle: Text('${faNum(_d(s['inputs_count']), dec: 0)} ورودی ← ${faNum(_d(s['outputs_count']), dec: 0)} خروجی '
                          '(${faNum(_d(s['output_kg']), dec: 3)} کیلو)  •  ضایعات ${faNum(_d(s['waste_kg']), dec: 3)} کیلو'),
                      onTap: () async {
                        await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => SeparationDetailScreen(id: _d(s['id']).toInt())));
                        await _refresh();
                      },
                    ),
                  ),
                const SizedBox(height: 72),
              ]),
            ),
    );
  }
}

class SeparationDetailScreen extends StatefulWidget {
  final int id;
  const SeparationDetailScreen({super.key, required this.id});
  @override
  State<SeparationDetailScreen> createState() => _SeparationDetailScreenState();
}

class _SeparationDetailScreenState extends State<SeparationDetailScreen> {
  Map<String, dynamic>? _s;
  String? _err;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final Map<String, dynamic> r = await StockApi.call('separations.get', <String, dynamic>{'id': widget.id});
      if (mounted) setState(() => _s = r);
    } on StockApiException catch (e) {
      if (mounted) setState(() => _err = e.message);
    }
  }

  Future<void> _delete() async {
    if (!await confirm(context, 'جداسازی حذف شود؟ ورودی‌ها به انبار برمی‌گردند و خروجی‌ها از بین می‌روند.')) return;
    try {
      await StockApi.call('separations.delete', <String, dynamic>{'id': widget.id});
      SyncService.I.syncNow(pull: true);
      if (mounted) Navigator.pop(context);
    } on StockApiException catch (e) {
      if (mounted) snack(context, e.message);
    }
  }

  Future<void> _label(Map<String, dynamic> o) async {
    final File file = await PdfService.buildStockCard(
      code: '${o['code'] ?? '-'}',
      totalWeight: _d(o['kg']),
      netWeight: _d(o['kg']),
      smallSacks: _d(o['small_sacks']),
      largeSacks: _d(o['large_sacks']),
    );
    if (mounted) await PdfOutput.show(context, file);
  }

  @override
  Widget build(BuildContext context) {
    final Map<String, dynamic>? s = _s;
    return Scaffold(
      appBar: AppBar(title: const Text('جزئیات جداسازی'), actions: const <Widget>[GuideButton('separation')]),
      body: s == null
          ? Center(child: _err == null ? const CircularProgressIndicator() : Padding(padding: const EdgeInsets.all(24), child: Text(_err!)))
          : ListView(padding: const EdgeInsets.all(12), children: <Widget>[
              if (widget.id > 0) ...<Widget>[
                VoucherStatusChip(sourceType: 'sep', sourceId: '${widget.id}'),
                VoucherLinkButton(sourceType: 'sep', sourceId: '${widget.id}'),
              ], // T16.7
              infoRow('تاریخ', jalaliDate('${s['date']}')),
              infoRow('جمع ورودی', '${faNum(_d(s['input_kg']), dec: 3)} کیلو'),
              infoRow('ضایعات', '${faNum(_d(s['waste_kg']), dec: 3)} کیلو'),
              infoRow('دستمزد', Fmt.money(_d(s['labor_cost']))),
              infoRow('حمل', Fmt.money(_d(s['transport_cost']))),
              if (_d(s['abnormal_cost']) > 0) infoRow('ضایعات غیرعادی (هزینهٔ دوره)', Fmt.money(_d(s['abnormal_cost']))),
              if ('${s['note'] ?? ''}'.isNotEmpty) infoRow('توضیحات', '${s['note']}'),
              sectionTitle(context, 'ورودی‌ها'),
              for (final Map<String, dynamic> i in ReturnsHelp.maps(s['inputs']))
                Card(
                  child: ListTile(
                    dense: true,
                    title: Text('${i['type_name'] ?? ''}  •  ${i['code'] ?? ''}'),
                    subtitle: Text('${faNum(_d(i['kg']), dec: 3)} کیلو  •  ارزش ${Fmt.money(_d(i['cost']))}'),
                    onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => LotLineageScreen(lotId: _d(i['lot_id']).toInt()))),
                  ),
                ),
              sectionTitle(context, 'خروجی‌ها (محصول جداسازی)'),
              for (final Map<String, dynamic> o in ReturnsHelp.maps(s['outputs']))
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                      Text('${o['type_name'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.bold)),
                      Text('کد ردیابی: ${o['code'] ?? '-'}'),
                      Text('${faNum(_d(o['kg']), dec: 3)} کیلو  •  هزینه ${Fmt.money(_d(o['cost']))}  •  فی ${Fmt.money(_d(o['unit_cost']), label: false)}'),
                      if (isPrintableCode(o['code'] as String?)) BarcodeBox('${o['code']}', height: 48),
                      Row(children: <Widget>[
                        TextButton.icon(
                          onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => LotLineageScreen(lotId: _d(o['lot_id']).toInt()))),
                          icon: const Icon(Icons.account_tree_outlined),
                          label: const Text('ردیابی'),
                        ),
                        TextButton.icon(onPressed: () => _label(o), icon: const Icon(Icons.print_outlined), label: const Text('چاپ برچسب A6')),
                      ]),
                    ]),
                  ),
                ),
              if (s['check'] is Map) ...<Widget>[
                sectionTitle(context, 'کنترل تطبیق'),
                infoRow('اختلاف جرم', '${faNum(_d((s['check'] as Map)['mass_diff_kg']), dec: 3)} کیلو'),
                infoRow('اختلاف هزینه', Fmt.money(_d((s['check'] as Map)['cost_diff']))),
              ],
              const SizedBox(height: 8),
              // v91 p3: ویرایش در همان فرم ثبت (همهٔ فیلدها)؛ حذف فقط وقتی از خروجی‌ها مصرف نشده
              if (StaffPerms.I.can('separations.update')) FilledButton.icon(
                onPressed: () async {
                  final bool? ok = await Navigator.push<bool>(context, MaterialPageRoute<bool>(builder: (_) => SeparationForm(existing: s)));
                  if (ok == true) _load();
                },
                icon: const Icon(Icons.edit_outlined),
                label: const Text('ویرایش جداسازی'),
              ),
              const SizedBox(height: 8),
              if (s['outputs_used'] != true)
                OutlinedButton.icon(onPressed: _delete, icon: const Icon(Icons.delete_outline), label: const Text('حذف جداسازی'))
              else
                const Text('از خروجی‌ها فروش یا مصرف شده؛ حذف ممکن نیست (ویرایش ممکن است و اسناد وابسته دوباره حساب می‌شوند).', style: TextStyle(color: Colors.black54)),
              const SizedBox(height: 24),
            ]),
    );
  }
}

// ============================ lineage ============================

/// Ancestors / descendants tree of one lot (server `lots.lineage`; covers purchases, mixes and separations).
/// Opened either with a lot id, or empty with a tracking-code box (KH… / MX… / K-…).
/// v86: «ردیابی لات» = همان «مسیر پسته» کامل (خرید، کوت، جداسازی، کارگاه داخلی/شکست/تولید، برون‌سپاری، امانی، فروش، ضایعات + PDF).
/// قبلاً فقط جداسازی و مخلوط را می‌شناخت و محصول کارگاه (مثلاً مغز شکست) را «خرید مستقیم بدون منشأ» نشان می‌داد.
/// [lotId] = شناسهٔ سرور (پاسخ‌های سرور جداسازی).
class LotLineageScreen extends StatelessWidget {
  const LotLineageScreen({super.key, this.lotId});
  final int? lotId;

  @override
  Widget build(BuildContext context) => LotChainScreen(lotId: lotId);
}

/// Bottom sheet for a separation output lot (is_mix = 2) in the inventory list.
Future<void> showSeparationLotSheet(BuildContext context, Map<String, dynamic> l) async {
  final String code = '${l['code'] ?? '-'}';
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (BuildContext ctx) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
          Text('${l['category_name']} - ${l['type_name']}', style: Theme.of(ctx).textTheme.titleMedium),
          Text('${l['code'] ?? ''}'.toUpperCase().startsWith('W') ? 'محصول کارگاه / فراوری' : 'محصول جداسازی / فراوری', style: const TextStyle(color: Colors.black54)),
          infoRow('کد ردیابی', code),
          BarcodeBox(code),
          infoRow('وزن این قلم (خالص)', '${faNum(_d(l['net_weight']))} کیلو'),
          infoRow('مانده فعلی (خالص)', '${faNum(_d(l['remaining']))} کیلو'),
          infoRow('گونی کوچک مانده', faNum(_d(l['small_left']))),
          infoRow('گونی بزرگ مانده', faNum(_d(l['large_left']))),
          if (l['ounce'] != null) infoRow('انس', faNum(_d(l['ounce']))),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: () {
              Navigator.pop(ctx);
              Navigator.push(context, MaterialPageRoute<void>(builder: (_) => LotChainScreen(code: code))); // v86: ردیابی کامل با کد (شناسهٔ محلی ≠ سرور)
            },
            icon: const Icon(Icons.account_tree_outlined),
            label: const Text('ردیابی (منشأ و مشتقات)'),
          ),
          OutlinedButton.icon(
            onPressed: () async {
              final File file = await PdfService.buildStockCard(
                code: code,
                totalWeight: _d(l['total_weight']),
                netWeight: _d(l['net_weight']),
                smallSacks: _d(l['small_sack_count']),
                largeSacks: _d(l['large_sack_count']),
              );
              if (context.mounted) await PdfOutput.show(context, file);
            },
            icon: const Icon(Icons.print_outlined),
            label: const Text('چاپ برچسب A6'),
          ),
          OutlinedButton.icon( // v87: ویرایش انس و گرم لات (مثلاً نشکن شکست)
            onPressed: () async {
              Navigator.pop(ctx);
              await editLotSpecs(context, l);
            },
            icon: const Icon(Icons.tune),
            label: Text('انس و گرم${l['ounce'] == null && l['gram'] == null ? '' : ' (انس ${l['ounce'] ?? '—'} / گرم ${l['gram'] ?? '—'})'}'),
          ),
        ]),
      ),
    ),
  );
}
