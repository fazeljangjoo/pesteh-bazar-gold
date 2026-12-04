import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'access_catalog.dart' show FieldGate; // v87: قسمت‌های قفل/پنهان فرم
import 'package:shared_preferences/shared_preferences.dart';

import 'db.dart';
import 'entity_store.dart' show EntityStore; // v94: کوت در جریان همگام
import 'license_service.dart';
import 'lot_print.dart' show LotPrintInput, buildLotDetailsPdf, lotWho; // v100
import 'mix_blend_calc.dart'; // v100
import 'pdf_output.dart' show PdfOutput;
import 'perms.dart' show StaffPerms;
import 'processing_flow_ui.dart' show askEndReport;
import 'returns_ui.dart' show ReturnsHelp; // v95: شناسهٔ سرور لات‌ها
import 'sync_service.dart'; // v95
import 'utils.dart';
import 'warehouse_ui.dart';
import 'widgets.dart';

/// v86 — «کوت‌ریزی» به‌صورت فرایند (فایل مشترک اندروید و ویندوز):
///   ۱) انتخاب لات‌ها مثل فرم خط شکست: فهرست با نام فروشنده/نام کوت، کد، انس، گرم و مانده؛ بعد از انتخاب کادر مشخصات لات
///      (فروشنده/نام لات، انس، گرم، عدل کوچک و بزرگ، وزن خالص در انبار) و روبه‌رویش وزن خالص و عدل‌های برداشتی.
///   ۲) مشخصات لات جدید + «مشاهده میانگین» روبه‌روی آن.
///   تاریخ شروع و پایان؛ «ذخیره (کوت در جریان)» ⇒ پسته‌ها قاطی شده ولی مشخصات لات جدید بعداً وارد می‌شود
///   (روی همین دستگاه نگه داشته می‌شود؛ موجودی هنگام «ثبت در انبار» کم می‌شود). پایان ⇒ گزارش PDF.

double _n(dynamic v) => v is num ? v.toDouble() : (double.tryParse('${v ?? ''}') ?? 0);
String _ymd(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// یک لات مبدأ: لات + وزن خالص + عدل کوچک/بزرگ + «همه موجودی» + انبار برداشت.
class _SourceRow {
  _SourceRow({this.lot});
  int? lot;
  bool all = false;
  final weight = TextEditingController();
  final small = TextEditingController();
  final large = TextEditingController();
  String? wh;
  void dispose() {
    weight.dispose();
    small.dispose();
    large.dispose();
  }
}

/// کوت‌ریزی‌های «در جریان» روی همین دستگاه (پسته قاطی شده، مشخصات لات جدید هنوز ثبت نشده).
/// «کوت در جریان». v94: روی سرور (موجودیت `mix_processes`) و همگام بین دستگاه‌ها؛
/// تا وقتی سرور این بخش را ندارد، مثل قبل فقط روی همین دستگاه (SharedPreferences). موارد محلی قبلی یک بار به سرور منتقل می‌شوند.
class MixProcessStore {
  MixProcessStore._();
  static const String _k = 'mix_process_v86';
  static const String _e = 'mix_processes';

  static Future<bool> _synced() async {
    try {
      return await EntityStore.I.isVisible(_e);
    } catch (_) {
      return false;
    }
  }

  static Future<List<Map<String, dynamic>>> _local() async {
    try {
      final SharedPreferences sp = await SharedPreferences.getInstance();
      final Object? j = jsonDecode(sp.getString(_k) ?? '[]');
      return j is List ? <Map<String, dynamic>>[for (final Object? x in j) if (x is Map) Map<String, dynamic>.from(x)] : <Map<String, dynamic>>[];
    } catch (_) {
      return <Map<String, dynamic>>[];
    }
  }

  static Future<void> _saveLocal(List<Map<String, dynamic>> l) async => (await SharedPreferences.getInstance()).setString(_k, jsonEncode(l));

  static Map<String, dynamic>? _dataOf(Map<String, dynamic> row) {
    Object? d = row['data'];
    if (d is String) {
      try {
        d = jsonDecode(d);
      } catch (_) {
        return null;
      }
    }
    return d is Map ? Map<String, dynamic>.from(d) : null;
  }

  static String _title(Map<String, dynamic> d) {
    final String n = '${(d['spec'] as Map?)?['name'] ?? ''}';
    return n.isEmpty ? 'کوت بی‌نام' : n;
  }

  /// موارد محلیِ قبل از v94 ⇒ سرور (یک بار)
  static Future<void> _migrate() async {
    final List<Map<String, dynamic>> old = await _local();
    if (old.isEmpty) return;
    for (final Map<String, dynamic> d in old.reversed) {
      await _putSynced(d);
    }
    await _saveLocal(<Map<String, dynamic>>[]);
  }

  static Future<String?> _uidOf(String key) async {
    for (final Map<String, dynamic> r in await EntityStore.I.list(_e)) {
      if ('${r['pkey']}' == key) return '${r['uid']}';
    }
    return null;
  }

  static Future<void> _putSynced(Map<String, dynamic> d) async {
    final String key = '${d['key']}';
    await EntityStore.I.save(_e, <String, dynamic>{'pkey': key, 'title': _title(d), 'data': d}, uid: await _uidOf(key));
  }

  static Future<List<Map<String, dynamic>>> list() async {
    if (!await _synced()) return _local();
    await _migrate();
    return <Map<String, dynamic>>[
      for (final Map<String, dynamic> r in await EntityStore.I.list(_e))
        if (_dataOf(r) != null) _dataOf(r)!,
    ];
  }

  static Future<void> put(Map<String, dynamic> d) async {
    if (await _synced()) return _putSynced(d);
    final List<Map<String, dynamic>> l = (await _local()).where((Map<String, dynamic> x) => x['key'] != d['key']).toList()..insert(0, d);
    await _saveLocal(l);
  }

  static Future<void> remove(String? key) async {
    if (key == null) return;
    if (await _synced()) {
      final String? uid = await _uidOf(key);
      if (uid != null) await EntityStore.I.delete(_e, uid);
      return;
    }
    await _saveLocal((await _local()).where((Map<String, dynamic> x) => x['key'] != key).toList());
  }
}

class MixForm extends StatefulWidget {
  final Map<String, dynamic>? existing;
  final Map<String, dynamic>? process; // کوت در جریان برای ادامه
  /// v96: 'sep' ⇒ شروع «جداکردن / غربال» با همین فرم (حداقل یک لات)
  final String kind;
  const MixForm({super.key, this.existing, this.process, this.kind = 'mix'});
  @override
  State<MixForm> createState() => _MixFormState();
}

class _MixFormState extends State<MixForm> with EditGuard<MixForm> {
  final _form = GlobalKey<FormState>();
  List<Map<String, dynamic>> _lots = [];
  Map<int, Map<String, dynamic>> _byId = {};
  final List<_SourceRow> _rows = [_SourceRow()];
  bool _loading = true;
  bool _saving = false;
  String? _warehouseUid;
  String? _ounceUid;
  bool _showAvg = false;
  DateTime _start = DateTime.now();
  DateTime _end = DateTime.now();
  String? _procKey; // کلید کوت در جریان
  int _procCount = 0;

  bool get _isEdit => widget.existing != null;
  bool get _sep => widget.kind == 'sep'; // v96

  List<Map<String, dynamic>> _categories = [];
  int? _categoryId;
  List<Map<String, dynamic>> _baseTypes = [];
  String? _baseType;
  final _typeName = TextEditingController();
  final _netWeight = TextEditingController();
  final _smallSack = TextEditingController();
  final _largeSack = TextEditingController();
  final _ounce = TextEditingController();
  final _gram = TextEditingController();
  final _note = TextEditingController();
  // v100: کم‌بود / زیادبود وزن (فقط یکی) و فیلدهایی که کاربر خودش عوض کرده (دیگر خودکار پر نمی‌شوند)
  MixAdj _adj = MixAdj.none;
  final _adjKg = TextEditingController();
  final Set<String> _manual = <String>{};

  /// v100: کوت‌ریزی یک‌مرحله‌ای (تازه یا ویرایش) — لات جدید از ورودی‌ها خودکار پر می‌شود. جداسازی مثل قبل مرحله‌ای است.
  bool get _oneStep => !_sep;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final lots = _isEdit ? await AppDb.I.lotsForMixEdit(widget.existing!['id'] as int) : await AppDb.I.lots();
    final cats = await AppDb.I.categories();
    final procs = await MixProcessStore.list();
    if (!mounted) return;
    setState(() {
      _lots = lots.where((e) => _n(e['is_mix']) != 3).toList();
      _byId = {for (final e in _lots) e['id'] as int: e};
      _categories = cats;
      _categoryId = cats.isNotEmpty ? cats.first['id'] as int : null;
      _procCount = procs.length;
      _loading = false;
    });
    await _loadBaseTypes();
    if (_isEdit) await _loadExisting();
    if (widget.process != null) _applyProcess(widget.process!);
  }

  Future<void> _loadExisting() async {
    final e = widget.existing!;
    final full = await AppDb.I.purchaseById(e['id'] as int) ?? e;
    final sources = await AppDb.I.mixSourcesOf(e['id'] as int);
    _typeName.text = e['type_name'] as String? ?? '';
    _netWeight.text = plain(e['net_weight'] as num);
    _smallSack.text = plain(e['small_sack_count'] as num);
    _largeSack.text = plain(e['large_sack_count'] as num);
    _ounce.text = e['ounce'] == null ? '' : plain(e['ounce'] as num);
    _gram.text = e['gram'] == null ? '' : plain(e['gram'] as num);
    _warehouseUid = e['warehouse_uid'] as String?;
    _ounceUid = e['ounce_uid'] as String?;
    _note.text = e['note'] as String? ?? '';
    _categoryId = e['category_id'] as int?;
    _baseType = e['base_type'] as String?;
    _start = DateTime.tryParse('${full['date'] ?? ''}') ?? _start;
    _end = DateTime.tryParse('${full['end_date'] ?? ''}') ?? _start;
    await _loadBaseTypes();
    for (final r in _rows) {
      r.dispose();
    }
    _rows.clear();
    var takenOld = 0.0;
    for (final s in sources) {
      final r = _SourceRow(lot: s['source_purchase_id'] as int);
      r.weight.text = plain(s['weight'] as num);
      r.small.text = plain(s['small_sacks'] as num? ?? 0);
      r.large.text = plain(s['large_sacks'] as num? ?? 0);
      takenOld += (s['weight'] as num).toDouble();
      _rows.add(r);
    }
    if (_rows.isEmpty) _rows.add(_SourceRow());
    // v100: waste مثبت = کم‌بود، منفی = زیادبود؛ کوت قدیمیِ بدون waste ⇒ از اختلاف وزن
    final num wasteOld = e['waste'] as num? ?? double.parse((takenOld - (e['net_weight'] as num).toDouble()).toStringAsFixed(3));
    final (MixAdj a, double kg) = mixAdjFromWaste(wasteOld);
    _adj = a;
    _adjKg.text = a == MixAdj.none ? '' : plain(kg);
    // همان فرم و همان مقادیر ذخیره‌شده: فیلدی که با محاسبهٔ خودکار فرق دارد «دستی» حساب می‌شود و دست نمی‌خورد
    final MixBlendFill f = _fill;
    bool differs(TextEditingController c, double? auto) {
      final double? v = parseNum(c.text);
      if (v == null && auto == null) return false;
      return v == null || auto == null || (v - auto).abs() > 0.005;
    }
    _manual.clear();
    if (differs(_smallSack, f.small)) _manual.add('small');
    if (differs(_largeSack, f.large)) _manual.add('large');
    if (differs(_ounce, f.ounce)) _manual.add('ounce');
    if (differs(_gram, f.gram)) _manual.add('gram');
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    for (final r in _rows) {
      r.dispose();
    }
    for (final c in [_typeName, _netWeight, _smallSack, _largeSack, _ounce, _gram, _adjKg, _note]) {
      c.dispose();
    }
    super.dispose();
  }

  // ───────── محاسبه‌ها ─────────
  List<_SourceRow> get _chosen => _rows.where((r) => r.lot != null && _byId[r.lot] != null).toList();
  double get _takenSum => _chosen.fold<double>(0, (s, r) => s + (parseNum(r.weight.text) ?? 0));

  /// v100: کم‌بود/زیادبود (کیلو؛ «بدون» ⇒ ۰)
  double get _adjAmount => _adj == MixAdj.none ? 0 : (parseNum(_adjKg.text) ?? 0);

  /// v100: وزن خالص لات جدید = جمع ورودی‌ها ∓ کم‌بود/زیادبود (قابل تایپ نیست)
  double get _netCalc => mixBlendNet(_takenSum, _adj, _adjAmount);

  /// v100: پرکردن خودکار از ورودی‌ها (mix_blend_calc.dart)
  MixBlendFill get _fill => mixBlendFill(<MixBlendInput>[
        for (final r in _chosen)
          MixBlendInput(
            kg: parseNum(r.weight.text) ?? 0,
            small: parseNum(r.small.text) ?? 0,
            large: parseNum(r.large.text) ?? 0,
            ounce: (_byId[r.lot]!['ounce'] as num?)?.toDouble(),
            gram: (_byId[r.lot]!['gram'] as num?)?.toDouble(),
            price: (_byId[r.lot]!['price'] as num?)?.toDouble(),
            name: _who(_byId[r.lot]!),
          ),
      ]);

  /// v100: بهای تمام‌شدهٔ هر کیلو لات جدید (میانگین وزنی فی ورودی‌ها ± سهم کم‌بود/زیادبود)؛ null ⇒ قابل محاسبه نیست
  double? get _costCalc {
    final double? p = _fill.price;
    return p == null ? null : mixBlendCost(p, _takenSum, _adj, _adjAmount);
  }

  /// v100: نوشتن مقادیر محاسبه‌شده در فیلدهای لات جدید (فیلدی که کاربر خودش عوض کرده دست نمی‌خورد).
  void _autoFill() {
    if (!_oneStep) return;
    final MixBlendFill f = _fill;
    String t(double? v, int dec) => v == null ? '' : plain(double.parse(v.toStringAsFixed(dec)));
    _netWeight.text = _takenSum > 0 ? plain(_netCalc) : '';
    if (!_manual.contains('small')) _smallSack.text = f.small > 0 ? t(f.small, 2) : '';
    if (!_manual.contains('large')) _largeSack.text = f.large > 0 ? t(f.large, 2) : '';
    if (!_manual.contains('ounce')) _ounce.text = t(f.ounce, 2);
    if (!_manual.contains('gram')) _gram.text = t(f.gram, 2);
  }

  /// setState + پرکردن خودکار (بعد از هر تغییر ورودی‌ها یا کم‌بود/زیادبود)
  void _changed([VoidCallback? fn]) => setState(() {
        fn?.call();
        _autoFill();
      });

  /// میانگین وزنی گرم/انس/فی بر اساس وزن برداشتی (جنس بی‌مقدار ⇒ «قابل محاسبه نیست»).
  ({double? gram, double? ounce, double? price, double w, List<String> noGram, List<String> noOunce, List<String> noPrice}) get _avg {
    final MixBlendFill f = _fill;
    return (gram: f.gram, ounce: f.ounce, price: f.price, w: f.kg, noGram: f.noGram, noOunce: f.noOunce, noPrice: f.noPrice);
  }

  static String _who(Map<String, dynamic> e) {
    final String seller = '${e['seller'] ?? ''}'.trim();
    if (_n(e['is_mix']) == 1) return 'کوت: ${e['type_name'] ?? ''}';
    return seller.isNotEmpty ? seller : '${e['category_name'] ?? ''} ${e['type_name'] ?? ''}'.trim();
  }

  String? _rowError(_SourceRow r) {
    final e = _byId[r.lot];
    if (e == null) return null;
    double kg = 0, sm = 0, lg = 0;
    for (final x in _rows) {
      if (x.lot != r.lot) continue;
      kg += parseNum(x.weight.text) ?? 0;
      sm += parseNum(x.small.text) ?? 0;
      lg += parseNum(x.large.text) ?? 0;
    }
    final out = <String>[];
    if (kg > _n(e['remaining']) + 1e-6) out.add('وزن از موجودی (${faNum(_n(e['remaining']))} کیلو) بیشتر است');
    if (sm > _n(e['small_left']) + 1e-6) out.add('عدل کوچک از موجودی (${faNum(_n(e['small_left']))}) بیشتر است');
    if (lg > _n(e['large_left']) + 1e-6) out.add('عدل بزرگ از موجودی (${faNum(_n(e['large_left']))}) بیشتر است');
    return out.isEmpty ? null : out.join(' • ');
  }

  void _fillAll(_SourceRow r) {
    final e = _byId[r.lot];
    if (!r.all || e == null) return;
    r.weight.text = plain(_n(e['remaining']));
    r.small.text = plain(_n(e['small_left']));
    r.large.text = plain(_n(e['large_left']));
  }

  // ───────── کوت در جریان ─────────
  Map<String, dynamic> _processData() => <String, dynamic>{
        'key': _procKey ?? 'mp${DateTime.now().microsecondsSinceEpoch}',
        'start': _ymd(_start),
        'saved_at': DateTime.now().toIso8601String(),
        'rows': [
          for (final r in _chosen) {'lot': r.lot, 'kg': r.weight.text, 'small': r.small.text, 'large': r.large.text, 'wh': r.wh},
        ],
        'spec': {
          'cat': _categoryId, 'base': _baseType, 'name': _typeName.text, 'net': _netWeight.text,
          'adj': _adj.name, 'adj_kg': _adjKg.text, 'manual': _manual.toList(), // v100 (به‌جای waste)
          'small': _smallSack.text, 'large': _largeSack.text, 'ounce': _ounce.text, 'gram': _gram.text, 'note': _note.text,
        },
      };

  void _applyProcess(Map<String, dynamic> p) {
    _procKey = '${p['key']}';
    _start = DateTime.tryParse('${p['start'] ?? ''}') ?? _start;
    for (final r in _rows) {
      r.dispose();
    }
    _rows.clear();
    for (final Object? x in (p['rows'] as List? ?? const [])) {
      if (x is! Map) continue;
      final r = _SourceRow(lot: (x['lot'] as num?)?.toInt());
      if (r.lot != null && !_byId.containsKey(r.lot)) continue; // لات دیگر موجود نیست
      r.weight.text = '${x['kg'] ?? ''}';
      r.small.text = '${x['small'] ?? ''}';
      r.large.text = '${x['large'] ?? ''}';
      r.wh = x['wh'] as String?;
      _rows.add(r);
    }
    if (_rows.isEmpty) _rows.add(_SourceRow());
    final Map sp = p['spec'] is Map ? p['spec'] as Map : const {};
    if (sp['cat'] is num && _categories.any((c) => c['id'] == sp['cat'])) _categoryId = (sp['cat'] as num).toInt();
    _baseType = sp['base'] as String?;
    _typeName.text = '${sp['name'] ?? ''}';
    _netWeight.text = '${sp['net'] ?? ''}';
    // v100: کم‌بود/زیادبود؛ پیش‌نویس قدیمی با «ضایعات» ⇒ کم‌بود
    final MixAdj a = MixAdj.values.firstWhere((MixAdj x) => x.name == sp['adj'], orElse: () => MixAdj.none);
    final double oldWaste = parseNum('${sp['waste'] ?? ''}') ?? 0;
    _adj = a != MixAdj.none ? a : (oldWaste > 0 ? MixAdj.shortage : MixAdj.none);
    _adjKg.text = a != MixAdj.none ? '${sp['adj_kg'] ?? ''}' : (oldWaste > 0 ? plain(oldWaste) : '');
    _manual
      ..clear()
      ..addAll(<String>[for (final Object? m in (sp['manual'] as List? ?? const <Object?>[])) '$m']);
    _smallSack.text = '${sp['small'] ?? ''}';
    _largeSack.text = '${sp['large'] ?? ''}';
    _ounce.text = '${sp['ounce'] ?? ''}';
    _gram.text = '${sp['gram'] ?? ''}';
    _note.text = '${sp['note'] ?? ''}';
    _loadBaseTypes();
    if (mounted) _changed();
  }

  /// v95: «شروع کوت‌ریزی» (mixes.open، آنلاین): حداقل دو لات + نام لات جدید؛ وزن و عدل‌ها همین حالا از لات‌ها برداشته و به لات کوت
  /// («کوت در جریان») منتقل می‌شود تا در انبار کار دیگری رویشان انجام نشود. خروجی‌ها بعداً در «بستن کوت» ثبت می‌شوند.
  Future<void> _startStaged() async {
    final List<_SourceRow> sel = _chosen.where((r) => (parseNum(r.weight.text) ?? 0) > 0).toList();
    if (sel.map((r) => r.lot).toSet().length < (_sep ? 1 : 2)) return snack(context, _sep ? 'حداقل یک لات ورودی با وزن انتخاب کنید' : 'برای کوت‌ریزی حداقل دو جنس (لات) ورودی با وزن انتخاب کنید');
    for (final r in sel) {
      final err = _rowError(r);
      if (err != null) return snack(context, err);
    }
    if (_categoryId == null) return snack(context, 'دستهٔ لات جدید را انتخاب کنید');
    if (_typeName.text.trim().isEmpty) return snack(context, _sep ? 'نام این جداسازی را وارد کنید' : 'نام لات جدید را وارد کنید');
    if (!await confirm(context, '${_sep ? 'جداسازی' : 'کوت‌ریزی'} شروع شود؟\n${faNum(_takenSum)} کیلو از ${faNum(sel.length, dec: 0)} لات همین حالا از انبار برداشته و به «${_typeName.text.trim()}» منتقل می‌شود.')) return;
    if (!mounted) return;
    setState(() => _saving = true);
    try {
      await SyncService.I.syncNow(pull: false); // تغییرات ارسال‌نشدهٔ همین لات‌ها اول برسند
      final int? cat = _categoryId == null ? null : await ReturnsHelp.serverId('cat', _categoryId!);
      final List<Map<String, dynamic>> sources = <Map<String, dynamic>>[
        for (final r in sel)
          <String, dynamic>{
            'purchase_id': await ReturnsHelp.serverId('purchase', r.lot!),
            'weight': parseNum(r.weight.text) ?? 0,
            'small_sacks': parseNum(r.small.text),
            'large_sacks': parseNum(r.large.text),
            if (r.wh != null) 'warehouse_uid': r.wh,
          },
      ];
      final Map<String, dynamic> res = await StockApi.call('mixes.open', <String, dynamic>{
        'kind': widget.kind, // v96
        'date': _start.toIso8601String().substring(0, 10),
        'category_id': cat,
        'type_name': _typeName.text.trim(),
        if (_baseType != null) 'base_type': _baseType,
        if (_note.text.trim().isNotEmpty) 'note': _note.text.trim(),
        if (_warehouseUid != null) 'warehouse_uid': _warehouseUid,
        'sources': sources,
      });
      await MixProcessStore.remove(_procKey);
      SyncService.I.pollNow();
      if (!mounted) return;
      snack(context, '${_sep ? 'جداسازی' : 'کوت'} «${res['code'] ?? ''}» شروع شد؛ ورودی و خروجی‌ها را در صفحهٔ همین فرایند (کارت «در جریان» انبار) ثبت و در پایان آن را ببندید');
      Navigator.pop(context);
    } on StockApiException catch (e) {
      if (mounted) snack(context, e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _saveProcess() async {
    if (_chosen.isEmpty) return snack(context, 'حداقل یک لات را انتخاب کنید');
    for (final r in _chosen) {
      final err = _rowError(r);
      if (err != null) return snack(context, err);
    }
    final d = _processData();
    await MixProcessStore.put(d);
    _procKey = '${d['key']}';
    if (!mounted) return;
    snack(context, 'کوت‌ریزی «در جریان» ذخیره شد؛ بعداً مشخصات لات جدید را وارد و «ثبت در انبار» کنید');
    Navigator.pop(context);
  }

  Future<void> _openProcesses() async {
    final list = await MixProcessStore.list();
    if (!mounted) return;
    final Map<String, dynamic>? pick = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          const ListTile(title: Text('کوت‌ریزی‌های در جریان', style: TextStyle(fontWeight: FontWeight.bold))),
          if (list.isEmpty) const ListTile(title: Text('کوت‌ریزی در جریانی نیست')),
          for (final p in list)
            ListTile(
              leading: const Icon(Icons.pending_actions),
              title: Text('${'${(p['spec'] as Map?)?['name'] ?? ''}'.isEmpty ? 'کوت بی‌نام' : (p['spec'] as Map)['name']}  •  شروع ${jalaliDate('${p['start'] ?? ''}')}'),
              subtitle: Text('${faNum((p['rows'] as List?)?.length ?? 0, dec: 0)} لات  •  '
                  '${faNum(((p['rows'] as List?) ?? const []).fold<double>(0, (s, x) => s + (parseNum('${(x as Map)['kg'] ?? ''}') ?? 0)))} کیلو'),
              trailing: IconButton(
                tooltip: 'حذف',
                icon: const Icon(Icons.delete_outline),
                onPressed: () async {
                  await MixProcessStore.remove('${p['key']}');
                  if (ctx.mounted) Navigator.pop(ctx);
                },
              ),
              onTap: () => Navigator.pop(ctx, p),
            ),
        ]),
      ),
    );
    final procs = await MixProcessStore.list();
    if (mounted) setState(() => _procCount = procs.length);
    if (pick != null) _applyProcess(pick);
  }

  // ───────── ثبت نهایی ─────────
  Future<void> _save() async {
    if (_saving) return;
    if (!_form.currentState!.validate()) return;
    final sel = _chosen;
    if (sel.isEmpty) return snack(context, 'حداقل یک لات مبدأ را انتخاب کنید');
    if (_takenSum <= 0) return snack(context, 'وزنی که از انبار برمی‌دارید را وارد کنید');
    for (final r in sel) {
      final err = _rowError(r);
      if (err != null) return snack(context, err);
    }
    if (_end.isBefore(DateTime(_start.year, _start.month, _start.day))) return snack(context, 'تاریخ پایان نمی‌تواند قبل از تاریخ شروع باشد');
    if (_categoryId == null) return snack(context, 'دسته را انتخاب کنید');
    if (_baseType == null || _baseType!.isEmpty) return snack(context, 'نوع پسته (زیردسته) را انتخاب کنید');
    if (_typeName.text.trim().isEmpty) return snack(context, 'نام لات جدید را وارد کنید');
    // v100: کوت تازه حداقل دو لات (مثل شروع مرحله‌ای)؛ وزن خالص = جمع ورودی‌ها ∓ کم‌بود/زیادبود
    if (!_isEdit && sel.where((r) => (parseNum(r.weight.text) ?? 0) > 0).map((r) => r.lot).toSet().length < 2) {
      return snack(context, 'برای کوت‌ریزی حداقل دو جنس (لات) ورودی با وزن انتخاب کنید');
    }
    if (_adj != MixAdj.none && _adjAmount <= 0) return snack(context, 'مقدار ${_adj == MixAdj.shortage ? 'کم‌بود' : 'زیادبود'} را وارد کنید یا «بدون» را انتخاب کنید');
    final net = _netCalc;
    if (net <= 0) return snack(context, 'کم‌بود نمی‌تواند به اندازهٔ کل وزن ورودی باشد');
    final double waste = mixAdjWaste(_adj, double.parse(_adjAmount.toStringAsFixed(3)));
    setState(() => _saving = true);
    try {
      // یک لات چند بار ⇒ جمع (همان قاعدهٔ سرور)
      final Map<int, Map<String, dynamic>> agg = {};
      for (final r in sel) {
        final w = parseNum(r.weight.text) ?? 0;
        if (w <= 0) continue;
        final a = agg.putIfAbsent(r.lot!, () => {'purchase_id': r.lot, 'weight': 0.0, 'small_sacks': 0.0, 'large_sacks': 0.0});
        a['weight'] = (a['weight'] as double) + w;
        a['small_sacks'] = (a['small_sacks'] as double) + (parseNum(r.small.text) ?? 0);
        a['large_sacks'] = (a['large_sacks'] as double) + (parseNum(r.large.text) ?? 0);
        if (r.wh != null) a['warehouse_uid'] = r.wh;
      }
      final sources = agg.values.toList();
      final String? note = _note.text.trim().isEmpty ? null : _note.text.trim();
      final ok = await saveConfirmed(context, () async {
        if (_isEdit) {
          await AppDb.I.updateMix(
            mixPurchaseId: widget.existing!['id'] as int,
            categoryId: _categoryId!,
            typeName: _typeName.text.trim(),
            baseType: _baseType,
            sources: sources,
            netWeight: net,
            smallSackCount: parseNum(_smallSack.text) ?? 0.0,
            largeSackCount: parseNum(_largeSack.text) ?? 0.0,
            ounce: parseNum(_ounce.text),
            gram: parseNum(_gram.text),
            waste: waste,
            note: note,
            warehouseUid: _warehouseUid,
            ounceUid: _ounceUid,
            uidsGiven: true,
            date: _ymd(_start),
            endDate: _ymd(_end),
          );
        } else {
          await AppDb.I.createMix(
            categoryId: _categoryId!,
            typeName: _typeName.text.trim(),
            baseType: _baseType,
            sources: sources,
            netWeight: net,
            smallSackCount: parseNum(_smallSack.text) ?? 0.0,
            largeSackCount: parseNum(_largeSack.text) ?? 0.0,
            ounce: parseNum(_ounce.text),
            gram: parseNum(_gram.text),
            waste: waste,
            note: note,
            warehouseUid: _warehouseUid,
            ounceUid: _ounceUid,
            date: _ymd(_start),
            endDate: _ymd(_end),
          );
        }
      }, successMsg: _isEdit ? 'کوت‌ریزی ویرایش شد' : 'کوت‌ریزی تمام شد و لات جدید به انبار اضافه شد');
      if (!mounted || !ok) return;
      await MixProcessStore.remove(_procKey);
      if (mounted && await askEndReport(context) && mounted) await _report();
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) snack(context, e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// گزارش PDF کوت‌ریزی (v100: همان چاپ مشخصات لات): هر لات ورودی با فروشنده/نام لات، نوع و دسته، گرم، انس و فی هر کیلو،
  /// و مشخصات لات نهایی (وزن، عدل‌ها، انس، گرم، کم‌بود/زیادبود و بهای تمام‌شدهٔ هر کیلو). فی‌ها فقط با مجوز قیمت.
  Future<void> _report() async {
    final a = _avg;
    final bool price = StaffPerms.I.canPriceIn('mixing'); // v87
    final double net = _netCalc, adj = _adjAmount;
    final double? cost = _costCalc;
    final cat = _categories.where((c) => c['id'] == _categoryId).map((c) => '${c['name']}').join();
    final File f = await buildLotDetailsPdf(
      title: 'گزارش کوت‌ریزی — ${_typeName.text.trim()}',
      subtitle: 'شروع ${jalaliDateFromDt(_start)}  •  پایان ${jalaliDateFromDt(_end)}',
      kv: <List<String>>[
        <String>['لات نهایی', '$cat — ${_baseType ?? ''} — ${_typeName.text.trim()}', 'b'],
        <String>['جمع وزن ورودی‌ها (خالص)', '${faNum(_takenSum)} کیلو'],
        if (_adj == MixAdj.shortage && adj > 0) <String>['کم‌بود وزن', '${faNum(adj)} کیلو'],
        if (_adj == MixAdj.surplus && adj > 0) <String>['زیادبود وزن', '${faNum(adj)} کیلو'],
        <String>['وزن خالص لات نهایی', '${faNum(net)} کیلو', 'b'],
        <String>['عدل کوچک / بزرگ', '${faNum(parseNum(_smallSack.text) ?? 0, dec: 0)} / ${faNum(parseNum(_largeSack.text) ?? 0, dec: 0)}'],
        <String>['انس', parseNum(_ounce.text) == null ? '—' : faNum(parseNum(_ounce.text)!, dec: 2)],
        <String>['گرم', parseNum(_gram.text) == null ? '—' : faNum(parseNum(_gram.text)!, dec: 2)],
        <String>['میانگین وزنی ورودی‌ها (انس / گرم)', '${a.ounce == null ? '—' : faNum(a.ounce!, dec: 2)} / ${a.gram == null ? '—' : faNum(a.gram!, dec: 2)}'],
        if (price) <String>['میانگین وزنی فی ورودی‌ها', a.price == null ? 'قابل محاسبه نیست' : faNum(a.price!, dec: 0)],
        if (price) <String>['بهای تمام‌شدهٔ هر کیلو', cost == null ? 'قابل محاسبه نیست' : faNum(cost, dec: 0), 'b'],
        if (_note.text.trim().isNotEmpty) <String>['توضیحات', _note.text.trim()],
      ],
      inputs: <LotPrintInput>[
        for (final r in _chosen)
          LotPrintInput(
            code: '${_byId[r.lot]!['code'] ?? ''}',
            who: lotWho(_byId[r.lot]!),
            type: '${_byId[r.lot]!['type_name'] ?? ''} — ${_byId[r.lot]!['category_name'] ?? ''}',
            kg: parseNum(r.weight.text) ?? 0,
            small: parseNum(r.small.text) ?? 0,
            large: parseNum(r.large.text) ?? 0,
            ounce: (_byId[r.lot]!['ounce'] as num?)?.toDouble(),
            gram: (_byId[r.lot]!['gram'] as num?)?.toDouble(),
            price: (_byId[r.lot]!['price'] as num?)?.toDouble(),
          ),
      ],
      showPrice: price,
      signatures: const ['مسئول کوت‌ریزی', 'انباردار'],
    );
    if (mounted) await PdfOutput.show(context, f);
  }

  // ───────── ویجت‌ها ─────────
  Widget _lotDropdown(_SourceRow r) {
    final cur = _byId[r.lot];
    // v100: لاتی که در ردیف دیگری انتخاب شده در فهرست این ردیف نمی‌آید
    final Set<int> taken = <int>{for (final x in _rows) if (!identical(x, r) && x.lot != null) x.lot!};
    final List<Map<String, dynamic>> lots = _lots.where((e) => !taken.contains(e['id'] as int)).toList();
    return DropdownButtonFormField<int>(
      key: ValueKey('ml-${identityHashCode(r)}-${lots.length}'),
      initialValue: cur == null ? null : r.lot,
      isExpanded: true,
      itemHeight: 56,
      decoration: const InputDecoration(labelText: 'لات', border: OutlineInputBorder()),
      selectedItemBuilder: (_) => [
        for (final e in lots) Align(alignment: AlignmentDirectional.centerStart, child: Text('${_who(e)}  ·  ${e['code'] ?? ''}', overflow: TextOverflow.ellipsis)),
      ],
      items: [
        for (final e in lots)
          DropdownMenuItem<int>(
            value: e['id'] as int,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_who(e), overflow: TextOverflow.ellipsis),
              Text(
                '${e['code'] ?? ''}  ·  ${e['category_name'] ?? ''} ${e['type_name'] ?? ''}'
                '${e['ounce'] == null ? '' : '  ·  انس ${faNum(e['ounce'] as num, dec: 2)}'}'
                '${e['gram'] == null ? '' : '  ·  گرم ${faNum(e['gram'] as num, dec: 2)}'}'
                '  ·  ${faNum(_n(e['remaining']))} کیلو',
                style: TextStyle(fontSize: 11, color: Theme.of(context).hintColor),
                overflow: TextOverflow.ellipsis,
              ),
            ]),
          ),
      ],
      onChanged: (v) => _changed(() {
        r.lot = v;
        r.wh = null;
        _fillAll(r);
      }),
    );
  }

  Widget _lotInfo(Map<String, dynamic> e) {
    final th = Theme.of(context);
    Widget kv(String k, String v) => Text.rich(
          TextSpan(children: [TextSpan(text: '$k: ', style: TextStyle(color: th.hintColor)), TextSpan(text: v, style: const TextStyle(fontWeight: FontWeight.w600))]),
          style: const TextStyle(fontSize: 12.5),
        );
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: th.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: th.dividerColor),
      ),
      child: Wrap(spacing: 16, runSpacing: 4, children: [
        kv(_n(e['is_mix']) == 1 ? 'نام لات (کوت)' : 'فروشنده / نام لات', _n(e['is_mix']) == 1 ? '${e['type_name'] ?? ''}' : _who(e)),
        kv('کد', '${e['code'] ?? '-'}'),
        kv('انس', e['ounce'] == null ? '—' : faNum(e['ounce'] as num, dec: 2)),
        kv('گرم', e['gram'] == null ? '—' : faNum(e['gram'] as num, dec: 2)),
        kv('عدل کوچک', faNum(_n(e['small_left']), dec: 0)),
        kv('عدل بزرگ', faNum(_n(e['large_left']), dec: 0)),
        kv('وزن خالص در انبار', '${faNum(_n(e['remaining']))} کیلو'),
        if (LicenseService.I.isFx.value && e['price_usd'] != null) kv('فی دلاری', faUsd(e['price_usd'] as num, dec: 3)),
      ]),
    );
  }

  Widget _qty(_SourceRow r) {
    TextFormField f(TextEditingController c, String l, {bool req = false}) => TextFormField(
          controller: c,
          enabled: !r.all,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(labelText: l, border: const OutlineInputBorder(), isDense: true),
          onChanged: (_) => _changed(),
          validator: req
              ? (v) {
                  final n = parseNum(v);
                  return (n == null || n <= 0) ? 'وزن را وارد کنید' : null;
                }
              : null,
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      f(r.weight, 'وزن خالص برداشتی (کیلو)', req: true),
      const SizedBox(height: 8),
      Row(children: [
        Expanded(child: f(r.small, 'عدل کوچک')),
        const SizedBox(width: 6),
        Expanded(child: f(r.large, 'عدل بزرگ')),
      ]),
      CheckboxListTile(
        value: r.all,
        dense: true,
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        title: const Text('همه موجودی'),
        onChanged: r.lot == null
            ? null
            : (v) => _changed(() {
                  r.all = v ?? false;
                  _fillAll(r);
                }),
      ),
      if (r.lot != null) SaleWarehouseField(key: ValueKey('mw-${identityHashCode(r)}-${r.lot}'), lotId: r.lot!, onChanged: (v) => r.wh = v),
    ]);
  }

  Widget _rowCard(int i, bool wide) {
    final r = _rows[i];
    final e = _byId[r.lot];
    final err = _rowError(r);
    final left = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: _lotDropdown(r)),
        if (_rows.length > 1)
          IconButton(tooltip: 'حذف لات', icon: const Icon(Icons.remove_circle_outline), onPressed: () => _changed(() => _rows.removeAt(i).dispose())),
      ]),
      if (e != null) _lotInfo(e),
    ]);
    return Card(
      key: ObjectKey(r),
      margin: const EdgeInsets.only(top: 8),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (wide)
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(flex: 3, child: left), const SizedBox(width: 10), Expanded(flex: 2, child: _qty(r))])
          else ...[left, const SizedBox(height: 8), _qty(r)],
          if (err != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(err, style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 12.5))),
        ]),
      ),
    );
  }

  Widget _avgCard() {
    final scheme = Theme.of(context).colorScheme;
    final a = _avg;
    if (a.w <= 0) return const Card(child: Padding(padding: EdgeInsets.all(12), child: Text('وزن برداشتی هر لات را وارد کنید تا میانگین محاسبه شود.')));
    return Card(
      color: scheme.primaryContainer.withValues(alpha: 0.35),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          infoRow('میانگین گرم', a.gram == null ? 'قابل محاسبه نیست' : faNum(a.gram!, dec: 2), valueColor: a.gram == null ? scheme.error : null),
          infoRow('میانگین انس', a.ounce == null ? 'قابل محاسبه نیست' : faNum(a.ounce!, dec: 2), valueColor: a.ounce == null ? scheme.error : null),
          if (StaffPerms.I.canPriceIn('mixing') /* v100: بدون مجوز قیمت ⇒ فی نمایش داده نمی‌شود */)
            infoRow('میانگین قیمت (فی)', a.price == null ? 'قابل محاسبه نیست' : faNum(a.price!, dec: 0), valueColor: a.price == null ? scheme.error : null),
          if (a.noGram.isNotEmpty) Text('⚠ بدون گرم: ${a.noGram.join('، ')}', style: TextStyle(color: scheme.error, fontSize: 12)),
          if (a.noOunce.isNotEmpty) Text('⚠ بدون انس: ${a.noOunce.join('، ')}', style: TextStyle(color: scheme.error, fontSize: 12)),
          if (a.noPrice.isNotEmpty && StaffPerms.I.canPriceIn('mixing')) Text('⚠ بدون قیمت: ${a.noPrice.join('، ')}', style: TextStyle(color: scheme.error, fontSize: 12)),
          Text('میانگین وزنی بر اساس وزن برداشتی از هر لات (${faNum(a.w)} کیلو).', style: const TextStyle(color: Colors.black54, fontSize: 12)),
        ]),
      ),
    );
  }

  /// v100: مشخصات محاسبه‌شدهٔ لات جدید (وزن ثابت، کم‌بود/زیادبود، عدل‌ها، انس، گرم و بها) — همه به‌جز وزن قابل تغییر.
  Widget _calcSection() {
    final scheme = Theme.of(context).colorScheme;
    final bool price = StaffPerms.I.canPriceIn('mixing');
    final double? cost = _costCalc, avgP = _fill.price;
    Widget manualField(TextEditingController c, String key, String label) => numField(c, label, hint: '0', onChanged: () => setState(() => _manual.add(key)));
    return Card(
      color: scheme.secondaryContainer.withValues(alpha: 0.35),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const Expanded(child: Text('محاسبه‌شده از لات‌های ورودی (قابل تغییر)', style: TextStyle(fontWeight: FontWeight.bold))),
            if (_manual.isNotEmpty)
              TextButton.icon(
                onPressed: () => _changed(_manual.clear),
                icon: const Icon(Icons.refresh, size: 18),
                label: const Text('محاسبهٔ دوباره'),
              ),
          ]),
          const SizedBox(height: 8),
          SegmentedButton<MixAdj>(
            segments: const <ButtonSegment<MixAdj>>[
              ButtonSegment<MixAdj>(value: MixAdj.none, label: Text('بدون کم/زیاد')),
              ButtonSegment<MixAdj>(value: MixAdj.shortage, label: Text('کم‌بود')),
              ButtonSegment<MixAdj>(value: MixAdj.surplus, label: Text('زیادبود')),
            ],
            selected: <MixAdj>{_adj},
            showSelectedIcon: false,
            onSelectionChanged: (Set<MixAdj> v) => _changed(() {
              _adj = v.first;
              if (_adj == MixAdj.none) _adjKg.clear();
            }),
          ),
          const SizedBox(height: 8),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (_adj != MixAdj.none) ...[
              Expanded(child: numField(_adjKg, _adj == MixAdj.shortage ? 'کم‌بود (کیلو)' : 'زیادبود (کیلو)', required: true, onChanged: () => _changed())),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: TextFormField(
                  key: ValueKey<String>('net-${_netWeight.text}'),
                  initialValue: _netWeight.text,
                  readOnly: true,
                  enabled: false,
                  decoration: InputDecoration(
                    labelText: 'وزن خالص لات جدید (کیلو)',
                    helperText: _adj == MixAdj.none ? 'جمع وزن ورودی‌ها' : (_adj == MixAdj.shortage ? 'جمع ورودی‌ها − کم‌بود' : 'جمع ورودی‌ها + زیادبود'),
                    border: const OutlineInputBorder(),
                  ),
                ),
              ),
            ),
          ]),
          Row(children: [
            Expanded(child: manualField(_smallSack, 'small', 'عدل کوچک')),
            const SizedBox(width: 8),
            Expanded(child: manualField(_largeSack, 'large', 'عدل بزرگ')),
            const SizedBox(width: 8),
            Expanded(child: manualField(_ounce, 'ounce', 'انس')),
            const SizedBox(width: 8),
            Expanded(child: manualField(_gram, 'gram', 'گرم')),
          ]),
          if (price) ...[
            infoRow('میانگین وزنی فی ورودی‌ها', avgP == null ? 'قابل محاسبه نیست' : faNum(avgP, dec: 0), valueColor: avgP == null ? scheme.error : null),
            infoRow('بهای تمام‌شدهٔ هر کیلو لات جدید', cost == null ? 'قابل محاسبه نیست' : faNum(cost, dec: 0), valueColor: cost == null ? scheme.error : scheme.primary),
            if (_adj != MixAdj.none && _adjAmount > 0)
              Text(
                '${_adj == MixAdj.shortage ? 'کم‌بود' : 'زیادبود'}: ${faNum(_adjAmount)} کیلو × فی ÷ وزن کوت (${faNum(_netCalc)} کیلو) '
                '${_adj == MixAdj.shortage ? 'به' : 'از'} بهای هر کیلو ${_adj == MixAdj.shortage ? 'اضافه' : 'کم'} می‌شود.',
                style: const TextStyle(color: Colors.black54, fontSize: 12),
              ),
          ],
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    final String title = _isEdit ? 'ویرایش کوت‌ریزی' : (_sep ? 'جداکردن / غربال' : 'کوت‌ریزی'); // v96
    if (_lots.isEmpty) return Scaffold(appBar: AppBar(title: Text(title)), body: const Center(child: Text('انبار خالی است')));
    return Scaffold(
      appBar: AppBar(title: Text(title), actions: [
        if (!_isEdit)
          IconButton(
            tooltip: 'کوت‌ریزی‌های در جریان',
            onPressed: _openProcesses,
            icon: Badge(isLabelVisible: _procCount > 0, label: Text(faNum(_procCount, dec: 0)), child: const Icon(Icons.pending_actions)),
          ),
      ]),
      body: Form(
        key: _form,
        child: LayoutBuilder(builder: (context, c) {
          final bool wide = c.maxWidth >= 760;
          return ListView(padding: const EdgeInsets.all(14), children: [
            Card(
              color: Theme.of(context).colorScheme.primaryContainer,
              child: Padding(
                padding: EdgeInsets.all(12),
                child: Text(_oneStep // v100
                    ? 'لات‌های ورودی را انتخاب کنید؛ وزن، عدل‌ها، انس، گرم و بهای لات جدید خودکار از روی آن‌ها پر می‌شود (به‌جز وزن، همه قابل تغییر). '
                        'شما فقط دسته، نوع، نام لات و انبار را وارد کنید. کم‌بود یا زیادبود وزن (فقط یکی) بهای هر کیلو را تنظیم می‌کند.'
                    : 'جداسازی دو مرحله دارد: ۱) لات‌ها و نام ⇒ «شروع جداسازی» (وزن و عدل‌ها همین حالا از لات‌ها برداشته می‌شود). '
                        '۲) بعد از «مخلوط / جداسازی ⇐ جداکردن» یک یا چند خروجی با همهٔ مشخصات ثبت و فرایند را ببندید.'),
              ),
            ),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(child: JalaliDateField(label: 'تاریخ شروع', value: _start, onChanged: (d) => setState(() => _start = d))),
              if (_isEdit || _oneStep) ...<Widget>[ // v95: تاریخ پایان در «بستن کوت» · v100: کوت یک‌مرحله‌ای
                const SizedBox(width: 8),
                Expanded(child: JalaliDateField(label: 'تاریخ پایان', value: _end, onChanged: (d) => setState(() => _end = d))),
              ],
            ]),
            const SizedBox(height: 6),
            sectionTitle(context, '۱) انتخاب لات‌ها (همین حالا وزن و عدل برداشتی را بنویسید)'),
            for (int i = 0; i < _rows.length; i++) _rowCard(i, wide),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(onPressed: () => _changed(() => _rows.add(_SourceRow())), icon: const Icon(Icons.add), label: const Text('لات دیگر')),
            ),
            Card(child: Padding(padding: const EdgeInsets.all(12), child: infoRow('جمع وزن برداشته‌شده (خالص)', '${faNum(_takenSum)} کیلو'))),
            const SizedBox(height: 8),
            // ۲) مشخصات لات جدید + «مشاهده میانگین» روبه‌روی آن
            Row(children: [
              Expanded(child: sectionTitle(context, '۲) مشخصات لات جدید')),
              FilterChip(
                avatar: const Icon(Icons.calculate_outlined, size: 18),
                label: const Text('مشاهده میانگین'),
                selected: _showAvg,
                onSelected: (v) => setState(() => _showAvg = v),
              ),
            ]),
            if (_showAvg) _avgCard(),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: DropdownButtonFormField<int>(
                  key: ValueKey('cat-$_categoryId-${_categories.length}'),
                  initialValue: _categoryId,
                  decoration: const InputDecoration(labelText: 'دسته', border: OutlineInputBorder()),
                  items: [for (final c in _categories) DropdownMenuItem(value: c['id'] as int, child: Text(c['name'] as String))],
                  onChanged: (v) {
                    setState(() {
                      _categoryId = v;
                      _baseType = null;
                    });
                    _loadBaseTypes();
                  },
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filledTonal(onPressed: _addCategory, icon: const Icon(Icons.add), tooltip: 'افزودن دسته'),
              const SizedBox(width: 8),
              Expanded(
                child: DropdownButtonFormField<String>(
                  key: ValueKey('bt-$_categoryId-$_baseType-${_baseTypes.length}'),
                  initialValue: _baseTypes.any((t) => t['name'] == _baseType) ? _baseType : null,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'نوع پسته (زیردسته)', border: OutlineInputBorder()),
                  items: [for (final t in _baseTypes) DropdownMenuItem<String>(value: t['name'] as String, child: Text(t['name'] as String))],
                  onChanged: (v) => setState(() => _baseType = v),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filledTonal(onPressed: _addBaseType, icon: const Icon(Icons.add), tooltip: 'افزودن نوع'),
            ]),
            const SizedBox(height: 12),
            textField(_typeName, _sep ? 'نام این جداسازی / غربال (مثلاً «غربال اکبری»)' : 'نام لات جدید (مثلاً «کوت‌ریز»)', required: true),
            if (!_isEdit && !_oneStep) ...<Widget>[ // v95: وزن نهایی، ضایعات، عدل، انس و گرم ⇒ در «بستن» برای هر خروجی (v100: فقط جداسازی)
              WarehousePicker(label: 'انبار پیش‌فرض خروجی‌ها', value: _warehouseUid, useLast: true, onChanged: (v) => _warehouseUid = v),
              FieldGate(field: 'mix.note', child: textField(_note, 'توضیحات (اختیاری)', lines: 2)),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                OutlinedButton.icon(
                  onPressed: _saving ? null : _saveProcess,
                  icon: const Icon(Icons.save_outlined),
                  label: const Text('ذخیرهٔ پیش‌نویس (بدون برداشت از انبار)'),
                ),
                FilledButton.icon(
                  onPressed: _saving ? null : _startStaged,
                  icon: _saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.play_arrow),
                  label: Text(_sep ? 'شروع جداسازی (برداشت از انبار)' : 'شروع کوت‌ریزی (برداشت از انبار)'),
                ),
              ]),
            ],
            if (_isEdit || _oneStep) ...<Widget>[
            WarehousePicker(label: 'انبار لات جدید', value: _warehouseUid, useLast: !_isEdit, onChanged: (v) => _warehouseUid = v),
            const SizedBox(height: 8),
            _calcSection(), // v100
            const SizedBox(height: 8),
            OuncePicker(value: _ounceUid, onChanged: (v) => _ounceUid = v),
            FieldGate(field: 'mix.note', child: textField(_note, 'توضیحات (اختیاری)', lines: 2)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              if (!_isEdit)
                OutlinedButton.icon(
                  onPressed: _saving ? null : _saveProcess,
                  icon: const Icon(Icons.save_outlined),
                  label: const Text('ذخیرهٔ پیش‌نویس (بدون برداشت از انبار)'),
                ),
              FilledButton.icon(
                onPressed: _saving ? null : _save,
                icon: _saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.check),
                label: Text(_isEdit ? 'ذخیره تغییرات' : 'ثبت کوت‌ریزی در انبار'),
              ),
              if (!_isEdit) // v100: روش مرحله‌ای قبلی (خروجی‌ها بعداً در صفحهٔ فرایند) هنوز در دسترس است
                TextButton.icon(
                  onPressed: _saving ? null : _startStaged,
                  icon: const Icon(Icons.play_arrow),
                  label: const Text('کوت‌ریزی مرحله‌ای (ثبت خروجی‌ها بعداً)'),
                ),
            ]),
            ], // v95/v100: if (_isEdit || _oneStep)
            const SizedBox(height: 24),
          ]);
        }),
      ),
    );
  }

  Future<void> _loadBaseTypes() async {
    final id = _categoryId;
    final list = id == null ? <Map<String, dynamic>>[] : await AppDb.I.typesOf(id);
    if (!mounted) return;
    setState(() {
      _baseTypes = list;
      if (_baseType != null && !list.any((t) => t['name'] == _baseType)) _baseType = null;
    });
  }

  Future<String?> _ask(String title, String label) async {
    final c = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(controller: c, autofocus: true, decoration: InputDecoration(labelText: label)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('انصراف')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('افزودن')),
        ],
      ),
    );
    c.dispose();
    return (name == null || name.isEmpty) ? null : name;
  }

  Future<void> _addBaseType() async {
    final cid = _categoryId;
    if (cid == null) return snack(context, 'اول دسته را انتخاب کنید');
    final name = await _ask('افزودن نوع پسته جدید', 'نام نوع');
    if (name == null || !mounted) return;
    final ok = await saveConfirmed(context, () => AppDb.I.addType(cid, name), successMsg: 'نوع «$name» اضافه شد');
    if (!ok) return;
    _baseType = name;
    await _loadBaseTypes();
  }

  Future<void> _addCategory() async {
    final name = await _ask('افزودن دسته جدید', 'نام دسته');
    if (name == null) return;
    final id = await AppDb.I.addCategory(name);
    final cats = await AppDb.I.categories();
    if (mounted) {
      setState(() {
        _categories = cats;
        _categoryId = id;
        _baseType = null;
      });
    }
    await _loadBaseTypes();
  }
}
