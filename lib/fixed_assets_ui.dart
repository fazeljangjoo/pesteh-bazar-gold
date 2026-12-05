import 'dart:io';

import 'package:flutter/material.dart';

import 'entity_store.dart' show EntityStore;
import 'excel_io.dart';
import 'fixed_asset_calc.dart';
import 'fmt.dart' show Fmt, MoneyField;
import 'party_field.dart';
import 'pdf_output.dart';
import 'pdf_service.dart';
import 'perms.dart';
import 'utils.dart';
import 'warehouse_ui.dart' show StockApi, StockApiException;
import 'widgets.dart' show snack, pickDate, DocDateField;

/// v108 — اموال غیرنقدی (ملک، خودرو، تجهیزات): دفتر اموال، برنامهٔ استهلاک، «محاسبهٔ استهلاک دوره»، فروش/کنارگذاری، گزارش ارزش دفتری.
/// آنلاین (fixed_assets.* روی سرور، طلایی). مبالغ سرور ریال‌اند ⇒ نمایش با `from: 'rial'` و ورود از واحد نمایش به ریال.
/// دسترسی: مشاهده accounting.view، ثبت accounting.post؛ مبالغ فقط با «نمایش مبالغ» بخش مالی (سرور هم برای بقیه مبلغی نمی‌فرستد).

bool faCanView() => StaffPerms.I.can('accounting.view');
bool faCanMoney() => StaffPerms.I.canPriceIn('finance');
bool faCanPost() => StaffPerms.I.can('accounting.post');

String faMoney(num rial) => Fmt.money(rial, label: false, from: 'rial');
String faMoneyL(num rial) => Fmt.money(rial, from: 'rial');
String _iso(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
String _jd(DateTime? d) => d == null ? '-' : jalaliDateFromDt(d);
List<Map<String, dynamic>> _maps(dynamic v) => v is List ? <Map<String, dynamic>>[for (final dynamic e in v) if (e is Map) Map<String, dynamic>.from(e)] : <Map<String, dynamic>>[];
int _int(Object? v) => v is num ? v.round() : (num.tryParse('${v ?? ''}')?.round() ?? 0);

/// Display text of a rial amount for a money field.
String _rialText(int? r) => r == null ? '' : Fmt.liveGroup(Fmt.toDisplay(r, from: 'rial').toString());

/// Typed amount (display unit) → rial; unchanged text keeps the original rial (no rounding shift on re-save).
int? _textRial(TextEditingController c, int? orig) {
  if (orig != null && c.text == _rialText(orig)) return orig;
  return Fmt.parseMoney(c.text, from: 'rial');
}

Future<List<Map<String, dynamic>>> _treasury(String entity) async {
  try {
    return await EntityStore.I.list(entity);
  } catch (_) {
    return <Map<String, dynamic>>[];
  }
}

Widget _kv(String k, String v, {bool bold = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(children: <Widget>[
        Expanded(child: Text(k, style: const TextStyle(color: Colors.black54))),
        Flexible(child: Text(v, textAlign: TextAlign.left, style: TextStyle(fontWeight: bold ? FontWeight.bold : FontWeight.normal))),
      ]),
    );

/* ============================ list ============================ */

class FixedAssetsScreen extends StatefulWidget {
  const FixedAssetsScreen({super.key});

  @override
  State<FixedAssetsScreen> createState() => _FixedAssetsScreenState();
}

class _FixedAssetsScreenState extends State<FixedAssetsScreen> {
  List<FixedAsset> _items = <FixedAsset>[];
  Map<String, dynamic> _totals = <String, dynamic>{};
  bool _money = false;
  String _filter = 'active';
  bool _loading = true;
  String? _error;

  bool get _canWrite => faCanPost() && _money;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final Map<String, dynamic> r = await StockApi.call('fixed_assets.list', <String, dynamic>{'status': _filter});
      if (!mounted) return;
      setState(() {
        _items = _maps(r['items']).map(FixedAsset.new).toList();
        _totals = Map<String, dynamic>.from(r['totals'] as Map? ?? <String, dynamic>{});
        _money = r['can_money'] == true;
        _loading = false;
      });
    } on StockApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  Future<void> _open(Widget page) async {
    final bool? changed = await Navigator.of(context).push<bool>(MaterialPageRoute<bool>(builder: (_) => page));
    if (changed == true) _load();
  }

  String get _subtitle => '${_filter == 'active' ? 'دارایی‌های در استفاده' : (_filter == 'disposed' ? 'فروخته/کنارگذاشته' : 'همه')} · تا ${jalaliDateFromDt(DateTime.now())}'
      '${_money ? ' · مبالغ به ${Fmt.unitLabel()}' : ''}';

  Future<void> _pdf() async {
    final File f = await PdfService.buildTableReport(
      title: 'دفتر اموال و ارزش دفتری',
      subtitle: _subtitle,
      headers: FaReportTable.headers(Fmt.unitLabel(), withMoney: _money),
      rows: FaReportTable.rows(_items, faMoney, withMoney: _money),
      filePrefix: 'fixed_assets',
      pageNumbers: true,
    );
    if (!mounted) return;
    await PdfOutput.show(context, f);
  }

  Future<void> _excel() async {
    final File f = await ExcelIo.exportTable(
      columns: FaReportTable.headers(Fmt.unitLabel(), withMoney: _money),
      rows: FaReportTable.rows(_items, faMoney, withMoney: _money),
      sheetName: 'اموال',
      filePrefix: 'fixed_assets',
    );
    if (!mounted) return;
    await ExcelIo.saveOrShare(context, f);
  }

  Widget _summary() {
    if (!_money || _totals.isEmpty) return const SizedBox.shrink();
    final int due = _int(_totals['due_rial']);
    return Card(
      margin: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(children: <Widget>[
          _kv('جمع بهای تمام‌شده (در استفاده)', faMoneyL(_int(_totals['cost_rial']))),
          _kv('استهلاک انباشتهٔ ثبت‌شده', faMoneyL(_int(_totals['booked_dep_rial']))),
          _kv('ارزش دفتری', faMoneyL(_int(_totals['book_value_rial'])), bold: true),
          if (due > 0)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(children: <Widget>[
                const Icon(Icons.info_outline, size: 18, color: Colors.orange),
                const SizedBox(width: 6),
                Expanded(child: Text('استهلاک ثبت‌نشده تا امروز: ${faMoneyL(due)}', style: const TextStyle(color: Colors.orange))),
              ]),
            ),
        ]),
      ),
    );
  }

  Widget _tile(FixedAsset a) {
    final String sub = <String>[
      faCategoryFa(a.category),
      if (a.tagNo.isNotEmpty) a.tagNo,
      'خرید ${_jd(a.purchaseDate)}',
      if (!a.active) faStatusFa(a.status),
    ].join(' · ');
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: ListTile(
        leading: Icon(a.category == 'vehicle' ? Icons.local_shipping_outlined : (a.category == 'building' ? Icons.apartment_outlined : Icons.precision_manufacturing_outlined),
            color: a.active ? null : Colors.grey),
        title: Text(a.name),
        subtitle: Text(sub, style: const TextStyle(fontSize: 12)),
        trailing: a.hasMoney && a.active
            ? Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: <Widget>[
                Text(faMoney(a.bookValue), style: const TextStyle(fontWeight: FontWeight.bold)),
                const Text('ارزش دفتری', style: TextStyle(fontSize: 10, color: Colors.black54)),
              ])
            : null,
        onTap: () => _open(FixedAssetDetailScreen(id: a.id)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('اموال غیرنقدی'),
          actions: <Widget>[
            if (_canWrite)
              IconButton(
                tooltip: 'محاسبهٔ استهلاک دوره',
                icon: const Icon(Icons.calculate_outlined),
                onPressed: () => _open(const FaDepreciateScreen()),
              ),
            IconButton(tooltip: 'اجراهای استهلاک', icon: const Icon(Icons.history), onPressed: () => _open(FaRunsScreen(canDelete: _canWrite))),
            IconButton(tooltip: 'گزارش PDF', icon: const Icon(Icons.picture_as_pdf_outlined), onPressed: _loading || _items.isEmpty ? null : _pdf),
            IconButton(tooltip: 'خروجی اکسل', icon: const Icon(Icons.table_chart_outlined), onPressed: _loading || _items.isEmpty ? null : _excel),
          ],
        ),
        floatingActionButton: _canWrite
            ? FloatingActionButton.extended(onPressed: () => _open(const FixedAssetFormScreen()), icon: const Icon(Icons.add), label: const Text('دارایی تازه'))
            : null,
        body: Column(children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
            child: SegmentedButton<String>(
              segments: const <ButtonSegment<String>>[
                ButtonSegment<String>(value: 'active', label: Text('در استفاده')),
                ButtonSegment<String>(value: 'disposed', label: Text('فروخته/کنارگذاشته')),
                ButtonSegment<String>(value: '', label: Text('همه')),
              ],
              selected: <String>{_filter},
              onSelectionChanged: (Set<String> s) {
                setState(() => _filter = s.first);
                _load();
              },
            ),
          ),
          if (!_loading && _error == null) _summary(),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Center(child: Padding(padding: const EdgeInsets.all(16), child: Text(_error!, textAlign: TextAlign.center)))
                    : _items.isEmpty
                        ? const Center(child: Text('دارایی‌ای ثبت نشده است'))
                        : RefreshIndicator(
                            onRefresh: _load,
                            child: ListView(padding: const EdgeInsets.only(bottom: 80), children: _items.map(_tile).toList()),
                          ),
          ),
        ]),
      ),
    );
  }
}

/* ============================ detail ============================ */

class FixedAssetDetailScreen extends StatefulWidget {
  final int id;
  const FixedAssetDetailScreen({super.key, required this.id});

  @override
  State<FixedAssetDetailScreen> createState() => _FixedAssetDetailScreenState();
}

class _FixedAssetDetailScreenState extends State<FixedAssetDetailScreen> {
  FixedAsset? _a;
  List<Map<String, dynamic>> _lines = <Map<String, dynamic>>[];
  Map<String, dynamic> _vouchers = <String, dynamic>{};
  bool _money = false;
  bool _loading = true;
  bool _changed = false;
  String? _error;

  bool get _canWrite => faCanPost() && _money;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _apply(Map<String, dynamic> r) {
    _a = FixedAsset(Map<String, dynamic>.from(r['item'] as Map? ?? <String, dynamic>{}));
    _lines = _maps(r['lines']);
    _vouchers = Map<String, dynamic>.from(r['vouchers'] as Map? ?? <String, dynamic>{});
    _money = r['can_money'] == true;
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final Map<String, dynamic> r = await StockApi.call('fixed_assets.get', <String, dynamic>{'id': widget.id});
      if (!mounted) return;
      setState(() {
        _apply(r);
        _loading = false;
      });
    } on StockApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  Future<void> _call(String action, Map<String, dynamic> p, String done) async {
    try {
      final Map<String, dynamic> r = await StockApi.call(action, p);
      if (!mounted) return;
      _changed = true;
      if (r['item'] is Map) {
        setState(() => _apply(r));
      } else {
        await _load();
      }
      if (mounted) snack(context, done);
    } on StockApiException catch (e) {
      if (mounted) snack(context, e.message);
    }
  }

  Future<bool> _confirm(String title, String body) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext c) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(title: Text(title), content: Text(body), actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('انصراف')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('تأیید')),
        ]),
      ),
    );
    return ok == true;
  }

  Future<void> _delete() async {
    if (!await _confirm('حذف دارایی', 'دارایی «${_a!.name}» و سند خرید آن حذف شود؟')) return;
    try {
      await StockApi.call('fixed_assets.delete', <String, dynamic>{'id': widget.id});
      if (mounted) Navigator.of(context).pop(true);
    } on StockApiException catch (e) {
      if (mounted) snack(context, e.message);
    }
  }

  Future<void> _edit() async {
    final bool? ok = await Navigator.of(context).push<bool>(MaterialPageRoute<bool>(builder: (_) => FixedAssetFormScreen(asset: _a)));
    if (ok == true) {
      _changed = true;
      _load();
    }
  }

  Future<void> _dispose() async {
    final Map<String, dynamic>? p = await Navigator.of(context).push<Map<String, dynamic>>(MaterialPageRoute<Map<String, dynamic>>(builder: (_) => FaDisposeScreen(asset: _a!)));
    if (p == null) return;
    await _call('fixed_assets.dispose', p, 'فروش/کنارگذاری ثبت شد');
  }

  Future<void> _undispose() async {
    if (!await _confirm('برگشت فروش', 'سند فروش و استهلاک تا تاریخ فروش حذف شود و دارایی دوباره «در استفاده» شود؟')) return;
    await _call('fixed_assets.undispose', <String, dynamic>{'id': widget.id}, 'دارایی به حالت «در استفاده» برگشت');
  }

  String get _unit => Fmt.unitLabel();

  Future<void> _pdf() async {
    final FixedAsset a = _a!;
    final File f = await PdfService.buildTableReport(
      title: 'برنامهٔ استهلاک: ${a.name}',
      subtitle: '${faCategoryFa(a.category)} · روش خط مستقیم · عمر مفید ${faLifeFa(a.lifeMonths)} · مبالغ به $_unit',
      kv: <List<String>>[
        <String>['بهای تمام‌شده', faMoneyL(a.cost)],
        <String>['ارزش اسقاط', faMoneyL(a.salvage)],
        <String>['شروع استهلاک', _jd(a.depStart)],
        <String>['استهلاک انباشتهٔ ثبت‌شده', faMoneyL(a.bookedDep)],
        <String>['ارزش دفتری فعلی', a.active ? faMoneyL(a.bookValue) : faStatusFa(a.status), 'b'],
      ],
      headers: FaScheduleTable.headers(_unit),
      rows: FaScheduleTable.rows(a.schedule(), faMoney),
      filePrefix: 'fa_schedule',
    );
    if (!mounted) return;
    await PdfOutput.show(context, f);
  }

  Future<void> _excel() async {
    final File f = await ExcelIo.exportTable(columns: FaScheduleTable.headers(_unit), rows: FaScheduleTable.rows(_a!.schedule(), faMoney), sheetName: 'برنامه استهلاک', filePrefix: 'fa_schedule');
    if (!mounted) return;
    await ExcelIo.saveOrShare(context, f);
  }

  Widget _info(FixedAsset a) {
    final Map<String, dynamic>? disp = a.raw['disposal'] is Map ? Map<String, dynamic>.from(a.raw['disposal'] as Map) : null;
    return Card(
      margin: const EdgeInsets.all(8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(children: <Widget>[
          _kv('دسته', faCategoryFa(a.category)),
          if (a.tagNo.isNotEmpty) _kv('شماره اموال / پلاک', a.tagNo),
          if ('${a.raw['account_code'] ?? ''}'.isNotEmpty) _kv('کد حساب', '${a.raw['account_code']}'),
          _kv('تاریخ خرید', _jd(a.purchaseDate)),
          _kv('پرداخت', kFaPayerFa['${a.raw['payer']}'] ?? '${a.raw['payer'] ?? ''}'),
          if ('${a.raw['party'] ?? ''}'.isNotEmpty) _kv('فروشنده', '${a.raw['party']}'),
          _kv('عمر مفید', faLifeFa(a.lifeMonths)),
          _kv('شروع استهلاک', _jd(a.depStart)),
          _kv('وضعیت', faStatusFa(a.status), bold: true),
          if (a.hasMoney) ...<Widget>[
            const Divider(),
            _kv('بهای تمام‌شده', faMoneyL(a.cost)),
            if (a.salvage > 0) _kv('ارزش اسقاط', faMoneyL(a.salvage)),
            if (a.lifeMonths > 0) _kv('استهلاک ماهانه', faMoneyL(a.monthly)),
            if (a.priorDep > 0) _kv('استهلاک انباشتهٔ قبل از ثبت', faMoneyL(a.priorDep)),
            _kv('استهلاک انباشتهٔ ثبت‌شده', faMoneyL(a.bookedDep)),
            if (a.active) _kv('ارزش دفتری', faMoneyL(a.bookValue), bold: true),
            if (a.active && a.due > 0) _kv('استهلاک ثبت‌نشده تا امروز', faMoneyL(a.due)),
          ],
          if (!a.active) ...<Widget>[
            const Divider(),
            _kv(a.status == 'sold' ? 'تاریخ فروش' : 'تاریخ کنارگذاری', _jd(a.disposalDate)),
            if (a.hasMoney && a.status == 'sold') _kv('مبلغ فروش', faMoneyL(a.disposalAmount)),
            if ('${a.raw['disposal_party'] ?? ''}'.isNotEmpty) _kv('خریدار', '${a.raw['disposal_party']}'),
            if (disp != null && disp.containsKey('book_value_rial')) ...<Widget>[
              _kv('ارزش دفتری در تاریخ فروش', faMoneyL(_int(disp['book_value_rial']))),
              if (_int(disp['gain_rial']) > 0) _kv('سود فروش', faMoneyL(_int(disp['gain_rial'])), bold: true),
              if (_int(disp['loss_rial']) > 0) _kv('زیان فروش', faMoneyL(_int(disp['loss_rial'])), bold: true),
            ],
          ],
          if (_vouchers.isNotEmpty) ...<Widget>[
            const Divider(),
            for (final MapEntry<String, dynamic> e in _vouchers.entries)
              _kv(e.key == 'fa_buy' ? 'سند خرید' : 'سند فروش', 'شمارهٔ ${toFaDigits('${(e.value as Map)['number'] ?? (e.value as Map)['id']}')}'),
          ],
          if ('${a.raw['note'] ?? ''}'.isNotEmpty) _kv('توضیح', '${a.raw['note']}'),
        ]),
      ),
    );
  }

  Widget _schedule(FixedAsset a) {
    final List<FaScheduleRow> s = a.schedule();
    if (!a.hasMoney || s.isEmpty) return const SizedBox.shrink();
    final int nowJy = gregorianToJalali(DateTime.now().year, DateTime.now().month, DateTime.now().day)[0];
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
          const Text('برنامهٔ استهلاک و ارزش دفتری (خط مستقیم)', style: TextStyle(fontWeight: FontWeight.bold)),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              columnSpacing: 18,
              columns: <DataColumn>[for (final String h in FaScheduleTable.headers(_unit)) DataColumn(label: Text(h, style: const TextStyle(fontSize: 12)))],
              rows: <DataRow>[
                for (int i = 0; i < s.length; i++)
                  DataRow(
                    color: s[i].jy == nowJy ? WidgetStatePropertyAll<Color>(Colors.amber.withValues(alpha: 0.18)) : null,
                    cells: <DataCell>[for (final String c in FaScheduleTable.rows(<FaScheduleRow>[s[i]], faMoney).single) DataCell(Text(c))],
                  ),
              ],
            ),
          ),
        ]),
      ),
    );
  }

  Widget _history() {
    if (_lines.isEmpty) return const SizedBox.shrink();
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Column(children: <Widget>[
        const ListTile(dense: true, title: Text('استهلاک‌های ثبت‌شده', style: TextStyle(fontWeight: FontWeight.bold))),
        for (final Map<String, dynamic> l in _lines)
          ListTile(
            dense: true,
            title: Text('تا ${jalaliDate('${l['run_date']}')} · ${kFaPeriodFa['${l['period']}'] ?? ''}'),
            trailing: l.containsKey('amount_rial') ? Text(faMoney(_int(l['amount_rial']))) : null,
          ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final FixedAsset? a = _a;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (bool did, Object? r) {
        if (!did) Navigator.of(context).pop(_changed);
      },
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          appBar: AppBar(
            title: Text(a?.name ?? 'دارایی'),
            actions: <Widget>[
              if (a != null && a.hasMoney && a.lifeMonths > 0) ...<Widget>[
                IconButton(tooltip: 'PDF برنامهٔ استهلاک', icon: const Icon(Icons.picture_as_pdf_outlined), onPressed: _pdf),
                IconButton(tooltip: 'اکسل برنامهٔ استهلاک', icon: const Icon(Icons.table_chart_outlined), onPressed: _excel),
              ],
              if (a != null && faCanPost())
                PopupMenuButton<String>(
                  onSelected: (String v) {
                    if (v == 'edit') _edit();
                    if (v == 'delete') _delete();
                    if (v == 'dispose') _dispose();
                    if (v == 'undispose') _undispose();
                  },
                  itemBuilder: (_) => <PopupMenuEntry<String>>[
                    const PopupMenuItem<String>(value: 'edit', child: Text('ویرایش')),
                    if (_canWrite && a.active) const PopupMenuItem<String>(value: 'dispose', child: Text('فروش / کنارگذاری')),
                    if (_canWrite && !a.active) const PopupMenuItem<String>(value: 'undispose', child: Text('برگشت فروش')),
                    if (_canWrite && a.active && _lines.isEmpty) const PopupMenuItem<String>(value: 'delete', child: Text('حذف')),
                  ],
                ),
            ],
          ),
          body: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null || a == null
                  ? Center(child: Text(_error ?? 'دارایی یافت نشد'))
                  : RefreshIndicator(onRefresh: _load, child: ListView(children: <Widget>[_info(a), _schedule(a), _history(), const SizedBox(height: 24)])),
        ),
      ),
    );
  }
}

/* ============================ form ============================ */

class FixedAssetFormScreen extends StatefulWidget {
  final FixedAsset? asset;
  const FixedAssetFormScreen({super.key, this.asset});

  @override
  State<FixedAssetFormScreen> createState() => _FixedAssetFormScreenState();
}

class _FixedAssetFormScreenState extends State<FixedAssetFormScreen> {
  final GlobalKey<FormState> _form = GlobalKey<FormState>();
  late final FixedAsset? _a = widget.asset;
  late final TextEditingController _name = TextEditingController(text: _a?.name ?? '');
  late final TextEditingController _tag = TextEditingController(text: _a?.tagNo ?? '');
  late final TextEditingController _acc = TextEditingController(text: '${_a?.raw['account_code'] ?? ''}');
  late final TextEditingController _note = TextEditingController(text: '${_a?.raw['note'] ?? ''}');
  late final TextEditingController _party = TextEditingController(text: '${_a?.raw['party'] ?? ''}');
  late final TextEditingController _cost = TextEditingController(text: _a == null || !_a!.hasMoney ? '' : _rialText(_a!.cost));
  late final TextEditingController _salvage = TextEditingController(text: _a == null || !_a!.hasMoney || _a!.salvage == 0 ? '' : _rialText(_a!.salvage));
  late final TextEditingController _prior = TextEditingController(text: _a == null || !_a!.hasMoney || _a!.priorDep == 0 ? '' : _rialText(_a!.priorDep));
  late final TextEditingController _life = TextEditingController(
      text: _a == null ? '' : (_a!.lifeMonths % 12 == 0 ? '${_a!.lifeMonths ~/ 12}' : '${_a!.lifeMonths}'));
  late bool _lifeYears = _a == null || _a!.lifeMonths % 12 == 0;
  late String _cat = _a?.category ?? 'equipment';
  late String _payer = '${_a?.raw['payer'] ?? 'cash'}';
  late String? _cash = _a?.raw['cash_box'] as String?;
  late String? _bank = _a?.raw['bank_account'] as String?;
  late DateTime _date = _a?.purchaseDate ?? DateTime.now();
  late bool _otherStart = _a != null && _a!.depStart != null && _a!.purchaseDate != null && _iso(_a!.depStart!) != _iso(_a!.purchaseDate!);
  late DateTime _start = _a?.depStart ?? DateTime.now();
  List<Map<String, dynamic>> _cashes = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> _banks = <Map<String, dynamic>>[];
  bool _saving = false;

  bool get _money => faCanMoney() && (_a == null || _a!.hasMoney);
  bool get _locked => _a != null && !_a!.active;

  @override
  void initState() {
    super.initState();
    _treasury('cash_boxes').then((List<Map<String, dynamic>> l) => mounted ? setState(() => _cashes = l) : null);
    _treasury('bank_accounts').then((List<Map<String, dynamic>> l) => mounted ? setState(() => _banks = l) : null);
  }

  @override
  void dispose() {
    for (final TextEditingController c in <TextEditingController>[_name, _tag, _acc, _note, _party, _cost, _salvage, _prior, _life]) {
      c.dispose();
    }
    super.dispose();
  }

  int get _lifeMonths {
    final int n = int.tryParse(toEnDigits(_life.text.trim())) ?? 0;
    return _lifeYears ? n * 12 : n;
  }

  Future<void> _save() async {
    if (!(_form.currentState?.validate() ?? false)) return;
    final Map<String, dynamic> p = <String, dynamic>{
      if (_a != null) 'id': _a!.id,
      if (_a == null) 'uid': _newUid(),
      'name': _name.text.trim(),
      'tag_no': _tag.text.trim(),
      'note': _note.text.trim(),
    };
    if (!_locked) {
      p['category'] = _cat;
      p['account_code'] = toEnDigits(_acc.text.trim());
    }
    if (_money && !_locked) {
      p.addAll(<String, dynamic>{
        'purchase_date': _iso(_date),
        'cost_rial': _textRial(_cost, _a?.cost),
        'salvage_rial': _textRial(_salvage, _a?.salvage) ?? 0,
        'prior_dep_rial': _textRial(_prior, _a?.priorDep) ?? 0,
        'life_months': _lifeMonths,
        'method': 'straight_line',
        'dep_start': _otherStart ? _iso(_start) : '',
        'payer': _payer,
        'cash_box': _payer == 'cash' ? (_cash ?? '') : '',
        'bank_account': _payer == 'bank' ? (_bank ?? '') : '',
        'party': _party.text.trim(),
      });
    }
    setState(() => _saving = true);
    try {
      await StockApi.call('fixed_assets.save', p);
      if (mounted) Navigator.of(context).pop(true);
    } on StockApiException catch (e) {
      if (mounted) snack(context, e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _newUid() {
    final int t = DateTime.now().microsecondsSinceEpoch;
    final String h = t.toRadixString(16).padLeft(16, '0');
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-4${h.substring(13, 16)}-8${(t % 4096).toRadixString(16).padLeft(3, '0')}-${(t * 7919 % 0xffffffffffff).toRadixString(16).padLeft(12, '0')}';
  }

  Widget _treasuryPicker() {
    if (_payer == 'cash' && _cashes.isNotEmpty) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: DropdownButtonFormField<String>(
          initialValue: _cashes.any((Map<String, dynamic> e) => e['uid'] == _cash) ? _cash : null,
          decoration: const InputDecoration(labelText: 'صندوق', border: OutlineInputBorder()),
          items: <DropdownMenuItem<String>>[for (final Map<String, dynamic> e in _cashes) DropdownMenuItem<String>(value: '${e['uid']}', child: Text('${e['name'] ?? ''}'))],
          onChanged: (String? v) => setState(() => _cash = v),
        ),
      );
    }
    if (_payer == 'bank' && _banks.isNotEmpty) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: DropdownButtonFormField<String>(
          initialValue: _banks.any((Map<String, dynamic> e) => e['uid'] == _bank) ? _bank : null,
          decoration: const InputDecoration(labelText: 'حساب بانکی', border: OutlineInputBorder()),
          items: <DropdownMenuItem<String>>[for (final Map<String, dynamic> e in _banks) DropdownMenuItem<String>(value: '${e['uid']}', child: Text('${e['name'] ?? ''}'))],
          onChanged: (String? v) => setState(() => _bank = v),
        ),
      );
    }
    return const SizedBox.shrink();
  }

  Widget _preview() {
    final int? cost = Fmt.parseMoney(_cost.text, from: 'rial');
    final int salvage = Fmt.parseMoney(_salvage.text, from: 'rial') ?? 0;
    final int life = _lifeMonths;
    if (cost == null || cost <= 0 || life <= 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Text('استهلاک ماهانه: ${faMoneyL(faMonthly(cost, salvage, life))} · سالانه: ${faMoneyL(faSchedAccum(cost, salvage, life, 12 < life ? 12 : life))}',
          style: const TextStyle(color: Colors.black54)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool money = _money && !_locked;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(title: Text(_a == null ? 'دارایی تازه' : 'ویرایش دارایی')),
        body: Form(
          key: _form,
          child: ListView(padding: const EdgeInsets.all(16), children: <Widget>[
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: TextFormField(
                controller: _name,
                decoration: const InputDecoration(labelText: 'نام دارایی (مثلاً وانت نیسان، دستگاه سورتینگ، ساختمان انبار)', border: OutlineInputBorder()),
                validator: (String? v) => (v ?? '').trim().isEmpty ? 'نام را وارد کنید' : null,
              ),
            ),
            if (!_locked)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: DropdownButtonFormField<String>(
                  initialValue: _cat,
                  decoration: const InputDecoration(labelText: 'دسته', border: OutlineInputBorder()),
                  items: <DropdownMenuItem<String>>[for (final MapEntry<String, String> e in kFaCategoryFa.entries) DropdownMenuItem<String>(value: e.key, child: Text(e.value))],
                  onChanged: (String? v) => setState(() => _cat = v ?? 'equipment'),
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: TextFormField(controller: _tag, decoration: const InputDecoration(labelText: 'شماره اموال / پلاک / شماره سند ملک (اختیاری)', border: OutlineInputBorder())),
            ),
            if (!_locked)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: TextFormField(
                  controller: _acc,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                      labelText: 'کد حساب دارایی (اختیاری)', helperText: 'خالی = حساب پیش‌فرض دسته (۱۳۰۱ تا ۱۳۰۴)', border: OutlineInputBorder()),
                ),
              ),
            if (money) ...<Widget>[
              DocDateField(value: _date, label: 'تاریخ خرید', onChanged: (DateTime d) => setState(() => _date = d)),
              const SizedBox(height: 12),
              MoneyField(controller: _cost, label: 'بهای تمام‌شده (خرید + هزینه‌های نصب و انتقال)', required: true, onChanged: () => setState(() {})),
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: DropdownButtonFormField<String>(
                  initialValue: _payer,
                  decoration: const InputDecoration(labelText: 'پرداخت از', border: OutlineInputBorder()),
                  items: <DropdownMenuItem<String>>[for (final MapEntry<String, String> e in kFaPayerFa.entries) DropdownMenuItem<String>(value: e.key, child: Text(e.value))],
                  onChanged: (String? v) => setState(() => _payer = v ?? 'cash'),
                ),
              ),
              if (_payer == 'none')
                const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: Text('برای دارایی‌ای که قبلاً با سند دستی یا مانده افتتاحیه در دفاتر آمده است: سند خرید زده نمی‌شود، فقط استهلاک و فروش آن ثبت می‌شود.',
                      style: TextStyle(fontSize: 12, color: Colors.black54)),
                ),
              _treasuryPicker(),
              PartyField(controller: _party, label: _payer == 'credit' ? 'فروشنده (طرف‌حساب) *' : 'فروشنده (اختیاری)'),
              Row(children: <Widget>[
                Expanded(
                  child: TextFormField(
                    controller: _life,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'عمر مفید (۰ = مستهلک نمی‌شود، مثل زمین)', border: OutlineInputBorder()),
                    validator: (String? v) => int.tryParse(toEnDigits((v ?? '').trim())) == null ? 'عمر مفید را وارد کنید' : null,
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(width: 8),
                SegmentedButton<bool>(
                  segments: const <ButtonSegment<bool>>[ButtonSegment<bool>(value: true, label: Text('سال')), ButtonSegment<bool>(value: false, label: Text('ماه'))],
                  selected: <bool>{_lifeYears},
                  onSelectionChanged: (Set<bool> s) => setState(() => _lifeYears = s.first),
                ),
              ]),
              const SizedBox(height: 12),
              MoneyField(controller: _salvage, label: 'ارزش اسقاط (اختیاری)', onChanged: () => setState(() {})),
              _preview(),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('شروع استهلاک از تاریخ دیگر (تاریخ بهره‌برداری)'),
                value: _otherStart,
                onChanged: (bool v) => setState(() => _otherStart = v),
              ),
              if (_otherStart) ...<Widget>[DocDateField(value: _start, label: 'شروع استهلاک', onChanged: (DateTime d) => setState(() => _start = d)), const SizedBox(height: 12)],
              MoneyField(controller: _prior, label: 'استهلاک انباشتهٔ قبل از ثبت در برنامه (اختیاری)'),
            ] else if (_a != null && !_locked)
              const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: Text('مبالغ، تاریخ‌ها و عمر مفید فقط با دسترسی «نمایش مبالغ مالی» دیده و ویرایش می‌شوند.', style: TextStyle(color: Colors.black54)),
              ),
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: TextFormField(controller: _note, maxLines: 2, decoration: const InputDecoration(labelText: 'توضیح', border: OutlineInputBorder())),
            ),
            FilledButton.icon(onPressed: _saving ? null : _save, icon: const Icon(Icons.save_outlined), label: Text(_saving ? 'در حال ثبت…' : 'ثبت')),
          ]),
        ),
      ),
    );
  }
}

/* ============================ disposal ============================ */

/// Returns the `fixed_assets.dispose` payload (or null).
class FaDisposeScreen extends StatefulWidget {
  final FixedAsset asset;
  const FaDisposeScreen({super.key, required this.asset});

  @override
  State<FaDisposeScreen> createState() => _FaDisposeScreenState();
}

class _FaDisposeScreenState extends State<FaDisposeScreen> {
  final TextEditingController _amount = TextEditingController();
  final TextEditingController _party = TextEditingController();
  String _kind = 'sold';
  String _payer = 'bank';
  String? _cash, _bank;
  DateTime _date = DateTime.now();
  List<Map<String, dynamic>> _cashes = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> _banks = <Map<String, dynamic>>[];

  @override
  void initState() {
    super.initState();
    _treasury('cash_boxes').then((List<Map<String, dynamic>> l) => mounted ? setState(() => _cashes = l) : null);
    _treasury('bank_accounts').then((List<Map<String, dynamic>> l) => mounted ? setState(() => _banks = l) : null);
  }

  @override
  void dispose() {
    _amount.dispose();
    _party.dispose();
    super.dispose();
  }

  void _submit() {
    final int amt = Fmt.parseMoney(_amount.text, from: 'rial') ?? 0;
    if (_kind == 'sold' && amt <= 0) {
      snack(context, 'مبلغ فروش را وارد کنید');
      return;
    }
    if (_kind == 'sold' && _payer == 'credit' && _party.text.trim().isEmpty) {
      snack(context, 'برای فروش نسیه، خریدار را وارد کنید');
      return;
    }
    Navigator.of(context).pop(<String, dynamic>{
      'id': widget.asset.id,
      'kind': _kind,
      'date': _iso(_date),
      'amount_rial': _kind == 'sold' ? amt : 0,
      'payer': _payer,
      'cash_box': _payer == 'cash' ? (_cash ?? '') : '',
      'bank_account': _payer == 'bank' ? (_bank ?? '') : '',
      'party': _party.text.trim(),
    });
  }

  @override
  Widget build(BuildContext context) {
    final FixedAsset a = widget.asset;
    final int? amt = Fmt.parseMoney(_amount.text, from: 'rial');
    final List<int>? res = a.hasMoney && amt != null && _kind == 'sold' ? faDisposalResult(a.cost, a.bookedDep, amt) : null;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(title: Text('فروش / کنارگذاری: ${a.name}')),
        body: ListView(padding: const EdgeInsets.all(16), children: <Widget>[
          SegmentedButton<String>(
            segments: const <ButtonSegment<String>>[ButtonSegment<String>(value: 'sold', label: Text('فروش')), ButtonSegment<String>(value: 'scrapped', label: Text('کنارگذاری / اسقاط'))],
            selected: <String>{_kind},
            onSelectionChanged: (Set<String> s) => setState(() => _kind = s.first),
          ),
          const SizedBox(height: 12),
          DocDateField(value: _date, label: _kind == 'sold' ? 'تاریخ فروش' : 'تاریخ کنارگذاری', onChanged: (DateTime d) => setState(() => _date = d)),
          const SizedBox(height: 12),
          if (_kind == 'sold') ...<Widget>[
            MoneyField(controller: _amount, label: 'مبلغ فروش', required: true, onChanged: () => setState(() {})),
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: DropdownButtonFormField<String>(
                initialValue: _payer,
                decoration: const InputDecoration(labelText: 'دریافت به', border: OutlineInputBorder()),
                items: const <DropdownMenuItem<String>>[
                  DropdownMenuItem<String>(value: 'cash', child: Text('صندوق')),
                  DropdownMenuItem<String>(value: 'bank', child: Text('بانک')),
                  DropdownMenuItem<String>(value: 'credit', child: Text('نسیه (طرف‌حساب)')),
                ],
                onChanged: (String? v) => setState(() => _payer = v ?? 'bank'),
              ),
            ),
            if (_payer == 'cash' && _cashes.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: DropdownButtonFormField<String>(
                  initialValue: _cash,
                  decoration: const InputDecoration(labelText: 'صندوق', border: OutlineInputBorder()),
                  items: <DropdownMenuItem<String>>[for (final Map<String, dynamic> e in _cashes) DropdownMenuItem<String>(value: '${e['uid']}', child: Text('${e['name'] ?? ''}'))],
                  onChanged: (String? v) => setState(() => _cash = v),
                ),
              ),
            if (_payer == 'bank' && _banks.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: DropdownButtonFormField<String>(
                  initialValue: _bank,
                  decoration: const InputDecoration(labelText: 'حساب بانکی', border: OutlineInputBorder()),
                  items: <DropdownMenuItem<String>>[for (final Map<String, dynamic> e in _banks) DropdownMenuItem<String>(value: '${e['uid']}', child: Text('${e['name'] ?? ''}'))],
                  onChanged: (String? v) => setState(() => _bank = v),
                ),
              ),
            PartyField(controller: _party, label: _payer == 'credit' ? 'خریدار (طرف‌حساب) *' : 'خریدار (اختیاری)'),
          ],
          if (a.hasMoney)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(children: <Widget>[
                  _kv('بهای تمام‌شده', faMoneyL(a.cost)),
                  _kv('استهلاک انباشتهٔ ثبت‌شده تا امروز', faMoneyL(a.bookedDep)),
                  if (res != null) ...<Widget>[
                    _kv('ارزش دفتری (تقریبی)', faMoneyL(res[0])),
                    if (res[1] > 0) _kv('سود فروش (تقریبی)', faMoneyL(res[1]), bold: true),
                    if (res[2] > 0) _kv('زیان فروش (تقریبی)', faMoneyL(res[2]), bold: true),
                  ],
                  const SizedBox(height: 6),
                  const Text('استهلاک ماه‌های کامل تا تاریخ فروش پیش از سند فروش خودکار ثبت می‌شود (ماهِ فروش استهلاک ندارد)؛ سود یا زیان نهایی در صفحهٔ دارایی نشان داده می‌شود.',
                      style: TextStyle(fontSize: 12, color: Colors.black54)),
                ]),
              ),
            ),
          const SizedBox(height: 12),
          FilledButton.icon(onPressed: _submit, icon: const Icon(Icons.check), label: const Text('ثبت و صدور سند')),
        ]),
      ),
    );
  }
}

/* ============================ period depreciation ============================ */

class FaDepreciateScreen extends StatefulWidget {
  const FaDepreciateScreen({super.key});

  @override
  State<FaDepreciateScreen> createState() => _FaDepreciateScreenState();
}

class _FaDepreciateScreenState extends State<FaDepreciateScreen> {
  String _period = 'month';
  late DateTime _to = _defaultTo('month');
  Map<String, dynamic>? _preview;
  bool _busy = false;
  String? _error;

  /// End of the last completed Jalali month / year.
  static DateTime _defaultTo(String period) {
    final DateTime now = DateTime.now();
    final List<int> j = gregorianToJalali(now.year, now.month, now.day);
    if (period == 'year') return faJYearEnd(j[0] - 1);
    return jalaliToGregorian(j[0], j[1], 1).subtract(const Duration(days: 1));
  }

  DateTime _snap(DateTime d) => _period == 'year' ? faJYearEnd(gregorianToJalali(d.year, d.month, d.day)[0]) : faJMonthEnd(d);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final Map<String, dynamic> r = await StockApi.call('fixed_assets.depreciate', <String, dynamic>{'to': _iso(_to), 'period': _period, 'preview': true});
      if (!mounted) return;
      setState(() {
        _preview = r;
        _busy = false;
      });
    } on StockApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _busy = false;
      });
    }
  }

  Future<void> _pick() async {
    final DateTime? d = await pickDate(context, initial: _to);
    if (d == null) return;
    setState(() => _to = _snap(d));
    _load();
  }

  Future<void> _run() async {
    setState(() => _busy = true);
    try {
      final Map<String, dynamic> r = await StockApi.call('fixed_assets.depreciate', <String, dynamic>{'to': _iso(_to), 'period': _period});
      if (!mounted) return;
      snack(context, _int(r['run_id']) > 0 ? 'استهلاک دوره ثبت شد: ${faMoneyL(_int(r['total_rial']))}' : 'استهلاکی برای ثبت نبود');
      Navigator.of(context).pop(true);
    } on StockApiException catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      snack(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final List<Map<String, dynamic>> lines = _maps(_preview?['lines']);
    final int total = _int(_preview?['total_rial']);
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(title: const Text('محاسبهٔ استهلاک دوره')),
        body: ListView(padding: const EdgeInsets.all(16), children: <Widget>[
          SegmentedButton<String>(
            segments: const <ButtonSegment<String>>[ButtonSegment<String>(value: 'month', label: Text('ماهانه')), ButtonSegment<String>(value: 'year', label: Text('سالانه'))],
            selected: <String>{_period},
            onSelectionChanged: (Set<String> s) {
              setState(() {
                _period = s.first;
                _to = _defaultTo(_period);
              });
              _load();
            },
          ),
          const SizedBox(height: 12),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.event_outlined),
            title: Text('تا پایان ${_period == 'year' ? 'سال' : 'ماه'}: ${jalaliDateFromDt(_to)}'),
            subtitle: const Text('تاریخ سند = همین روز. دوره‌های جاافتاده یک‌جا جبران می‌شوند و اجرای دوباره چیزی ثبت نمی‌کند.', style: TextStyle(fontSize: 12)),
            trailing: TextButton(onPressed: _busy ? null : _pick, child: const Text('تغییر')),
          ),
          const Divider(),
          if (_busy && _preview == null) const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator())),
          if (_error != null) Text(_error!, style: const TextStyle(color: Colors.red)),
          if (_preview != null && lines.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('تا این تاریخ استهلاک ثبت‌نشده‌ای نیست.', textAlign: TextAlign.center)),
          for (final Map<String, dynamic> l in lines)
            ListTile(
              dense: true,
              title: Text('${l['name'] ?? ''}${'${l['tag_no'] ?? ''}'.isNotEmpty ? ' (${l['tag_no']})' : ''}'),
              trailing: Text(faMoney(_int(l['amount_rial']))),
            ),
          if (lines.isNotEmpty) ...<Widget>[
            const Divider(),
            _kv('جمع هزینهٔ استهلاک دوره', faMoneyL(total), bold: true),
            const SizedBox(height: 4),
            const Text('سند: بدهکار «هزینهٔ استهلاک» (هزینهٔ عملیاتی) / بستانکار «استهلاک انباشته».', style: TextStyle(fontSize: 12, color: Colors.black54)),
            const SizedBox(height: 12),
            FilledButton.icon(onPressed: _busy ? null : _run, icon: const Icon(Icons.check), label: const Text('ثبت استهلاک و صدور سند')),
          ],
        ]),
      ),
    );
  }
}

/* ============================ runs ============================ */

class FaRunsScreen extends StatefulWidget {
  final bool canDelete;
  const FaRunsScreen({super.key, this.canDelete = false});

  @override
  State<FaRunsScreen> createState() => _FaRunsScreenState();
}

class _FaRunsScreenState extends State<FaRunsScreen> {
  List<Map<String, dynamic>> _items = <Map<String, dynamic>>[];
  bool _loading = true;
  bool _changed = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final Map<String, dynamic> r = await StockApi.call('fixed_assets.runs');
      if (!mounted) return;
      setState(() {
        _items = _maps(r['items']);
        _loading = false;
      });
    } on StockApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  Future<void> _delete(Map<String, dynamic> r) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext c) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('حذف اجرای استهلاک'),
          content: Text('استهلاک تا ${jalaliDate('${r['run_date']}')} و سند آن حذف شود؟ اجرای بعدی آن را دوباره محاسبه می‌کند.'),
          actions: <Widget>[
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('انصراف')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('حذف')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    try {
      await StockApi.call('fixed_assets.run_delete', <String, dynamic>{'id': r['id']});
      _changed = true;
      _load();
    } on StockApiException catch (e) {
      if (mounted) snack(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (bool did, Object? res) {
        if (!did) Navigator.of(context).pop(_changed);
      },
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          appBar: AppBar(title: const Text('اجراهای استهلاک')),
          body: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
                  ? Center(child: Text(_error!))
                  : _items.isEmpty
                      ? const Center(child: Text('هنوز استهلاکی ثبت نشده است'))
                      : ListView(children: <Widget>[
                          for (final Map<String, dynamic> r in _items)
                            ListTile(
                              title: Text('تا ${jalaliDate('${r['run_date']}')} · ${kFaPeriodFa['${r['period']}'] ?? ''}'),
                              subtitle: Text('${faNum(_int(r['assets']), dec: 0)} دارایی'
                                  '${_int(r['voucher_number']) > 0 ? ' · سند ${toFaDigits('${r['voucher_number']}')}' : ''}'),
                              trailing: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
                                if (r.containsKey('total_rial')) Text(faMoney(_int(r['total_rial']))),
                                if (widget.canDelete && r['period'] != 'disposal')
                                  IconButton(tooltip: 'حذف', icon: const Icon(Icons.delete_outline), onPressed: () => _delete(r)),
                              ]),
                            ),
                        ]),
        ),
      ),
    );
  }
}
