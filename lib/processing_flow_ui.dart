import 'dart:io';

import 'package:flutter/material.dart';

import 'doc_drafts.dart' show DocDraftsLocal, DraftRestoreBanner; // v87: پیش‌نویس
import 'access_catalog.dart' show FieldGate; // v87
import 'fmt.dart' show Fmt;
import 'perms.dart' show StaffPerms;
import 'form_settings.dart' show FormSettingsLocal;
import 'processing_ui.dart' show ProcessingStore;
import 'returns_ui.dart' show ReturnsHelp;
import 'utils.dart';
import 'warehouse_ui.dart' show StockApi, StockApiException, StockLookup, WhOption;
import 'widgets.dart' show JalaliDateField;
import 'workshop_calc.dart';
import 'workshop_flow_ui.dart' show WsCat, WsCats, WsCrackData, WsCrackLine, WsLotInfo, WsLotPicker, WsOutputDialog, wsLotPickItem;
import 'lot_search_picker.dart'; // v103
import 'workshop_ui.dart' show wsParseNum;
import 'ws_shifts_ui.dart' show WsShiftsCard, wsShiftReportRows; // v86
import 'pdf_output.dart' show PdfOutput; // v86
import 'pdf_service.dart' show PdfService;
import 'guide.dart'; // v127: راهنما

/// v82 — برون‌سپاری و فراوری امانی با همان سه نوع عملیات کارگاه داخلی (شکست / تولید / آبخندان). فایل مشترک اندروید و ویندوز.
///   [ProcOrderFormScreen]  ثبت/ویرایش سفارش:
///      برون‌سپاری (paid): لات‌های خودمان ⇒ فراوری‌کننده؛ اجرت تولید + سایر هزینه‌ها = بستانکار فراوری‌کننده (روی بهای خروجی‌ها می‌نشیند).
///      فراوری امانی (received): پستهٔ مشتری با مشخصات دقیق (دسته، نوع، وزن ناخالص، عدل، انس، گرم، درصدها) ⇒ لات امانی؛
///        اجرت تولید + سایر هزینه‌ها = بدهکار مشتری؛ گزینهٔ «فراوری‌کنندهٔ بیرونی» (کرایهٔ او بستانکارش می‌شود).
///   [ProcReceiveScreen]    دریافت خروجی‌ها با همان فرم خروجی کارگاه داخلی (امانی بدون قیمت)؛ ضایعات = ورودی − Σ خروجی.
///   [procOpInfo]           اطلاعات نوع عملیات و شکست (گرم و پرتی) در جزئیات سفارش.

const String kProcPaidDir = 'paid';
const String kProcReceivedDir = 'received';

String _kg(dynamic v) => faNum(ReturnsHelp.d(v), dec: 3);
String _f2(num v) => toFaDigits(v.toStringAsFixed(2)).replaceAll('.', '٫');
void _snack(BuildContext c, String m) => ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(m)));
InputDecoration _dec(String l, {String? helper}) => InputDecoration(labelText: l, helperText: helper, border: const OutlineInputBorder());
const TextInputType _numKb = TextInputType.numberWithOptions(decimal: true);

String _numText(double v) {
  final String s = v.toStringAsFixed(3);
  return s.contains('.') ? s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '') : s;
}

/// ورودی برون‌سپاری: لات خودمان.
class _PaidIn {
  final TextEditingController kg = TextEditingController();
  final TextEditingController small = TextEditingController();
  final TextEditingController large = TextEditingController();
  String? lot;
  bool all = false;
  void dispose() {
    kg.dispose();
    small.dispose();
    large.dispose();
  }
}

/// ورودی فراوری امانی: مشخصات کامل پستهٔ تحویلی مشتری.
class _RecIn {
  int? catId;
  String? kind;
  final TextEditingController gross = TextEditingController();
  final TextEditingController small = TextEditingController();
  final TextEditingController large = TextEditingController();
  final TextEditingController ounce = TextEditingController();
  final TextEditingController gram = TextEditingController();
  final Map<String, TextEditingController> pct = <String, TextEditingController>{
    for (final String k in _kPctCols.keys) k: TextEditingController(),
  };
  void dispose() {
    for (final TextEditingController c in <TextEditingController>[gross, small, large, ounce, gram, ...pct.values]) {
      c.dispose();
    }
  }
}

/// چهار درصد اصلی اتاق انس ⇒ ستون لات.
const Map<String, String> _kPctCols = <String, String>{'pct_tuchin': 'توچین', 'pct_dombest': 'دهن‌بست', 'pct_crooked': 'کج', 'pct_khandan': 'خندان'};

class ProcOrderFormScreen extends StatefulWidget {
  const ProcOrderFormScreen({super.key, required this.direction, this.edit});
  final String direction;
  /// ویرایش سفارش برون‌سپاری/امانی در هر وضعیت (پاسخ processing.get) ⇒ processing.update با همهٔ اقلام.
  /// v91: سفارش دریافت‌شده ⇒ خروجی‌ها و تاریخ پایان هم در همین فرم ویرایش می‌شوند.
  final Map<String, dynamic>? edit;

  @override
  State<ProcOrderFormScreen> createState() => _ProcOrderFormScreenState();
}

class _ProcOrderFormScreenState extends State<ProcOrderFormScreen> {
  static const String _newKind = '\u0000new';
  bool get _paid => widget.direction == kProcPaidDir;
  bool get _isEdit => widget.edit != null;

  /// v91: «تولید (سورت)» پیوسته به شکست ⇒ ورودی = لات‌های خروجی شکست مادر (مثل برون‌سپاری، با انتخاب لات).
  bool get _chain => widget.edit?['parent_id'] != null;
  bool get _lotMode => _paid || _chain;

  /// v91: سفارش دریافت‌شده ⇒ بخش خروجی‌ها در فرم ویرایش.
  bool get _received => _isEdit && '${widget.edit!['receive_date'] ?? ''}'.isNotEmpty;

  /// v91: کاربر بدون مجوز قیمت مبالغ را دریافت نکرده ⇒ مبالغ فرستاده نمی‌شوند (سرور همان مقدار فعلی را نگه می‌دارد).
  bool get _priceKnown => !_isEdit || widget.edit!.containsKey('fee_value');
  final List<Map<String, dynamic>> _outs = <Map<String, dynamic>>[];
  DateTime _rdate = DateTime.now();

  final TextEditingController _party = TextEditingController();
  final TextEditingController _note = TextEditingController();
  final TextEditingController _fee = TextEditingController();
  final TextEditingController _other = TextEditingController();
  final TextEditingController _receiptNo = TextEditingController();
  final TextEditingController _declared = TextEditingController();
  final TextEditingController _extParty = TextEditingController();
  final TextEditingController _extFee = TextEditingController();
  DateTime _date = DateTime.now();
  String? _op;
  String _basis = 'per_kg';
  String? _line;
  String? _kind;
  int _kindRev = 0;
  List<String> _kinds = <String>[...kWsProdKinds];
  bool _ext = false;
  bool _saving = false;
  bool _loaded = false;

  final List<_PaidIn> _paidIns = <_PaidIn>[_PaidIn()];
  final List<_RecIn> _recIns = <_RecIn>[_RecIn()];
  Map<String, WsLotInfo> _info = <String, WsLotInfo>{};
  List<WsCrackLine> _lines = <WsCrackLine>[];
  List<WsCat> _cats = <WsCat>[];
  List<WhOption> _whs = <WhOption>[];
  String? _wh;
  List<double> _sack = <double>[0.1, 0.2];

  @override
  void initState() {
    super.initState();
    final Map<String, dynamic>? e = widget.edit;
    if (e != null) {
      _party.text = '${e['party'] ?? ''}';
      _note.text = '${e['note'] ?? ''}';
      _fee.text = '${e['fee_value'] ?? ''}';
      _other.text = e['other_cost'] == null ? '' : '${e['other_cost']}';
      _receiptNo.text = '${e['receipt_no'] ?? ''}';
      _declared.text = e['crack_loss_gram'] == null ? '' : '${e['crack_loss_gram']}';
      _date = DateTime.tryParse('${e['date'] ?? ''}') ?? _date;
      _op = kWsOpenTypes.contains(e['op_type']) ? '${e['op_type']}' : null;
      _kind = e['prod_kind'] as String?;
      _basis = (e['fee_basis'] ?? 'per_kg') == 'per_kg' ? 'per_kg' : 'fixed';
      _line = e['crack_line_uid'] as String?;
      _ext = '${e['ext_party'] ?? ''}'.isNotEmpty;
      _extParty.text = '${e['ext_party'] ?? ''}';
      _extFee.text = e['ext_fee'] == null ? '' : '${e['ext_fee']}';
      String t(Object? v) => v == null ? '' : _numText(ReturnsHelp.d(v));
      _paidIns.clear();
      _recIns.clear();
      for (final Map<String, dynamic> it in ReturnsHelp.maps(e['inputs'])) {
        if (_lotMode) {
          _paidIns.add(_PaidIn()
            ..lot = '${it['lot_id']}'
            ..kg.text = t(it['kg'])
            ..small.text = t(it['small_sacks'] ?? 0)
            ..large.text = t(it['large_sacks'] ?? 0));
        } else {
          // v91: فراوری امانی ⇒ مشخصات کامل لات امانی ورودی (دسته، نوع، وزن ناخالص، عدل، انس، گرم، درصدها)
          final _RecIn r = _RecIn()
            ..catId = it['category_id'] == null ? null : ReturnsHelp.d(it['category_id']).toInt()
            ..kind = '${it['type_name'] ?? ''}'.isEmpty ? null : '${it['type_name']}';
          final double kg = ReturnsHelp.d(it['kg']), sm = ReturnsHelp.d(it['small_sacks']), lg = ReturnsHelp.d(it['large_sacks']);
          r.gross.text = it['gross_kg'] == null ? _numText(kg + sm * _sack[0] + lg * _sack[1]) : t(it['gross_kg']);
          r.small.text = t(sm);
          r.large.text = t(lg);
          r.ounce.text = t(it['ounce']);
          r.gram.text = t(it['gram']);
          for (final MapEntry<String, TextEditingController> p in r.pct.entries) {
            p.value.text = t(it[p.key]);
          }
          _recIns.add(r);
        }
      }
      if (_paidIns.isEmpty) _paidIns.add(_PaidIn());
      if (_recIns.isEmpty) _recIns.add(_RecIn());
      if (_received) {
        _rdate = DateTime.tryParse('${e['receive_date']}') ?? _rdate;
        for (final Map<String, dynamic> o in ReturnsHelp.maps(e['outputs'])) {
          _outs.add(<String, dynamic>{...o});
        }
      }
    }
    _init();
  }

  Future<void> _init() async {
    try {
      final WsCrackData d = await WsLotPicker.loadCrack();
      final List<WsCat> cats = (_paid && !_received) ? <WsCat>[] : await WsCats.load(); // v91: خروجی‌ها در ویرایش
      final List<WhOption> whs = _paid ? <WhOption>[] : await StockLookup.warehouses().catchError((Object _) => <WhOption>[]);
      final List<double> sack = await FormSettingsLocal.sackKg().catchError((Object _) => <double>[0.1, 0.2]);
      final Map<String, dynamic> c = await ProcessingStore.cachedWorkshopList();
      // v91: پیوسته به شکست ⇒ لات‌های خروجی شکست مادر (امانی‌اند و در فهرست لات‌های ما نیستند)
      final List<Map<String, dynamic>> parentOuts = <Map<String, dynamic>>[];
      if (_chain && !_paid) {
        try {
          final Map<String, dynamic> par = await StockApi.call('processing.get', <String, dynamic>{'id': ReturnsHelp.d(widget.edit!['parent_id']).toInt()});
          parentOuts.addAll(ReturnsHelp.maps(par['outputs']).where((Map<String, dynamic> o) => o['lot_id'] != null));
        } on StockApiException catch (_) {
          // آفلاین ⇒ فقط لات‌های فعلی همین سفارش
        }
      }
      if (!mounted) return;
      setState(() {
        _info = <String, WsLotInfo>{for (final WsLotInfo i in d.lots) i.key: i};
        for (final Map<String, dynamic> o in parentOuts) {
          _info.putIfAbsent(
              '${o['lot_id']}',
              () => WsLotInfo(
                    key: '${o['lot_id']}',
                    code: '${o['code'] ?? ''}',
                    category: '',
                    type: procOutTitle(o),
                    seller: 'شکست مادر',
                    isMix: 3,
                    remaining: ReturnsHelp.d(o['lot_remaining']),
                    netWeight: ReturnsHelp.d(o['kg']),
                    smallLeft: ReturnsHelp.d(o['lot_small_left']),
                    largeLeft: ReturnsHelp.d(o['lot_large_left']),
                  ));
        }
        // ویرایش: لات‌های همین سفارش (الان از موجودی کم شده‌اند) هم در فهرست باشند؛ سهم همین سفارش به موجودی برگردانده می‌شود
        for (final Map<String, dynamic> it in ReturnsHelp.maps(widget.edit?['inputs'])) {
          final String k = '${it['lot_id']}';
          final WsLotInfo? cur = _info[k];
          if (cur != null) {
            _info[k] = WsLotInfo(
              key: k,
              code: cur.code,
              category: cur.category,
              type: cur.type,
              seller: cur.seller,
              isMix: cur.isMix,
              remaining: cur.remaining + ReturnsHelp.d(it['kg']),
              netWeight: cur.netWeight,
              smallLeft: cur.smallLeft + ReturnsHelp.d(it['small_sacks']),
              largeLeft: cur.largeLeft + ReturnsHelp.d(it['large_sacks']),
              gram: cur.gram,
              ounce: cur.ounce,
              preset: cur.preset,
            );
            continue;
          }
          _info.putIfAbsent(
              k,
              () => WsLotInfo(
                    key: k,
                    code: '${it['code'] ?? ''}',
                    category: '',
                    type: '${it['type_name'] ?? ''}',
                    seller: 'همین سفارش',
                    isMix: 0,
                    remaining: ReturnsHelp.d(it['kg']),
                    netWeight: ReturnsHelp.d(it['kg']),
                    smallLeft: ReturnsHelp.d(it['small_sacks']),
                    largeLeft: ReturnsHelp.d(it['large_sacks']),
                  ));
        }
        _lines = d.lines;
        _cats = cats;
        _whs = whs;
        _wh = whs.isEmpty ? null : (whs.any((WhOption w) => w.isDefault) ? whs.firstWhere((WhOption w) => w.isDefault).uid : whs.first.uid);
        final Object? ew = widget.edit?['warehouse_uid'];
        if (ew is String && whs.any((WhOption w) => w.uid == ew)) _wh = ew; // v91: ویرایش ⇒ انبار ذخیره‌شده
        _sack = sack;
        for (final Map<String, dynamic> o in ReturnsHelp.maps(c['items'])) {
          final String v = '${o['prod_kind'] ?? ''}'.trim();
          if (v.isNotEmpty && !_kinds.contains(v)) _kinds.add(v);
        }
        if (_kind != null && !_kinds.contains(_kind)) _kinds.add(_kind!);
        _loaded = true;
      });
    } on StockApiException catch (e) {
      if (mounted) {
        setState(() => _loaded = true);
        _snack(context, e.message);
      }
    }
  }

  // ── v87: پیش‌نویس (دستی + ذخیرهٔ خودکار هنگام ترک فرم) ──
  bool _done = false;
  int? _draftId;
  String get _draftType => _paid ? 'proc_paid' : 'proc_received';
  bool get _hasInput =>
      _party.text.trim().isNotEmpty || _op != null || _paidIns.any((_PaidIn r) => r.lot != null || r.kg.text.trim().isNotEmpty) ||
      _recIns.any((_RecIn r) => r.gross.text.trim().isNotEmpty || r.catId != null);
  String get _draftTitle => '${_paid ? 'برون‌سپاری' : 'فراوری امانی'}${_op == null ? '' : ' ${kWsOpLabels[_op]}'}${_party.text.trim().isEmpty ? '' : ' — ${_party.text.trim()}'}';

  Map<String, dynamic> _draftData() => <String, dynamic>{
        'party': _party.text, 'note': _note.text, 'fee': _fee.text, 'other': _other.text, 'receipt': _receiptNo.text, 'declared': _declared.text,
        'ext_party': _extParty.text, 'ext_fee': _extFee.text, 'date': _date.toIso8601String(), 'op': _op, 'basis': _basis, 'line': _line,
        'kind': _kind, 'ext': _ext, 'wh': _wh,
        'paid': <Map<String, dynamic>>[
          for (final _PaidIn r in _paidIns) <String, dynamic>{'lot': r.lot, 'kg': r.kg.text, 'small': r.small.text, 'large': r.large.text, 'all': r.all},
        ],
        'rec': <Map<String, dynamic>>[
          for (final _RecIn r in _recIns)
            <String, dynamic>{
              'cat': r.catId, 'kind': r.kind, 'gross': r.gross.text, 'small': r.small.text, 'large': r.large.text, 'ounce': r.ounce.text, 'gram': r.gram.text,
              'pct': <String, String>{for (final MapEntry<String, TextEditingController> e in r.pct.entries) e.key: e.value.text},
            },
        ],
      };

  void _applyDraft(int id, Map<String, dynamic> d) {
    String t(Object? v) => v == null ? '' : '$v';
    setState(() {
      _draftId = id;
      _party.text = t(d['party']);
      _note.text = t(d['note']);
      _fee.text = t(d['fee']);
      _other.text = t(d['other']);
      _receiptNo.text = t(d['receipt']);
      _declared.text = t(d['declared']);
      _extParty.text = t(d['ext_party']);
      _extFee.text = t(d['ext_fee']);
      _date = DateTime.tryParse(t(d['date'])) ?? _date;
      _op = kWsOpenTypes.contains(d['op']) ? '${d['op']}' : null;
      _basis = d['basis'] == 'fixed' ? 'fixed' : 'per_kg';
      _line = d['line'] as String?;
      _kind = d['kind'] as String?;
      if (_kind != null && !_kinds.contains(_kind)) _kinds = <String>[..._kinds, _kind!];
      _ext = d['ext'] == true;
      if (d['wh'] is String && _whs.any((WhOption w) => w.uid == d['wh'])) _wh = d['wh'] as String;
      for (final _PaidIn r in _paidIns) {
        r.dispose();
      }
      _paidIns.clear();
      for (final Object? x in (d['paid'] as List<dynamic>? ?? const <dynamic>[])) {
        if (x is! Map) continue;
        _paidIns.add(_PaidIn()
          ..lot = (x['lot'] != null && _info.containsKey('${x['lot']}')) ? '${x['lot']}' : null
          ..kg.text = t(x['kg'])
          ..small.text = t(x['small'])
          ..large.text = t(x['large'])
          ..all = x['all'] == true);
      }
      if (_paidIns.isEmpty) _paidIns.add(_PaidIn());
      for (final _RecIn r in _recIns) {
        r.dispose();
      }
      _recIns.clear();
      for (final Object? x in (d['rec'] as List<dynamic>? ?? const <dynamic>[])) {
        if (x is! Map) continue;
        final _RecIn r = _RecIn()
          ..catId = (x['cat'] as num?)?.toInt()
          ..kind = x['kind'] as String?;
        r.gross.text = t(x['gross']);
        r.small.text = t(x['small']);
        r.large.text = t(x['large']);
        r.ounce.text = t(x['ounce']);
        r.gram.text = t(x['gram']);
        final Object? pc = x['pct'];
        if (pc is Map) {
          for (final MapEntry<String, TextEditingController> e in r.pct.entries) {
            e.value.text = t(pc[e.key]);
          }
        }
        _recIns.add(r);
      }
      if (_recIns.isEmpty) _recIns.add(_RecIn());
    });
  }

  Future<void> _saveDraft() async {
    await DocDraftsLocal.saveOrReplace(_draftType, _draftTitle, _draftData(), replaceId: _draftId);
    _done = true;
    if (!mounted) return;
    _snack(context, 'پیش‌نویس ذخیره شد (بدون اثر روی انبار و حساب‌ها)');
    Navigator.pop(context);
  }

  @override
  void dispose() {
    if (!_isEdit && !_done && _hasInput) DocDraftsLocal.autosave(_draftType, _draftTitle, _draftData()); // v87
    for (final TextEditingController c in <TextEditingController>[_party, _note, _fee, _other, _receiptNo, _declared, _extParty, _extFee]) {
      c.dispose();
    }
    for (final _PaidIn r in _paidIns) {
      r.dispose();
    }
    for (final _RecIn r in _recIns) {
      r.dispose();
    }
    super.dispose();
  }

  bool get _single => _op != null && kWsSingleLotTypes.contains(_op);

  void _setOp(String? v) => setState(() {
        _op = v;
        if (_single) {
          while (_paidIns.length > 1) {
            _paidIns.removeLast().dispose();
          }
          while (_recIns.length > 1) {
            _recIns.removeLast().dispose();
          }
        }
        for (final _PaidIn r in _paidIns) {
          if (r.lot != null && !_lotAllowed(_info[r.lot])) r.lot = null;
        }
      });

  bool _lotAllowed(WsLotInfo? i) => i != null && (_op != 'abkhandan' || i.preset == 'dombest');

  double _netOf(_RecIn r) => ((wsParseNum(r.gross.text) - wsParseNum(r.small.text) * _sack[0] - wsParseNum(r.large.text) * _sack[1]) * 1000).round() / 1000;

  double get _inKg => _lotMode
      ? _paidIns.fold<double>(0, (double s, _PaidIn r) => s + wsParseNum(r.kg.text))
      : _recIns.fold<double>(0, (double s, _RecIn r) => s + (_netOf(r) > 0 ? _netOf(r) : 0));

  double get _outKg => _outs.fold<double>(0, (double s, Map<String, dynamic> r) => s + ReturnsHelp.d(r['kg']));

  /// v91: افزودن/ویرایش یک خروجی با همان فرم خروجی دریافت (شناسهٔ ردیف و لات خروجی موجود حفظ می‌شود).
  Future<void> _editOut([int? i]) async {
    final Map<String, dynamic>? row = i == null ? null : _outs[i];
    final List<Map<String, dynamic>> ins = ReturnsHelp.maps(widget.edit?['inputs']);
    final Map<String, dynamic>? res = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => WsOutputDialog(row: row, defaultOwner: '', op: _op ?? 'production', cats: _cats, noPrice: true, inputType: ins.isEmpty ? null : '${ins.first['type_name'] ?? ''}'),
    );
    if (res == null || !mounted) return;
    setState(() {
      if (i == null) {
        _outs.add(res);
      } else {
        _outs[i] = <String, dynamic>{if (row?['id'] != null) 'id': row!['id'], if (row?['lot_id'] != null) 'lot_id': row!['lot_id'], if (row?['code'] != null) 'code': row!['code'], ...res};
      }
    });
  }

  String _outTitle(Map<String, dynamic> r) {
    final String kind = '${r['kind_name'] ?? ''}';
    final String grade = kWsGradeLabels['${r['grade']}'] ?? '${r['grade'] ?? r['type_name'] ?? ''}';
    if (kind.isEmpty) return grade;
    if (_op == 'crack') return kind == grade ? grade : '$grade — $kind';
    final WsCat? c = WsCats.byId(_cats, r['category_id'] == null ? null : ReturnsHelp.d(r['category_id']).toInt());
    return c == null ? kind : '${c.name} — $kind';
  }

  Widget _outputsSection() {
    final double waste = ((_inKg - _outKg) * 1000).round() / 1000;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
          JalaliDateField(label: 'تاریخ پایان (دریافت خروجی)', value: _rdate, onChanged: (DateTime d) => setState(() => _rdate = d)),
          const SizedBox(height: 6),
          Row(children: <Widget>[
            Expanded(child: Text('خروجی‌ها', style: Theme.of(context).textTheme.titleMedium)),
            TextButton.icon(onPressed: () => _editOut(), icon: const Icon(Icons.add), label: const Text('خروجی دیگر')),
          ]),
          if (_outs.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('هنوز خروجی ثبت نشده')),
          for (int i = 0; i < _outs.length; i++)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text('${_outTitle(_outs[i])} — ${_kg(_outs[i]['kg'])} کیلو'),
              subtitle: Text(<String>[
                if ('${_outs[i]['code'] ?? ''}'.isNotEmpty) 'لات ${_outs[i]['code']}',
                if ('${_outs[i]['lot_name'] ?? ''}'.isNotEmpty) 'نام لات ${_outs[i]['lot_name']}',
                'عدل ${faNum(ReturnsHelp.d(_outs[i]['large_sacks']), dec: 0)} بزرگ / ${faNum(ReturnsHelp.d(_outs[i]['small_sacks']), dec: 0)} کوچک',
              ].join('  •  ')),
              onTap: () => _editOut(i),
              trailing: IconButton(tooltip: 'حذف خروجی', icon: const Icon(Icons.delete_outline), onPressed: () => setState(() => _outs.removeAt(i))),
            ),
          const Divider(),
          Text('جمع خروجی: ${_kg(_outKg)} کیلو  •  ${waste >= 0 ? 'ضایعات' : 'اضافه وزن'}: ${_kg(waste.abs())} کیلو',
              style: TextStyle(fontWeight: FontWeight.bold, color: waste < -0.0005 && _op != 'abkhandan' ? Colors.red : null)),
          const Text('خروجیِ فروخته/مصرف‌شده حذف نمی‌شود و وزنش از مقدار مصرف‌شده کمتر نمی‌شود؛ بها و اسناد وابسته خودکار دوباره حساب می‌شوند.',
              style: TextStyle(fontSize: 12)),
        ]),
      ),
    );
  }

  double get _feeTotal => (_basis == 'per_kg' ? wsParseNum(_fee.text) * _inKg : wsParseNum(_fee.text)) + wsParseNum(_other.text);

  /// گرم ارسالی (میانگین موزون).
  double? get _sentGram {
    double gk = 0, k = 0;
    if (_lotMode) {
      for (final _PaidIn r in _paidIns) {
        final double? g = _info[r.lot]?.gram;
        final double kg = wsParseNum(r.kg.text);
        if (g != null && g > 0 && kg > 0) {
          gk += g * kg;
          k += kg;
        }
      }
    } else {
      for (final _RecIn r in _recIns) {
        final double g = wsParseNum(r.gram.text), kg = _netOf(r);
        if (g > 0 && kg > 0) {
          gk += g * kg;
          k += kg;
        }
      }
    }
    return k > 0 ? gk / k : null;
  }

  /// v85: میانگین موزون انس ارسالی (آبخندان چندلاتی).
  double? get _avgOunce => wsWeightedAvg(<Map<String, num?>>[
        if (_lotMode)
          for (final _PaidIn r in _paidIns) <String, num?>{'kg': wsParseNum(r.kg.text), 'ounce': _info[r.lot]?.ounce}
        else
          for (final _RecIn r in _recIns) <String, num?>{'kg': _netOf(r), 'ounce': r.ounce.text.trim().isEmpty ? null : wsParseNum(r.ounce.text)},
      ], 'ounce');

  String? _paidRowError(int idx) {
    final _PaidIn r = _paidIns[idx];
    final WsLotInfo? i = _info[r.lot];
    if (i == null) return null;
    double kg = 0, sm = 0, lg = 0;
    for (final _PaidIn x in _paidIns) {
      if (x.lot != r.lot) continue;
      kg += wsParseNum(x.kg.text);
      sm += wsParseNum(x.small.text);
      lg += wsParseNum(x.large.text);
    }
    final List<String> e = <String>[];
    if (kg - i.remaining > 1e-6) e.add('وزن از موجودی (${_kg(i.remaining)} کیلو) بیشتر است');
    if (lg - i.largeLeft > 1e-6) e.add('عدل بزرگ از موجودی (${faNum(i.largeLeft, dec: 0)}) بیشتر است');
    if (sm - i.smallLeft > 1e-6) e.add('عدل کوچک از موجودی (${faNum(i.smallLeft, dec: 0)}) بیشتر است');
    return e.isEmpty ? null : e.join(' • ');
  }

  void _fillAll(_PaidIn r) {
    final WsLotInfo? i = _info[r.lot];
    if (!r.all || i == null) return;
    r.kg.text = _numText(i.remaining);
    r.large.text = _numText(i.largeLeft);
    r.small.text = _numText(i.smallLeft);
  }

  Future<void> _submit() async {
    final ScaffoldMessengerState sm = ScaffoldMessenger.of(context);
    void msg(String m) => sm.showSnackBar(SnackBar(content: Text(m)));
    final String party = _party.text.trim();
    if (party.isEmpty) return msg(_paid ? 'نام فراوری‌کننده را وارد کنید' : 'نام مشتری (صاحب کالا) را وارد کنید');
    if (_op == null) return msg('نوع عملیات را انتخاب کنید');
    if (_op == 'production' && (_kind == null || _kind!.isEmpty)) return msg('نوع تولید را انتخاب کنید');
    if (wsParseNum(_fee.text) < 0 || wsParseNum(_other.text) < 0) return msg('اجرت و هزینه نمی‌تواند منفی باشد');
    if (!_paid && _ext && _extParty.text.trim().isEmpty) return msg('نام فراوری‌کنندهٔ بیرونی را وارد کنید');
    setState(() => _saving = true);
    try {
      final List<Map<String, dynamic>> items = <Map<String, dynamic>>[];
      double bales = 0;
      if (_lotMode) {
        for (int i = 0; i < _paidIns.length; i++) {
          final _PaidIn r = _paidIns[i];
          if (r.lot == null) return msg('برای هر ورودی لات را انتخاب کنید');
          if (!_lotAllowed(_info[r.lot])) return msg('در «آبخندان» فقط پستهٔ دستهٔ «دهنبست» قابل انتخاب است');
          final double kg = wsParseNum(r.kg.text);
          if (kg <= 0) return msg('وزن هر ورودی باید بیشتر از صفر باشد');
          final String? rowErr = _paidRowError(i);
          if (rowErr != null) return msg(rowErr);
          bales += wsParseNum(r.small.text) + wsParseNum(r.large.text);
          items.add(<String, dynamic>{
            'purchase_id': await WsLotPicker.serverId(r.lot!),
            'kg': kg,
            'small_sacks': wsParseNum(r.small.text),
            'large_sacks': wsParseNum(r.large.text),
          });
        }
      } else {
        for (final _RecIn r in _recIns) {
          final WsCat? c = WsCats.byId(_cats, r.catId);
          if (c == null) return msg('دستهٔ پستهٔ هر ورودی را انتخاب کنید');
          if (r.kind == null || r.kind!.isEmpty) return msg('نوع پستهٔ هر ورودی را انتخاب کنید');
          final double net = _netOf(r);
          if (net <= 0) return msg('وزن ناخالص هر ورودی باید از تار عدل‌ها بیشتر باشد');
          final Map<String, dynamic> attrs = <String, dynamic>{
            if (r.ounce.text.trim().isNotEmpty) 'ounce': wsParseNum(r.ounce.text),
            if (r.gram.text.trim().isNotEmpty) 'gram': wsParseNum(r.gram.text),
          };
          for (final MapEntry<String, TextEditingController> e in r.pct.entries) {
            if (e.value.text.trim().isEmpty) continue;
            final double v = wsParseNum(e.value.text);
            if (v < 0 || v > 100) return msg('درصد «${_kPctCols[e.key]}» باید بین ۰ تا ۱۰۰ باشد');
            attrs[e.key] = v;
          }
          bales += wsParseNum(r.small.text) + wsParseNum(r.large.text);
          items.add(<String, dynamic>{
            'type_name': r.kind,
            'category_id': await WsCats.serverId(c.id),
            'kg': net,
            'gross_kg': wsParseNum(r.gross.text),
            'small_sacks': wsParseNum(r.small.text),
            'large_sacks': wsParseNum(r.large.text),
            if (attrs.isNotEmpty) 'attrs': attrs,
          });
        }
      }
      final Map<String, dynamic> payload = <String, dynamic>{
        'uid': ReturnsHelp.newUid('proc'),
        'direction': widget.direction,
        'party': party,
        'date': ReturnsHelp.iso(_date),
        'service': 'other',
        'op_type': _op,
        if (_op == 'production') 'prod_kind': _kind,
        if (!_paid && _op == 'crack' && (_line != null || _isEdit)) 'crack_line_uid': _line ?? '', // ویرایش: '' = بدون خط
        'fee_basis': _basis,
        'fee_value': wsParseNum(_fee.text),
        'other_cost': wsParseNum(_other.text),
        'standard_yield_pct': 100,
        'waste_charge_per_kg': 0,
        'note': _note.text.trim(),
        'items': items,
        if (!_paid && _wh != null) 'warehouse_uid': _wh,
        if (!_paid && (_ext || _isEdit)) 'ext_party': _ext ? _extParty.text.trim() : '', // ویرایش: '' = بدون فراوری‌کنندهٔ بیرونی
        if (!_paid && _ext) 'ext_fee': wsParseNum(_extFee.text),
        if (_paid) 'receipt_no': _receiptNo.text.trim(),
        if (_paid && bales > 0) 'bale_count': bales,
        if (_paid && _op == 'crack') 'crack_loss_gram': _declared.text.trim().isEmpty ? null : wsParseNum(_declared.text),
        if (_paid && _sentGram != null) 'sent_gram_pct': double.parse(_sentGram!.toStringAsFixed(3)),
      };
      if (_isEdit) {
        payload.remove('uid');
        payload['id'] = widget.edit!['id'];
        if (widget.edit!['edit_version'] != null) payload['base_version'] = widget.edit!['edit_version'];
        if (!_priceKnown) { // v91: مبالغی که کاربر نمی‌بیند دست نمی‌خورد
          for (final String k in <String>['fee_basis', 'fee_value', 'other_cost', 'ext_fee', 'standard_yield_pct', 'waste_charge_per_kg']) {
            payload.remove(k);
          }
        }
        if (_received) { // v91: خروجی‌ها و تاریخ پایان
          if (_outs.isEmpty) return msg('حداقل یک خروجی ثبت کنید');
          final double waste = ((_inKg - _outKg) * 1000).round() / 1000;
          if (waste < -0.0005 && _op != 'abkhandan') return msg('جمع خروجی‌ها (${_kg(_outKg)}) از ورودی (${_kg(_inKg)}) بیشتر است');
          if (_rdate.isBefore(DateTime(_date.year, _date.month, _date.day))) return msg('تاریخ پایان نمی‌تواند پیش از تاریخ شروع باشد');
          payload['receive_date'] = ReturnsHelp.iso(_rdate);
          payload['waste_kg'] = waste;
          payload['outputs'] = <Map<String, dynamic>>[
            for (final Map<String, dynamic> r in _outs)
              <String, dynamic>{
                for (final String k in <String>['id', 'grade', 'kg', 'small_sacks', 'large_sacks', 'lot_name', 'category_id', 'kind_name', 'gross_kg', 'attrs', 'warehouse_uid', 'owner'])
                  if (r[k] != null) k: r[k],
                'type_name': '${r['kind_name'] ?? ''}'.isNotEmpty ? r['kind_name'] : (r['type_name'] ?? kWsGradeLabels['${r['grade']}'] ?? 'خروجی'),
              },
          ];
        }
      }
      final String label = '${_isEdit ? 'ویرایش ' : ''}${_paid ? 'برون‌سپاری' : 'فراوری امانی'} (${kWsOpLabels[_op]}): $party';
      final bool queued = await ProcessingStore.write(_isEdit ? 'processing.update' : 'processing.create', payload, label);
      _done = true; // v87
      if (_draftId != null) await DocDraftsLocal.delete(_draftId!);
      if (!mounted) return;
      msg(queued ? 'آفلاین ذخیره شد؛ پس از اتصال ارسال می‌شود' : 'ثبت شد');
      Navigator.pop(context, true);
    } on StockApiException catch (e) {
      msg(e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  // ── ویجت‌ها ──
  Widget _opField() => DropdownButtonFormField<String>(
        key: ValueKey<String>('op-$_op'),
        initialValue: _op,
        isExpanded: true,
        hint: const Text('انتخاب کنید'),
        decoration: _dec('نوع عملیات'),
        items: <DropdownMenuItem<String>>[for (final String k in kWsOpenTypes) DropdownMenuItem<String>(value: k, child: Text(kWsOpLabels[k] ?? k))],
        onChanged: _setOp,
      );

  Widget _kindField() => DropdownButtonFormField<String>(
        key: ValueKey<String>('kind-$_kind-$_kindRev'),
        initialValue: _kinds.contains(_kind) ? _kind : null,
        isExpanded: true,
        hint: const Text('انتخاب کنید'),
        decoration: _dec('نوع تولید'),
        items: <DropdownMenuItem<String>>[
          for (final String k in _kinds) DropdownMenuItem<String>(value: k, child: Text(k, overflow: TextOverflow.ellipsis)),
          const DropdownMenuItem<String>(value: _newKind, child: Text('+ افزودن نوع تازه…', style: TextStyle(color: Colors.blue))),
        ],
        onChanged: (String? v) async {
          if (v != _newKind) return setState(() => _kind = v);
          final String? n = await _ask('نوع تولید تازه');
          if (!mounted) return;
          setState(() {
            if (n != null && !_kinds.contains(n)) _kinds = <String>[..._kinds, n];
            _kind = n ?? _kind;
            _kindRev++;
          });
        },
      );

  Future<String?> _ask(String title) async {
    final TextEditingController c = TextEditingController();
    final String? r = await showDialog<String>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text(title),
        content: TextField(controller: c, autofocus: true, maxLength: 100, decoration: _dec('نام')),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('انصراف')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('افزودن')),
        ],
      ),
    );
    c.dispose();
    return (r == null || r.isEmpty) ? null : r;
  }

  Widget _third() {
    if (_op == 'production') return _kindField();
    if (_op == 'crack' && _paid) {
      return TextField(controller: _declared, keyboardType: _numKb, decoration: _dec('گرم پرتی اعلامی فراوری‌کننده'));
    }
    if (_op == 'crack' && !_paid) {
      return DropdownButtonFormField<String>(
        initialValue: _line,
        isExpanded: true,
        decoration: _dec('خط شکست (کارگاه خودمان)'),
        items: <DropdownMenuItem<String>>[
          const DropdownMenuItem<String>(value: null, child: Text('— بدون خط —')),
          for (final WsCrackLine l in _lines) DropdownMenuItem<String>(value: l.uid, child: Text('${l.name} (پرتی ${faNum(l.lossGram, dec: 2)})', overflow: TextOverflow.ellipsis)),
        ],
        onChanged: (String? v) => setState(() => _line = v),
      );
    }
    return const SizedBox.shrink();
  }

  Widget _lotInfo(WsLotInfo i) => Container(
        width: double.infinity,
        margin: const EdgeInsets.only(top: 6),
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(border: Border.all(color: Theme.of(context).dividerColor), borderRadius: BorderRadius.circular(8)),
        child: Text(
          '${i.whoLabel}: ${i.who}  •  دسته: ${i.category.isEmpty ? '—' : i.category}  •  نوع: ${i.type.isEmpty ? '—' : i.type}  •  موجود ${_kg(i.remaining)} کیلو  •  عدل ${faNum(i.largeLeft, dec: 0)} بزرگ / ${faNum(i.smallLeft, dec: 0)} کوچک'
          '${i.gram == null ? '' : '  •  گرم ${faNum(i.gram!, dec: 2)}'}${i.ounce == null ? '' : '  •  انس ${faNum(i.ounce!, dec: 2)}'}',
          style: const TextStyle(fontSize: 12.5),
        ),
      );

  Widget _paidCard(int idx) {
    final _PaidIn r = _paidIns[idx];
    final Set<String> taken = <String>{for (final _PaidIn x in _paidIns) if (!identical(x, r) && x.lot != null) x.lot!}; // v103
    final List<WsLotInfo> lots = _info.values.where((WsLotInfo l) => _lotAllowed(l) && !taken.contains(l.key)).toList();
    final String? err = _paidRowError(idx);
    TextField f(TextEditingController c, String l) => TextField(controller: c, enabled: !r.all, keyboardType: _numKb, decoration: _dec(l), onChanged: (_) => setState(() {}));
    return Card(
      key: ObjectKey(r),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
          Row(children: <Widget>[
            Expanded(
              // v103: لات انتخاب‌شده در ورودی دیگر نمی‌آید + جست‌وجو
              child: LotPickField<String>(
                label: 'لات انبار',
                value: lots.any((WsLotInfo l) => l.key == r.lot) ? r.lot : null,
                items: <LotPickItem<String>>[for (final WsLotInfo l in lots) wsLotPickItem(l)],
                onChanged: (String? v) => setState(() {
                  r.lot = v;
                  _fillAll(r);
                }),
              ),
            ),
            if (_paidIns.length > 1) IconButton(tooltip: 'حذف ورودی', icon: const Icon(Icons.remove_circle_outline), onPressed: () => setState(() => _paidIns.removeAt(idx).dispose())),
          ]),
          if (_info[r.lot] != null) _lotInfo(_info[r.lot]!),
          const SizedBox(height: 8),
          Row(children: <Widget>[
            Expanded(child: f(r.large, 'عدل بزرگ')),
            const SizedBox(width: 8),
            Expanded(child: f(r.small, 'عدل کوچک')),
            const SizedBox(width: 8),
            Expanded(flex: 2, child: f(r.kg, 'وزن خالص (کیلو)')),
          ]),
          CheckboxListTile(
            value: r.all,
            dense: true,
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text('همه موجودی'),
            onChanged: r.lot == null
                ? null
                : (bool? v) => setState(() {
                      r.all = v ?? false;
                      _fillAll(r);
                    }),
          ),
          if (err != null) Text(err, style: const TextStyle(color: Colors.red, fontSize: 12.5)),
        ]),
      ),
    );
  }

  Widget _recCard(int idx) {
    final _RecIn r = _recIns[idx];
    final WsCat? cat = WsCats.byId(_cats, r.catId);
    final List<String> types = <String>{...?cat?.types}.toList();
    TextField f(TextEditingController c, String l) => TextField(controller: c, keyboardType: _numKb, decoration: _dec(l), onChanged: (_) => setState(() {}));
    final double net = _netOf(r);
    return Card(
      key: ObjectKey(r),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
            Expanded(
              child: DropdownButtonFormField<int>(
                key: ValueKey<String>('rc-${identityHashCode(r)}-${r.catId}-${_cats.length}'),
                initialValue: _cats.any((WsCat c) => c.id == r.catId) ? r.catId : null,
                isExpanded: true,
                hint: const Text('انتخاب کنید'),
                decoration: _dec('دستهٔ پسته'),
                items: <DropdownMenuItem<int>>[for (final WsCat c in _cats) DropdownMenuItem<int>(value: c.id, child: Text(c.name))],
                onChanged: (int? v) => setState(() {
                  r.catId = v;
                  r.kind = null;
                }),
              ),
            ),
            IconButton(
              tooltip: 'دستهٔ تازه',
              icon: const Icon(Icons.add),
              onPressed: () async {
                final String? n = await _ask('دستهٔ تازه (در همهٔ فهرست‌ها)');
                if (n == null) return;
                try {
                  final int id = await WsCats.addCategory(n);
                  final List<WsCat> c = await WsCats.load();
                  if (mounted) {
                    setState(() {
                      _cats = c;
                      r.catId = id;
                      r.kind = null;
                    });
                  }
                } catch (e) {
                  if (mounted) _snack(context, e is StockApiException ? e.message : '$e');
                }
              },
            ),
            const SizedBox(width: 6),
            Expanded(
              child: DropdownButtonFormField<String>(
                key: ValueKey<String>('rt-${identityHashCode(r)}-${r.catId}-${r.kind}-${types.length}'),
                initialValue: types.contains(r.kind) ? r.kind : null,
                isExpanded: true,
                hint: Text(cat == null ? 'ابتدا دسته' : 'انتخاب کنید'),
                decoration: _dec('نوع پسته'),
                items: <DropdownMenuItem<String>>[for (final String t in types) DropdownMenuItem<String>(value: t, child: Text(t))],
                onChanged: (String? v) => setState(() => r.kind = v),
              ),
            ),
            IconButton(
              tooltip: 'نوع تازه',
              icon: const Icon(Icons.add),
              onPressed: cat == null
                  ? null
                  : () async {
                      final String? n = await _ask('نوع تازه برای «${cat.name}»');
                      if (n == null) return;
                      try {
                        if (!cat.types.contains(n)) await WsCats.addType(cat, n);
                        final List<WsCat> c = await WsCats.load();
                        if (mounted) {
                          setState(() {
                            _cats = c;
                            r.kind = n;
                          });
                        }
                      } catch (e) {
                        if (mounted) _snack(context, e is StockApiException ? e.message : '$e');
                      }
                    },
            ),
            if (_recIns.length > 1) IconButton(tooltip: 'حذف ورودی', icon: const Icon(Icons.remove_circle_outline), onPressed: () => setState(() => _recIns.removeAt(idx).dispose())),
          ]),
          const SizedBox(height: 8),
          Row(children: <Widget>[
            Expanded(flex: 2, child: f(r.gross, 'وزن ناخالص (کیلو)')),
            const SizedBox(width: 8),
            Expanded(child: f(r.small, 'عدل کوچک')),
            const SizedBox(width: 8),
            Expanded(child: f(r.large, 'عدل بزرگ')),
          ]),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('وزن خالص: ${faNum(net < 0 ? 0 : net, dec: 3)} کیلو', style: const TextStyle(fontWeight: FontWeight.bold)),
          ),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
            SizedBox(width: 110, child: f(r.ounce, 'انس')),
            SizedBox(width: 110, child: f(r.gram, 'گرم')),
            for (final MapEntry<String, String> e in _kPctCols.entries) SizedBox(width: 110, child: f(r.pct[e.key]!, '${e.value} ٪')),
          ]),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const SizedBox gap = SizedBox(height: 10);
    final double? sg = _sentGram;
    return Scaffold(
      appBar: AppBar(title: Text('${_isEdit ? 'ویرایش ' : ''}${_paid ? 'برون‌سپاری فراوری' : 'فراوری امانی'}${_op == null ? '' : ' — ${kWsOpLabels[_op]}'}'), actions: const <Widget>[GuideButton('processing_flow')]),
      body: LayoutBuilder(builder: (BuildContext context, BoxConstraints c) {
        final bool row = c.maxWidth >= 600;
        final List<Widget> head = <Widget>[
          TextField(controller: _party, decoration: _dec(_paid ? 'فراوری‌کننده' : 'مشتری (صاحب کالا)')),
          JalaliDateField(label: 'تاریخ شروع', value: _date, onChanged: (DateTime d) => setState(() => _date = d)),
          _opField(),
          if (_op == 'production' || _op == 'crack') _third(),
        ];
        return ListView(padding: const EdgeInsets.all(14), children: <Widget>[
          if (!_isEdit) DraftRestoreBanner(docType: _draftType, onRestore: _applyDraft), // v87
          if (row)
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
              for (int i = 0; i < head.length; i++) ...<Widget>[if (i > 0) const SizedBox(width: 8), Expanded(child: head[i])],
            ])
          else
            for (final Widget w in head) Padding(padding: const EdgeInsets.only(bottom: 10), child: w),
          if (_op == null)
            const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('نوع عملیات را انتخاب کنید: شکست، تولید یا آبخندان')))
          else ...<Widget>[
            gap,
            Text(_paid ? 'لات‌های ارسالی (از موجودی کم می‌شود)' : 'پستهٔ تحویلی مشتری (لات امانی؛ در موجودی ما حساب نمی‌شود)', style: Theme.of(context).textTheme.titleMedium),
            if (!_loaded) const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator()),
            if (_lotMode) for (int i = 0; i < _paidIns.length; i++) _paidCard(i) else for (int i = 0; i < _recIns.length; i++) _recCard(i),
            if (!_single)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  onPressed: () => setState(() => _lotMode ? _paidIns.add(_PaidIn()) : _recIns.add(_RecIn())),
                  icon: const Icon(Icons.add),
                  label: Text(_lotMode ? 'لات دیگر' : 'ورودی دیگر'),
                ),
              ),
            Text('جمع ورودی: ${_kg(_inKg)} کیلو${sg == null ? '' : '  •  ${_op == 'abkhandan' ? 'میانگین گرم ارسالی' : 'گرم ارسالی'} ${_f2(sg)}'}'
                '${_op == 'abkhandan' && _avgOunce != null ? '  •  میانگین انس ارسالی ${faNum(_avgOunce!, dec: 2)}' : ''}'),
            gap,
            Text(_paid ? 'اجرت و هزینه‌ها (بستانکار فراوری‌کننده؛ روی بهای خروجی‌ها)' : 'اجرت و هزینه‌ها (بدهکار مشتری)', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            FieldGate(field: 'proc.fee', child: Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
              SizedBox(
                width: 180,
                child: DropdownButtonFormField<String>(
                  initialValue: _basis,
                  decoration: _dec('روش اجرت'),
                  items: const <DropdownMenuItem<String>>[
                    DropdownMenuItem<String>(value: 'per_kg', child: Text('هر کیلو')),
                    DropdownMenuItem<String>(value: 'fixed', child: Text('مبلغ کل')),
                  ],
                  onChanged: (String? v) => setState(() => _basis = v ?? 'per_kg'),
                ),
              ),
              SizedBox(
                width: 200,
                child: TextField(
                  controller: _fee,
                  keyboardType: _numKb,
                  inputFormatters: <ThousandsInputFormatter>[ThousandsInputFormatter()],
                  decoration: _dec(_basis == 'per_kg' ? 'اجرت تولید هر کیلو' : 'اجرت تولید (کل)'),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              SizedBox(
                width: 200,
                child: TextField(
                  controller: _other,
                  keyboardType: _numKb,
                  inputFormatters: <ThousandsInputFormatter>[ThousandsInputFormatter()],
                  decoration: _dec('سایر هزینه‌ها (مبلغ کل)'),
                  onChanged: (_) => setState(() {}),
                ),
              ),
            ])),
            FieldGate(field: 'proc.fee', child: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('${_paid ? 'بستانکار فراوری‌کننده' : 'بدهکار مشتری'}: ${Fmt.money(_feeTotal, label: false)}', style: const TextStyle(fontWeight: FontWeight.bold)),
            )),
            if (_paid) ...<Widget>[
              gap,
              FieldGate(field: 'proc.receipt', child: TextField(controller: _receiptNo, decoration: _dec('شمارهٔ قبض (اختیاری)'))),
            ],
            if (!_paid) ...<Widget>[
              gap,
              if (_whs.isNotEmpty)
                DropdownButtonFormField<String>(
                  initialValue: _wh,
                  decoration: _dec('انبار محل نگهداری'),
                  items: <DropdownMenuItem<String>>[for (final WhOption w in _whs) DropdownMenuItem<String>(value: w.uid, child: Text(w.name))],
                  onChanged: (String? v) => setState(() => _wh = v),
                ),
              SwitchListTile(
                value: _ext,
                contentPadding: EdgeInsets.zero,
                title: const Text('این پسته را به فراوری‌کنندهٔ بیرونی می‌دهیم'),
                subtitle: const Text('کرایهٔ او بستانکارش می‌شود؛ خروجی‌ها همچنان امانی مشتری‌اند.'),
                onChanged: (bool v) => setState(() => _ext = v),
              ),
              if (_ext)
                Row(children: <Widget>[
                  Expanded(child: TextField(controller: _extParty, decoration: _dec('فراوری‌کنندهٔ بیرونی'))),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FieldGate(field: 'proc.fee', child: TextField(
                      controller: _extFee,
                      keyboardType: _numKb,
                      inputFormatters: <ThousandsInputFormatter>[ThousandsInputFormatter()],
                      decoration: _dec('کرایهٔ فراوری‌کنندهٔ بیرونی (کل)'),
                    )),
                  ),
                ]),
            ],
            if (_received) ...<Widget>[gap, _outputsSection()],
            gap,
            TextField(controller: _note, decoration: _dec('یادداشت (اختیاری)')),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _saving ? null : _submit,
              icon: const Icon(Icons.save_outlined),
              label: Text(_saving ? 'در حال ثبت…' : (_isEdit ? 'ذخیرهٔ ویرایش' : 'ثبت سفارش')),
            ),
            if (!_isEdit) ...<Widget>[
              const SizedBox(height: 8),
              OutlinedButton.icon(onPressed: _saving ? null : _saveDraft, icon: const Icon(Icons.edit_note), label: const Text('ذخیره به‌عنوان پیش‌نویس')),
            ],
          ],
        ]);
      }),
    );
  }
}

/// دریافت خروجی‌های سفارش برون‌سپاری/امانی با فرم خروجی کارگاه داخلی.
class ProcReceiveScreen extends StatefulWidget {
  const ProcReceiveScreen({super.key, required this.order});
  final Map<String, dynamic> order;

  @override
  State<ProcReceiveScreen> createState() => _ProcReceiveScreenState();
}

class _ProcReceiveScreenState extends State<ProcReceiveScreen> {
  final List<Map<String, dynamic>> _outs = <Map<String, dynamic>>[];
  List<WsCat> _cats = <WsCat>[];
  DateTime _date = DateTime.now();
  bool _saving = false;

  Map<String, dynamic> get _o => widget.order;
  bool get _rec => _o['direction'] == kProcReceivedDir;
  String get _op => '${_o['op_type'] ?? 'production'}';
  double get _inKg => ReturnsHelp.d(_o['input_kg']);
  double get _outKg => _outs.fold<double>(0, (double s, Map<String, dynamic> r) => s + ReturnsHelp.d(r['kg']));
  double get _waste => ((_inKg - _outKg) * 1000).round() / 1000;

  @override
  void initState() {
    super.initState();
    _loadCats();
  }

  Future<void> _loadCats() async {
    try {
      final List<WsCat> c = await WsCats.load();
      if (mounted) setState(() => _cats = c);
    } on StockApiException catch (e) {
      if (mounted) _snack(context, e.message);
    }
  }

  String _title(Map<String, dynamic> r) {
    final String kind = '${r['kind_name'] ?? ''}';
    final String grade = kWsGradeLabels['${r['grade']}'] ?? '${r['grade'] ?? ''}';
    final WsCat? c = WsCats.byId(_cats, r['category_id'] == null ? null : ReturnsHelp.d(r['category_id']).toInt());
    if (kind.isEmpty) return grade;
    if (_op == 'crack') return kind == grade ? grade : '$grade — $kind';
    return c == null ? kind : '${c.name} — $kind';
  }

  Future<void> _edit([int? i]) async {
    final Map<String, dynamic>? row = i == null ? null : _outs[i];
    final List<Map<String, dynamic>> ins = ReturnsHelp.maps(_o['inputs']);
    final Map<String, dynamic>? res = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => WsOutputDialog(row: row, defaultOwner: '', op: _op, cats: _cats, noPrice: true, inputType: ins.isEmpty ? null : '${ins.first['type_name'] ?? ''}'),
    );
    await _loadCats();
    if (res == null || !mounted) return;
    setState(() => i == null ? _outs.add(res) : _outs[i] = res);
  }

  Future<void> _submit() async {
    if (_outs.isEmpty) return _snack(context, 'حداقل یک خروجی ثبت کنید');
    if (_waste < -0.0005 && _op != 'abkhandan') return _snack(context, 'جمع خروجی‌ها (${_kg(_outKg)}) از ورودی (${_kg(_inKg)}) بیشتر است');
    setState(() => _saving = true);
    try {
      final bool queued = await ProcessingStore.write('processing.receive', <String, dynamic>{
        'uid': ReturnsHelp.newUid('precv'),
        'id': ReturnsHelp.d(_o['id']).toInt(),
        'date': ReturnsHelp.iso(_date),
        'waste_kg': _waste,
        'outputs': <Map<String, dynamic>>[
          for (final Map<String, dynamic> r in _outs)
            <String, dynamic>{
              ...r,
              'type_name': '${r['kind_name'] ?? ''}'.isNotEmpty ? r['kind_name'] : (r['type_name'] ?? kWsGradeLabels['${r['grade']}'] ?? 'خروجی'),
            },
        ],
        if (_outs.any((Map<String, dynamic> r) => r['warehouse_uid'] != null)) 'warehouse_uid': _outs.firstWhere((Map<String, dynamic> r) => r['warehouse_uid'] != null)['warehouse_uid'],
      }, 'دریافت خروجی ${_rec ? 'فراوری امانی' : 'برون‌سپاری'}: ${_o['party'] ?? ''}');
      if (!mounted) return;
      _snack(context, queued ? 'آفلاین ذخیره شد؛ پس از اتصال ارسال می‌شود' : 'دریافت ثبت شد');
      Navigator.pop(context, true);
    } on StockApiException catch (e) {
      if (mounted) _snack(context, e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final Map<String, dynamic> preview = <String, dynamic>{..._o, 'outputs': _outs};
    return Scaffold(
      appBar: AppBar(title: Text('دریافت خروجی — ${kWsOpLabels[_op] ?? ''}'), actions: const <Widget>[GuideButton('processing_flow')]),
      body: ListView(padding: const EdgeInsets.all(14), children: <Widget>[
        Text('${_rec ? 'مشتری' : 'فراوری‌کننده'}: ${_o['party'] ?? ''}  •  ورودی ${_kg(_inKg)} کیلو'),
        const SizedBox(height: 8),
        JalaliDateField(label: 'تاریخ پایان (دریافت خروجی)', value: _date, onChanged: (DateTime d) => setState(() => _date = d)),
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
              Row(children: <Widget>[
                Expanded(child: Text('خروجی‌ها', style: Theme.of(context).textTheme.titleMedium)),
                TextButton.icon(onPressed: () => _edit(), icon: const Icon(Icons.add), label: const Text('ثبت خروجی')),
              ]),
              if (_outs.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('هنوز خروجی ثبت نشده')),
              for (int i = 0; i < _outs.length; i++)
                ListTile(
                  dense: true,
                  title: Text('${_title(_outs[i])} — ${_kg(_outs[i]['kg'])} کیلو'),
                  subtitle: '${_outs[i]['lot_name'] ?? ''}'.isEmpty ? null : Text('نام لات ${_outs[i]['lot_name']}'),
                  onTap: () => _edit(i),
                  trailing: IconButton(icon: const Icon(Icons.delete_outline), onPressed: () => setState(() => _outs.removeAt(i))),
                ),
            ]),
          ),
        ),
        ...procOpInfo(context, preview, showMoney: false),
        const SizedBox(height: 16),
        FilledButton.icon(onPressed: _saving ? null : _submit, icon: const Icon(Icons.check), label: Text(_saving ? 'در حال ثبت…' : 'ثبت دریافت')),
      ]),
    );
  }
}

/// اطلاعات نوع عملیات + تراز وزنی + (شکست) گرم و پرتی برای سفارش برون‌سپاری/امانی.
List<Widget> procOpInfo(BuildContext context, Map<String, dynamic> d, {bool showMoney = true}) {
  final String op = '${d['op_type'] ?? ''}';
  if (op.isEmpty) return const <Widget>[];
  final bool rec = d['direction'] == kProcReceivedDir;
  final List<Map<String, dynamic>> outs = ReturnsHelp.maps(d['outputs']);
  final double inKg = ReturnsHelp.d(d['input_kg']);
  final double outKg = outs.fold<double>(0, (double s, Map<String, dynamic> r) => s + ReturnsHelp.d(r['kg']));
  double sum(String g) => outs.where((Map<String, dynamic> r) => r['grade'] == g).fold<double>(0, (double s, Map<String, dynamic> r) => s + ReturnsHelp.d(r['kg']));
  Widget kv(String k, String v, {bool strong = false, Color? color}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(children: <Widget>[
          Expanded(child: Text(k)),
          Flexible(child: Text(v, textAlign: TextAlign.end, style: TextStyle(fontWeight: strong ? FontWeight.bold : null, color: color))),
        ]),
      );
  final double? declared = d['crack_loss_gram'] == null ? null : ReturnsHelp.d(d['crack_loss_gram']);
  final List<Widget> rows = <Widget>[
    Text('${rec ? 'فراوری امانی' : 'برون‌سپاری'} — ${kWsOpLabels[op] ?? op}${'${d['prod_kind'] ?? ''}'.isEmpty ? '' : ' (${d['prod_kind']})'}',
        style: Theme.of(context).textTheme.titleMedium),
    Text('شروع ${jalaliDate('${d['date'] ?? ''}')}  •  ${'${d['receive_date'] ?? ''}'.isEmpty ? 'در جریان' : 'پایان ${jalaliDate('${d['receive_date']}')}'}'), // v86
    if ('${d['crack_line_name'] ?? ''}'.isNotEmpty) Text('خط شکست: ${d['crack_line_name']}'),
    if ('${d['ext_party'] ?? ''}'.isNotEmpty) Text('فراوری‌کنندهٔ بیرونی: ${d['ext_party']}${showMoney && d['ext_fee'] != null ? ' — کرایه ${Fmt.money(ReturnsHelp.d(d['ext_fee']), label: false)}' : ''}'),
    if (showMoney && d['other_cost'] != null) Text('سایر هزینه‌ها: ${Fmt.money(ReturnsHelp.d(d['other_cost']), label: false)} (داخل ${rec ? 'مطالبه' : 'کرایه'})'),
    const Divider(),
    if (op != 'abkhandan') kv('وزن ورودی', '${_kg(inKg)} کیلو'),
  ];
  if (op == 'abkhandan') {
    // v85: آبخندان ⇒ وزن ارسالی/دریافتی، کم‌بود یا وزن اضافه‌شده، درصد رطوبت با علامت، میانگین انس و گرم ارسالی (چند لات)
    final List<Map<String, num?>> og = <Map<String, num?>>[
      for (final Map<String, dynamic> r in ReturnsHelp.maps(d['inputs']))
        <String, num?>{'kg': ReturnsHelp.d(r['kg']), 'ounce': r['ounce'] == null ? null : ReturnsHelp.d(r['ounce']), 'gram': r['gram'] == null ? null : ReturnsHelp.d(r['gram'])},
    ];
    final double inCost = ReturnsHelp.d(d['input_cost']);
    rows.addAll(wsMoistureRows(context,
        sentKg: inKg,
        recvKg: outKg,
        avgOunce: wsWeightedAvg(og, 'ounce'),
        avgGram: wsWeightedAvg(og, 'gram'),
        gramOut: procAvgOg(outs)['gram'], // v87
        buyPerKg: showMoney && !rec && inKg > 0 && inCost > 0 ? inCost / inKg : null));
  } else if (outs.isNotEmpty) {
    final double waste = ((inKg - outKg) * 1000).round() / 1000;
    rows.addAll(<Widget>[
      kv('وزن خروجی کل', '${_kg(outKg)} کیلو'),
      kv(waste >= 0 ? 'ضایعات' : 'اضافه وزن', '${_kg(waste.abs())} کیلو${inKg > 0 ? ' (${_f2(waste.abs() * 100 / inKg)}٪)' : ''}', strong: true, color: waste > 0 ? Colors.red : null),
    ]);
    if (op == 'crack' && sum('kernel') > 0) {
      final WsCrackResult r = wsCrackResult(
        inKg: inKg,
        gram: d['input_gram'] == null ? (d['sent_gram_pct'] == null ? null : ReturnsHelp.d(d['sent_gram_pct'])) : ReturnsHelp.d(d['input_gram']),
        kernelKg: sum('kernel'),
        lineLoss: declared,
        uncrackedKg: sum('uncracked'),
        outKg: outKg,
      );
      rows.addAll(<Widget>[
        const Divider(),
        kv('مغز / پوست / نشکن', '${_kg(sum('kernel'))} / ${_kg(sum('hull'))} / ${_kg(sum('uncracked'))} کیلو'),
        kv('گرم ارسالی', r.initGram == null ? '—' : _f2(r.initGram!)),
        kv('گرم دریافتی', r.recvGram == null ? '—' : _f2(r.recvGram!)),
        kv('افت گرم واقعی', r.lossGram == null ? '—' : _f2(r.lossGram!), strong: true),
        if (declared != null) kv(rec ? 'گرم پرتی خط' : 'گرم پرتی اعلامی فراوری‌کننده', _f2(declared)),
        if (r.gramVsLine != null)
          Text(
            r.gramVsLine!.abs() < 0.005 ? 'افت واقعی برابر اعلامی است' : 'افت واقعی ${_f2(r.gramVsLine!.abs())} گرم ${r.gramVsLine! > 0 ? 'بیشتر' : 'کمتر'} از اعلامی است',
            style: TextStyle(fontWeight: FontWeight.bold, color: r.gramVsLine! > 0.005 ? Colors.red : Colors.green),
          ),
        if (r.lossKg != null) kv('وزن پرتی (مغز)', '${_kg(r.lossKg)} کیلو'),
      ]);
    }
  }
  return <Widget>[
    Card(
      color: Theme.of(context).colorScheme.secondaryContainer.withValues(alpha: 0.4),
      child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows)),
    ),
  ];
}

// ---------------------------------------------------------------------------
// v85 — «تولید (سورت)» پیوسته به شکست (همان فرایند): کارگاه داخلی، برون‌سپاری، امانی
// ---------------------------------------------------------------------------

/// عنوان یک خروجی شکست (درجه + نوع).
String procOutTitle(Map<String, dynamic> r) {
  final String grade = kWsGradeLabels['${r['grade']}'] ?? '${r['type_name'] ?? ''}';
  final String kind = '${r['kind_name'] ?? ''}';
  return kind.isEmpty || kind == grade ? grade : '$grade — $kind';
}

/// انتخاب یک خروجی شکست برای ارسال به تولید.
class _ChainPick {
  _ChainPick(this.row, {required bool on})
      : sel = on,
        kg = TextEditingController(text: _numText(_left(row, 'lot_remaining', 'kg'))),
        small = TextEditingController(text: _numText(_left(row, 'lot_small_left', 'small_sacks'))),
        large = TextEditingController(text: _numText(_left(row, 'lot_large_left', 'large_sacks')));
  final Map<String, dynamic> row;
  bool sel;
  final TextEditingController kg;
  final TextEditingController small;
  final TextEditingController large;
  static double _left(Map<String, dynamic> r, String k, String fb) => r[k] == null ? ReturnsHelp.d(r[fb]) : ReturnsHelp.d(r[k]);
  double get maxKg => _left(row, 'lot_remaining', 'kg');
  void dispose() {
    kg.dispose();
    small.dispose();
    large.dispose();
  }
}

/// دیالوگ «ارسال خروجی‌های شکست به تولید (سورت)»: انتخاب خروجی‌ها (+ وزن و عدل)، نوع تولید، تاریخ و (برون‌سپاری/امانی) اجرت.
/// خروجی: {prod_kind, date, items:[{uid, purchase_id, kg, small_sacks, large_sacks, code, type_name}], fee_basis?, fee_value?, other_cost?}.
class ChainSortDialog extends StatefulWidget {
  const ChainSortDialog({super.key, required this.outputs, this.withFee = false, this.feeHint});
  final List<Map<String, dynamic>> outputs;
  final bool withFee;
  final String? feeHint;

  @override
  State<ChainSortDialog> createState() => _ChainSortDialogState();
}

class _ChainSortDialogState extends State<ChainSortDialog> {
  static const String _newKind = '\u0000new';
  late final List<_ChainPick> _picks = <_ChainPick>[
    for (final Map<String, dynamic> r in widget.outputs)
      if (r['lot_id'] != null && _ChainPick._left(r, 'lot_remaining', 'kg') > 0) _ChainPick(r, on: r['grade'] == 'kernel'),
  ];
  List<String> _kinds = <String>[...kWsProdKinds];
  String? _kind;
  int _rev = 0;
  DateTime _date = DateTime.now();
  String _basis = 'per_kg';
  final TextEditingController _fee = TextEditingController();
  final TextEditingController _other = TextEditingController();
  String? _err;

  @override
  void initState() {
    super.initState();
    ProcessingStore.cachedWorkshopList().then((Map<String, dynamic> c) {
      final List<String> k = <String>[...kWsProdKinds];
      for (final Map<String, dynamic> o in ReturnsHelp.maps(c['items'])) {
        final String v = '${o['prod_kind'] ?? ''}'.trim();
        if (v.isNotEmpty && v != 'سورت' && !k.contains(v)) k.add(v);
      }
      if (mounted) setState(() => _kinds = k);
    });
  }

  @override
  void dispose() {
    for (final _ChainPick p in _picks) {
      p.dispose();
    }
    _fee.dispose();
    _other.dispose();
    super.dispose();
  }

  double get _sum => _picks.where((_ChainPick p) => p.sel).fold<double>(0, (double s, _ChainPick p) => s + wsParseNum(p.kg.text));

  void _ok() {
    if (_kind == null || _kind!.isEmpty) return setState(() => _err = 'نوع تولید را انتخاب کنید');
    final List<Map<String, dynamic>> items = <Map<String, dynamic>>[];
    for (final _ChainPick p in _picks) {
      if (!p.sel) continue;
      final double kg = wsParseNum(p.kg.text);
      if (kg <= 0) return setState(() => _err = 'وزن «${procOutTitle(p.row)}» باید بیشتر از صفر باشد');
      if (kg - p.maxKg > 1e-6) return setState(() => _err = 'وزن «${procOutTitle(p.row)}» از مانده (${_kg(p.maxKg)} کیلو) بیشتر است');
      items.add(<String, dynamic>{
        'uid': ReturnsHelp.newUid('wi'),
        'purchase_id': ReturnsHelp.d(p.row['lot_id']).toInt(),
        'kg': kg,
        'small_sacks': wsParseNum(p.small.text),
        'large_sacks': wsParseNum(p.large.text),
        'code': p.row['code'],
        'type_name': p.row['kind_name'] ?? p.row['type_name'],
      });
    }
    if (items.isEmpty) return setState(() => _err = 'حداقل یک خروجی را برای ارسال به تولید انتخاب کنید');
    if (wsParseNum(_fee.text) < 0 || wsParseNum(_other.text) < 0) return setState(() => _err = 'اجرت و هزینه نمی‌تواند منفی باشد');
    Navigator.pop(context, <String, dynamic>{
      'prod_kind': _kind,
      'date': ReturnsHelp.iso(_date),
      'items': items,
      if (widget.withFee) ...<String, dynamic>{'fee_basis': _basis, 'fee_value': wsParseNum(_fee.text), 'other_cost': wsParseNum(_other.text)},
    });
  }

  Future<void> _pickKind(String? v) async {
    if (v != _newKind) return setState(() => _kind = v);
    final TextEditingController c = TextEditingController();
    final String? n = await showDialog<String>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('نوع تولید تازه'),
        content: TextField(controller: c, autofocus: true, maxLength: 100, decoration: _dec('نام')),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('انصراف')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('افزودن')),
        ],
      ),
    );
    c.dispose();
    if (!mounted) return;
    setState(() {
      if (n != null && n.isNotEmpty && !_kinds.contains(n)) _kinds = <String>[..._kinds, n];
      if (n != null && n.isNotEmpty) _kind = n;
      _rev++;
    });
  }

  @override
  Widget build(BuildContext context) {
    TextField f(TextEditingController c, String l) =>
        TextField(controller: c, keyboardType: _numKb, decoration: _dec(l).copyWith(isDense: true), onChanged: (_) => setState(() {}));
    return AlertDialog(
      title: const Text('ارسال خروجی‌های شکست به تولید (سورت)'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
            const Text('در همین فرایند شکست؛ نیازی به تعریف عملیات تازه نیست.', style: TextStyle(fontSize: 12.5)),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              key: ValueKey<String>('ck-$_kind-$_rev'),
              initialValue: _kinds.contains(_kind) ? _kind : null,
              isExpanded: true,
              hint: const Text('انتخاب کنید'),
              decoration: _dec('نوع تولید'),
              items: <DropdownMenuItem<String>>[
                for (final String k in _kinds) DropdownMenuItem<String>(value: k, child: Text(k, overflow: TextOverflow.ellipsis)),
                const DropdownMenuItem<String>(value: _newKind, child: Text('+ افزودن نوع تازه…', style: TextStyle(color: Colors.blue))),
              ],
              onChanged: _pickKind,
            ),
            const SizedBox(height: 10),
            JalaliDateField(label: 'تاریخ شروع تولید', value: _date, onChanged: (DateTime d) => setState(() => _date = d)),
            const SizedBox(height: 10),
            Text('خروجی‌های شکست', style: Theme.of(context).textTheme.titleSmall),
            if (_picks.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('خروجیِ دارای مانده‌ای برای ارسال نیست.', style: TextStyle(color: Colors.red))),
            for (final _ChainPick p in _picks)
              Card(
                margin: const EdgeInsets.only(top: 6),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(6, 4, 6, 8),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: p.sel,
                      title: Text('${procOutTitle(p.row)}${'${p.row['code'] ?? ''}'.isEmpty ? '' : '  ·  ${p.row['code']}'}'),
                      subtitle: Text('مانده ${_kg(p.maxKg)} کیلو'),
                      onChanged: (bool? v) => setState(() => p.sel = v ?? false),
                    ),
                    if (p.sel)
                      Row(children: <Widget>[
                        Expanded(flex: 2, child: f(p.kg, 'وزن (کیلو)')),
                        const SizedBox(width: 6),
                        Expanded(child: f(p.large, 'عدل بزرگ')),
                        const SizedBox(width: 6),
                        Expanded(child: f(p.small, 'عدل کوچک')),
                      ]),
                  ]),
                ),
              ),
            Padding(padding: const EdgeInsets.only(top: 8), child: Text('جمع ارسالی به تولید: ${_kg(_sum)} کیلو', style: const TextStyle(fontWeight: FontWeight.bold))),
            if (widget.withFee) ...<Widget>[
              const SizedBox(height: 10),
              Text(widget.feeHint ?? 'اجرت تولید', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 6),
              Wrap(spacing: 6, runSpacing: 6, children: <Widget>[
                SizedBox(
                  width: 150,
                  child: DropdownButtonFormField<String>(
                    initialValue: _basis,
                    decoration: _dec('روش اجرت').copyWith(isDense: true),
                    items: const <DropdownMenuItem<String>>[
                      DropdownMenuItem<String>(value: 'per_kg', child: Text('هر کیلو')),
                      DropdownMenuItem<String>(value: 'fixed', child: Text('مبلغ کل')),
                    ],
                    onChanged: (String? v) => setState(() => _basis = v ?? 'per_kg'),
                  ),
                ),
                SizedBox(
                  width: 170,
                  child: TextField(
                    controller: _fee,
                    keyboardType: _numKb,
                    inputFormatters: <ThousandsInputFormatter>[ThousandsInputFormatter()],
                    decoration: _dec(_basis == 'per_kg' ? 'اجرت هر کیلو' : 'اجرت (کل)').copyWith(isDense: true),
                  ),
                ),
                SizedBox(
                  width: 170,
                  child: TextField(
                    controller: _other,
                    keyboardType: _numKb,
                    inputFormatters: <ThousandsInputFormatter>[ThousandsInputFormatter()],
                    decoration: _dec('سایر هزینه‌ها').copyWith(isDense: true),
                  ),
                ),
              ]),
            ],
            if (_err != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_err!, style: const TextStyle(color: Colors.red))),
          ]),
        ),
      ),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('انصراف')),
        FilledButton.icon(onPressed: _picks.isEmpty ? null : _ok, icon: const Icon(Icons.send), label: const Text('ارسال به تولید')),
      ],
    );
  }
}

/// کاشی یک «تولید (سورت)» پیوسته.
Widget procChainChildTile(BuildContext context, Map<String, dynamic> c, VoidCallback onTap) {
  final String st = '${c['status'] ?? ''}';
  final String state = st == kWsOpen ? 'در کارگاه (باز)' : (st == 'in_progress' ? 'در جریان' : (st == 'closed' ? 'تحویل‌شده' : 'بسته / دریافت‌شده'));
  return ListTile(
    dense: true,
    contentPadding: const EdgeInsets.symmetric(horizontal: 4),
    leading: const Icon(Icons.call_split),
    title: Text('${kWsOpLabels['production']}${'${c['prod_kind'] ?? ''}'.isEmpty ? '' : ' — ${c['prod_kind']}'}  •  $state'),
    subtitle: Text('${jalaliDate('${c['date'] ?? ''}')}  •  ورودی ${_kg(c['input_kg'])} · خروجی ${_kg(c['output_kg'])} کیلو'),
    trailing: const Icon(Icons.chevron_left),
    onTap: onTap,
  );
}

/// v85: کادر «تولید (سورت) در همین فرایند» (هر سه حالت) یا «بخشی از فرایند شکست» برای تولید پیوسته.
/// [onSend] null ⇒ دکمهٔ ارسال نمایش داده نمی‌شود. [hint] پیام وضعیتی که ارسال هنوز ممکن نیست.
Widget procChainCard(BuildContext context, Map<String, dynamic> d, {VoidCallback? onSend, String? hint, required void Function(Map<String, dynamic> child) onOpen, VoidCallback? onOpenParent}) {
  final Map<String, dynamic>? parent = d['parent'] is Map ? Map<String, dynamic>.from(d['parent'] as Map) : null;
  if (parent != null || ReturnsHelp.d(d['parent_id']) > 0) {
    return Card(
      child: ListTile(
        leading: const Icon(Icons.account_tree_outlined),
        title: Text('بخشی از فرایند شکست${parent == null ? '' : ' ${jalaliDate('${parent['date'] ?? ''}')}'}${'${parent?['crack_line_name'] ?? ''}'.isEmpty ? '' : ' — ${parent!['crack_line_name']}'}'),
        subtitle: const Text('ورودی‌های این تولید، خروجی‌های همان شکست‌اند.'),
        trailing: onOpenParent == null ? null : const Icon(Icons.chevron_left),
        onTap: onOpenParent,
      ),
    );
  }
  final List<Map<String, dynamic>> kids = ReturnsHelp.maps(d['children']);
  return Card(
    child: Padding(
      padding: const EdgeInsets.all(8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
        Row(children: <Widget>[
          Expanded(child: Text('تولید (سورت) در همین فرایند', style: Theme.of(context).textTheme.titleMedium)),
          if (onSend != null) TextButton.icon(onPressed: onSend, icon: const Icon(Icons.call_split), label: const Text('ارسال به تولید (سورت)')),
        ]),
        if (hint != null) Padding(padding: const EdgeInsets.all(6), child: Text(hint, style: TextStyle(fontSize: 12.5, color: Theme.of(context).hintColor))),
        if (kids.isEmpty && hint == null) const Padding(padding: EdgeInsets.all(6), child: Text('هنوز خروجی‌ای به تولید فرستاده نشده.')),
        for (final Map<String, dynamic> c in kids) procChainChildTile(context, c, () => onOpen(c)),
      ]),
    ),
  );
}

/// v85: کادر زنجیرهٔ سفارش برون‌سپاری/امانی (صفحهٔ جزئیات فراوری). [openOrder] صفحهٔ سفارش با id سرور را باز می‌کند.
List<Widget> procChainSection(BuildContext context, Map<String, dynamic> d,
    {required bool canCreate, required Future<void> Function(int id) openOrder, required VoidCallback onChanged}) {
  final String op = '${d['op_type'] ?? ''}';
  final bool chained = d['parent'] is Map || ReturnsHelp.d(d['parent_id']) > 0;
  if (op != 'crack' && !chained) return const <Widget>[];
  final bool rec = d['direction'] == kProcReceivedDir;
  final String status = '${d['status'] ?? ''}';
  final bool ready = status == 'done';
  Future<void> send() async {
    final Map<String, dynamic>? r = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => ChainSortDialog(
        outputs: ReturnsHelp.maps(d['outputs']),
        withFee: true,
        feeHint: rec ? 'اجرت تولید (بدهکار مشتری)' : 'اجرت تولید (بستانکار فراوری‌کننده؛ روی بهای خروجی‌ها)',
      ),
    );
    if (r == null || !context.mounted) return;
    try {
      final Map<String, dynamic> res = await StockApi.call('processing.create', <String, dynamic>{
        'uid': ReturnsHelp.newUid('proc'),
        'direction': d['direction'],
        'party': d['party'],
        'date': r['date'],
        'service': 'other',
        'op_type': 'production',
        'prod_kind': r['prod_kind'],
        'parent_id': ReturnsHelp.d(d['id']).toInt(),
        'fee_basis': r['fee_basis'] ?? 'per_kg',
        'fee_value': r['fee_value'] ?? 0,
        'other_cost': r['other_cost'] ?? 0,
        'standard_yield_pct': 100,
        'waste_charge_per_kg': 0,
        if (d['warehouse_uid'] != null) 'warehouse_uid': d['warehouse_uid'],
        'items': <Map<String, dynamic>>[
          for (final Map<String, dynamic> it in ReturnsHelp.maps(r['items']))
            <String, dynamic>{'purchase_id': it['purchase_id'], 'kg': it['kg'], 'small_sacks': it['small_sacks'], 'large_sacks': it['large_sacks']},
        ],
      });
      if (!context.mounted) return;
      _snack(context, 'تولید (سورت) در همین فرایند ثبت شد');
      onChanged();
      final int id = ReturnsHelp.d(res['id']).toInt();
      if (id > 0) await openOrder(id);
    } on StockApiException catch (e) {
      if (context.mounted) _snack(context, e.message);
    }
  }

  String? hint;
  if (status == 'in_progress') hint = 'پس از «دریافت خروجی» شکست، خروجی‌ها را در همین فرایند به تولید (سورت) بفرستید.';
  // v86: شکست امانی ⇒ شیفت‌ها (شیفت، تاریخ، اپراتور، ساعت شروع/پایان) + جمع ساعات و شیفت‌ها
  final Widget? shiftsCard = rec && op == 'crack' && StaffPerms.I.fieldShown('proc.shifts') // v87
      ? WsShiftsCard(
          shifts: ReturnsHelp.maps(d['shifts']),
          editable: canCreate && StaffPerms.I.fieldEditable('proc.shifts'),
          hint: status == 'in_progress' ? 'پیش از دریافت خروجی‌ها، شیفت‌های کار خط شکست را وارد کنید.' : null,
          onSave: (List<Map<String, dynamic>> v) async {
            try {
              await StockApi.call('processing.shifts_save', <String, dynamic>{'id': ReturnsHelp.d(d['id']).toInt(), 'shifts': v});
              onChanged();
            } on StockApiException catch (e) {
              if (context.mounted) _snack(context, e.message);
            }
          },
        )
      : null;
  if (status == 'closed') hint = 'خروجی‌های این شکست به مشتری تحویل شده است.';
  return <Widget>[
    if (shiftsCard != null) shiftsCard,
    procChainCard(
      context,
      d,
      onSend: canCreate && ready && StaffPerms.I.fieldEditable('proc.chain') ? send : null, // v87
      hint: hint ?? (rec && ready && ReturnsHelp.maps(d['children']).isNotEmpty ? '«تحویل به مشتری» در این شکست فقط ماندهٔ فرستاده‌نشده به تولید را تحویل می‌دهد.' : null),
      onOpen: (Map<String, dynamic> c) => openOrder(ReturnsHelp.d(c['id']).toInt()),
      onOpenParent: d['parent'] is Map ? () => openOrder(ReturnsHelp.d((d['parent'] as Map)['id']).toInt()) : null,
    ),
    const SizedBox(height: 8),
  ];
}

/// v85: کادر رطوبت آبخندان (کم‌بود / وزن اضافه‌شده و درصد رطوبت با علامت) + میانگین انس و گرم ارسالی.
/// [buyPerKg] فقط برای دارندهٔ مجوز بها: ارزش کم‌بود (= کم‌بود × فی ورودی) که روی بار می‌نشیند.
List<Widget> wsMoistureRows(BuildContext context, {required double sentKg, required double recvKg, double? avgOunce, double? avgGram, double? buyPerKg, double? gramOut}) {
  Widget kv(String k, String v, {bool strong = false, Color? color}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(children: <Widget>[
          Expanded(child: Text(k)),
          Flexible(child: Text(v, textAlign: TextAlign.end, style: TextStyle(fontWeight: strong ? FontWeight.bold : null, color: color))),
        ]),
      );
  final WsMoisture? m = wsMoisture(sentKg, recvKg);
  final String pct = m == null ? '—' : '${m.pct > 0 ? '+' : (m.pct < 0 ? '−' : '')}${_f2(m.pct.abs())}٪';
  return <Widget>[
    Text('اطلاعات خروجی آبخندان', style: Theme.of(context).textTheme.titleSmall),
    kv('وزن ارسالی', '${_kg(sentKg)} کیلو'),
    if (avgOunce != null) kv('میانگین انس ارسالی', faNum(avgOunce, dec: 2)),
    if (avgGram != null) kv('میانگین گرم ارسالی', _f2(avgGram)),
    kv('وزن دریافتی', recvKg > 0 ? '${_kg(recvKg)} کیلو' : '—'),
    if (m != null && m.shortage) ...<Widget>[
      kv('کم‌بود وزن', '${_kg(m.absKg)} کیلو', strong: true, color: Colors.red),
      if (buyPerKg != null && buyPerKg > 0) kv('فی کم‌بود (روی بار اعمال می‌شود)', Fmt.money(m.absKg * buyPerKg, label: false)),
    ],
    if (m != null && m.added) kv('وزن اضافه‌شده', '${_kg(m.absKg)} کیلو', strong: true, color: Colors.green),
    kv('درصد رطوبت', pct, strong: true, color: m == null || m.diffKg == 0 ? null : (m.shortage ? Colors.red : Colors.green)),
    if (m != null && m.shortage) Text('کم‌بود وزن به این دلیل است که پستهٔ تحویلی رطوبت کمتری دارد (درصد منفی = کم‌بود × ۱۰۰ ÷ وزن ارسالی).', style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor)),
    if (m != null && m.added) Text('پستهٔ تحویلی رطوبت بیشتری دارد (درصد مثبت = وزن اضافه‌شده × ۱۰۰ ÷ وزن ارسالی).', style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor)),
    // v87: مقایسهٔ گرم ورودی و خروجی + گرم برآوردی (گرم ورودی ± درصد کم‌بود/زیادبود)
    if (avgGram != null || gramOut != null) ...<Widget>[
      const Divider(),
      kv('گرم ورودی', avgGram == null ? '—' : _f2(avgGram)),
      kv('گرم خروجی (ثبت‌شده؛ مبنای اصلی)', gramOut == null ? '—' : _f2(gramOut), strong: true),
      if (avgGram != null && gramOut != null) kv('اختلاف گرم (خروجی − ورودی)', '${gramOut - avgGram > 0 ? '+' : (gramOut - avgGram < 0 ? '−' : '')}${_f2((gramOut - avgGram).abs())}'),
      if (wsAbEstimatedGram(avgGram, m) != null)
        kv('گرم برآوردی (گرم ورودی ${m!.shortage ? '−' : '+'} ${_f2(m.pct.abs())}٪)', _f2(wsAbEstimatedGram(avgGram, m)!)),
    ],
  ];
}

// ---------------------------------------------------------------------------
// v86 — گزارش پایان فرایند (PDF) برون‌سپاری و امانی
// ---------------------------------------------------------------------------

/// میانگین موزون انس و گرم ردیف‌ها (ورودی: ستون ounce/gram لات؛ خروجی: attrs).
Map<String, double?> procAvgOg(List<Map<String, dynamic>> rows) {
  double? v(dynamic x) => x == null ? null : ReturnsHelp.d(x);
  final List<Map<String, num?>> og = <Map<String, num?>>[
    for (final Map<String, dynamic> r in rows)
      <String, num?>{
        'kg': ReturnsHelp.d(r['kg']),
        'ounce': v(r['ounce']) ?? (r['attrs'] is Map ? v((r['attrs'] as Map)['ounce']) : null),
        'gram': v(r['gram']) ?? (r['attrs'] is Map ? v((r['attrs'] as Map)['gram']) : null),
      },
  ];
  return <String, double?>{'ounce': wsWeightedAvg(og, 'ounce'), 'gram': wsWeightedAvg(og, 'gram')};
}

/// ردیف‌های مشترک گزارش پایان فرایند: میانگین‌ها، شکست (پرت اعلامی و واقعی)، آبخندان (رطوبت)، شیفت‌ها.
List<List<String>> procReportRows(Map<String, dynamic> d, {double? inKg0}) {
  final String op = '${d['op_type'] ?? ''}';
  final List<Map<String, dynamic>> ins = ReturnsHelp.maps(d['inputs']), outs = ReturnsHelp.maps(d['outputs']);
  final double inKg = inKg0 ?? ReturnsHelp.d(d['input_kg']);
  final double outKg = outs.fold<double>(0, (double s, Map<String, dynamic> r) => s + ReturnsHelp.d(r['kg']));
  double sum(String g) => outs.where((Map<String, dynamic> r) => r['grade'] == g).fold<double>(0, (double s, Map<String, dynamic> r) => s + ReturnsHelp.d(r['kg']));
  // v87: شکست ⇒ انس/گرم نشکن جدا (فقط ثبت؛ در میانگین خروجی و مغز و پرتی اثری ندارد)
  final List<Map<String, dynamic>> uncr = op == 'crack' ? outs.where((Map<String, dynamic> r) => r['grade'] == 'uncracked').toList() : <Map<String, dynamic>>[];
  final Map<String, double?> ai = procAvgOg(ins), ao = procAvgOg(op == 'crack' ? outs.where((Map<String, dynamic> r) => r['grade'] != 'uncracked').toList() : outs);
  final Map<String, double?> au = procAvgOg(uncr);
  final List<List<String>> x = <List<String>>[
    if (ai['ounce'] != null) <String>['میانگین انس ورودی', faNum(ai['ounce']!, dec: 2)],
    if (ai['gram'] != null) <String>['میانگین گرم ورودی', _f2(ai['gram']!)],
    if (ao['ounce'] != null && op != 'abkhandan') <String>['میانگین انس خروجی', faNum(ao['ounce']!, dec: 2)],
    if (ao['gram'] != null && op != 'abkhandan') <String>['میانگین گرم خروجی', _f2(ao['gram']!)],
    if (au['ounce'] != null) <String>['انس نشکن (ثبت)', faNum(au['ounce']!, dec: 2)],
    if (au['gram'] != null) <String>['گرم نشکن (ثبت)', _f2(au['gram']!)],
  ];
  if (outs.isNotEmpty && op != 'abkhandan') {
    final double w = ((inKg - outKg) * 1000).round() / 1000;
    x.add(<String>[w >= 0 ? 'ضایعات (ورودی − خروجی)' : 'اضافه وزن', '${_kg(w.abs())} کیلو${inKg > 0 ? ' (${_f2(w.abs() * 100 / inKg)}٪)' : ''}', 'b']);
  }
  if (op == 'crack' && sum('kernel') > 0) {
    final double? declared = d['crack_loss_gram'] == null ? null : ReturnsHelp.d(d['crack_loss_gram']);
    final double? g0 = d['input_gram'] == null ? (d['sent_gram_pct'] == null ? null : ReturnsHelp.d(d['sent_gram_pct'])) : ReturnsHelp.d(d['input_gram']);
    final WsCrackResult r = wsCrackResult(inKg: inKg, gram: g0, kernelKg: sum('kernel'), lineLoss: declared, uncrackedKg: sum('uncracked'), outKg: outKg);
    x.addAll(<List<String>>[
      <String>['مغز / پوست / نشکن', '${_kg(sum('kernel'))} / ${_kg(sum('hull'))} / ${_kg(sum('uncracked'))} کیلو'],
      <String>['گرم ارسالی (اولیه)', r.initGram == null ? '—' : _f2(r.initGram!)],
      <String>['گرم دریافتی', r.recvGram == null ? '—' : _f2(r.recvGram!)],
      <String>['پرت اعلام‌شده (گرم)', declared == null ? '—' : _f2(declared)],
      <String>['پرت واقعی (افت گرم)', r.lossGram == null ? '—' : _f2(r.lossGram!), 'b'],
      if (r.gramVsLine != null)
        <String>['اختلاف پرت واقعی با اعلامی', '${r.gramVsLine! > 0 ? '+' : ''}${_f2(r.gramVsLine!)} گرم (${r.gramVsLine! > 0 ? 'بیشتر' : 'کمتر'} از اعلامی)', 'b'],
      if (r.expectedLossKg != null) <String>['وزن پرتی طبق اعلامی', '${_kg(r.expectedLossKg)} کیلو'],
      if (r.lossKg != null) <String>['وزن پرتی واقعی (مغز)', '${_kg(r.lossKg)} کیلو'],
      if (r.lossPct != null) <String>['درصد پرتی', '${_f2(r.lossPct!)}٪'],
    ]);
  }
  // v91 p4: شکست مجدد نشکن — هر دور: نشکنِ دوباره شکسته‌شده ⇒ مغز/پوست/نشکن همان دور (مغز و پوست بالا = جمع همهٔ دورها، نشکن = نهایی)
  if (op == 'crack' && ReturnsHelp.maps(d['recracks']).isNotEmpty) {
    final List<WsRound> rs = wsRecrackRounds(<String, dynamic>{'recracks': d['recracks'], 'outputs': outs, 'shifts': d['shifts']});
    x.add(<String>['شکست مجدد نشکن (جمع)', '${_kg(rs.fold<double>(0, (double a, WsRound w) => a + w.kg))} کیلو در ${faNum(rs.length - 1, dec: 0)} دور (ورودی یک بار)', 'b']);
    for (final WsRound w in rs) {
      x.add(<String>[
        w.round == 0 ? wsRoundLabel(0) : '${wsRoundLabel(w.round)}: ${_kg(w.kg)} کیلو نشکن',
        'مغز ${_kg(w.kernelKg)} / پوست ${_kg(w.hullKg)} / نشکن ${_kg(w.uncrackedKg)} کیلو${w.shifts > 0 ? ' • ${faNum(w.shifts, dec: 0)} شیفت' : ''}',
      ]);
    }
  }
  if (op == 'abkhandan' && outs.isNotEmpty) {
    final WsMoisture? m = wsMoisture(inKg, outKg);
    if (m != null) {
      x.addAll(<List<String>>[
        <String>['وزن ارسالی / دریافتی', '${_kg(inKg)} / ${_kg(outKg)} کیلو'],
        <String>[m.shortage ? 'کم‌بود وزن' : 'وزن اضافه‌شده', '${_kg(m.absKg)} کیلو', 'b'],
        <String>['درصد رطوبت', '${m.pct > 0 ? '+' : (m.pct < 0 ? '−' : '')}${_f2(m.pct.abs())}٪', 'b'],
        // v87: گرم ورودی و خروجی + گرم برآوردی
        if (ai['gram'] != null) <String>['گرم ورودی', _f2(ai['gram']!)],
        if (ao['gram'] != null) <String>['گرم خروجی (ثبت‌شده؛ مبنای اصلی)', _f2(ao['gram']!), 'b'],
        if (ai['gram'] != null && ao['gram'] != null) <String>['اختلاف گرم (خروجی − ورودی)', _f2(ao['gram']! - ai['gram']!)],
        if (wsAbEstimatedGram(ai['gram'], m) != null) <String>['گرم برآوردی (ورودی ± درصد وزن)', _f2(wsAbEstimatedGram(ai['gram'], m)!)],
      ]);
    }
  }
  x.addAll(wsShiftReportRows(ReturnsHelp.maps(d['shifts'])));
  return x;
}

/// v86: گزارش PDF پایان فرایند سفارش برون‌سپاری/امانی: تاریخ شروع و پایان، پستهٔ ورودی و خروجی، میانگین‌ها، پرت اعلامی و واقعی، رطوبت، شیفت‌ها.
Future<void> procPrintReport(BuildContext context, Map<String, dynamic> d, {bool money = false}) async {
  final bool rec = d['direction'] == kProcReceivedDir;
  final String op = '${d['op_type'] ?? ''}';
  final List<Map<String, dynamic>> ins = ReturnsHelp.maps(d['inputs']), outs = ReturnsHelp.maps(d['outputs']);
  final String end = '${d['receive_date'] ?? ''}';
  final File file = await PdfService.buildTableReport(
    title: '${'${d['receive_date'] ?? ''}'.isEmpty ? 'گزارش فرایند' : 'گزارش پایان فرایند'} — ${rec ? 'فراوری امانی' : 'برون‌سپاری'} ${kWsOpLabels[op] ?? ''}'
        '${'${d['prod_kind'] ?? ''}'.isEmpty ? '' : ' (${d['prod_kind']})'}',
    subtitle: '${rec ? 'مشتری' : 'فراوری‌کننده'}: ${d['party'] ?? ''}  •  شروع ${jalaliDate('${d['date'] ?? ''}')}  •  ${end.isEmpty ? 'در جریان' : 'پایان ${jalaliDate(end)}'}',
    kv: <List<String>>[
      if ('${d['crack_line_name'] ?? ''}'.isNotEmpty) <String>['خط شکست', '${d['crack_line_name']}'],
      if ('${d['ext_party'] ?? ''}'.isNotEmpty) <String>['فراوری‌کنندهٔ بیرونی', '${d['ext_party']}'],
      <String>['وزن ورودی / خروجی', '${_kg(d['input_kg'])} / ${_kg(outs.fold<double>(0, (double s, Map<String, dynamic> r) => s + ReturnsHelp.d(r['kg'])))} کیلو', 'b'],
      ...procReportRows(d),
      if (money) <String>[rec ? 'مطالبه از مشتری' : 'کرایه', Fmt.money(ReturnsHelp.d(rec ? d['charge_amount'] : d['fee_amount']), label: false)],
      if ('${d['note'] ?? ''}'.isNotEmpty) <String>['یادداشت', '${d['note']}'],
    ],
    headers: const <String>['ردیف', 'شرح', 'لات', 'وزن (کیلو)', 'عدل کوچک/بزرگ', 'انس / گرم'],
    rows: <List<String>>[
      for (final Map<String, dynamic> r in ins)
        <String>['ورودی', '${r['type_name'] ?? ''}', '${r['code'] ?? ''}', _kg(r['kg']), '${faNum(ReturnsHelp.d(r['small_sacks']), dec: 0)}/${faNum(ReturnsHelp.d(r['large_sacks']), dec: 0)}',
          '${r['ounce'] == null ? '—' : faNum(ReturnsHelp.d(r['ounce']), dec: 2)} / ${r['gram'] == null ? '—' : _f2(ReturnsHelp.d(r['gram']))}'],
      for (final Map<String, dynamic> r in outs)
        <String>['خروجی', procOutTitle(r) + ('${r['lot_name'] ?? ''}'.isEmpty ? '' : ' (${r['lot_name']})'), '${r['code'] ?? ''}', _kg(r['kg']),
          '${faNum(ReturnsHelp.d(r['small_sacks']), dec: 0)}/${faNum(ReturnsHelp.d(r['large_sacks']), dec: 0)}',
          r['attrs'] is Map ? '${(r['attrs'] as Map)['ounce'] == null ? '—' : faNum(ReturnsHelp.d((r['attrs'] as Map)['ounce']), dec: 2)} / ${(r['attrs'] as Map)['gram'] == null ? '—' : _f2(ReturnsHelp.d((r['attrs'] as Map)['gram']))}' : '—'],
    ],
    filePrefix: 'processing_report',
    signatures: <String>[rec ? 'مسئول فراوری' : 'مسئول برون‌سپاری', 'انباردار'],
  );
  if (!context.mounted) return;
  await PdfOutput.show(context, file);
}

/// پرسش «گزارش PDF پایان فرایند؟» بعد از پایان (دریافت / بستن / ثبت کوت).
Future<bool> askEndReport(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (BuildContext c) => AlertDialog(
        title: const Text('فرایند تمام شد'),
        content: const Text('گزارش PDF پایان فرایند (پستهٔ ورودی و خروجی و میانگین‌ها) ساخته شود؟'),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('بعداً')),
          FilledButton.icon(onPressed: () => Navigator.pop(c, true), icon: const Icon(Icons.picture_as_pdf_outlined), label: const Text('گزارش PDF')),
        ],
      ),
    ) ??
    false;
