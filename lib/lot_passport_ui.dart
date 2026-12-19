import 'dart:io';

import 'package:flutter/material.dart';
import 'guide.dart';

import 'code_kind.dart' show CodeChip;
import 'db.dart' show AppDb;
import 'lot_passport_calc.dart';
import 'pdf_output.dart' show PdfOutput;
import 'pdf_service.dart' show PdfService;
import 'utils.dart';
import 'warehouse_ui.dart' show StockApi, StockApiException, StockLookup;

/// v115: «شناسنامهٔ پسته» یک فروش — از خرید (فروشنده) تا کوت‌ریزی، جداسازی/فراوری، انتقال انبار و برون‌سپاری،
/// و در انتها همین فروش با نام خریدار. هر قلم (لات) جدا. هیچ مبلغی نمایش داده نمی‌شود.
/// آنلاین: `lot_chain.get` (همان «مسیر پسته») + `stock.transfers`. بدون اینترنت/دسترسی: خلاصه از اطلاعات همین دستگاه.

String _date(String? iso) {
  if (iso == null || iso.isEmpty) return '';
  try {
    return jalaliDate(iso.length >= 10 ? iso.substring(0, 10) : iso);
  } catch (_) {
    return toFaDigits(iso);
  }
}

String _kg(double v) => '${faNum(v, dec: 1)} کیلو';

IconData _icon(String kind) {
  switch (kind) {
    case 'purchase':
      return Icons.shopping_cart_outlined;
    case 'orchard':
      return Icons.park_outlined;
    case 'consign':
      return Icons.inventory_2_outlined;
    case 'mix':
      return Icons.merge_type;
    case 'separation':
      return Icons.call_split;
    case 'crack':
      return Icons.hardware_outlined;
    case 'workshop_internal':
      return Icons.precision_manufacturing_outlined;
    case 'workshop_outside':
      return Icons.local_shipping_outlined;
    case 'transfer':
      return Icons.swap_horiz;
    case 'sale':
      return Icons.sell_outlined;
    default:
      return Icons.grain;
  }
}

Color _color(String kind) {
  switch (kind) {
    case 'purchase':
    case 'orchard':
    case 'consign':
      return Colors.green.shade700;
    case 'sale':
      return Colors.deepOrange;
    case 'transfer':
      return Colors.blueGrey;
    case 'lot':
      return Colors.brown;
    default:
      return Colors.indigo;
  }
}

/// باز کردن شناسنامهٔ یک فروش. [sale] = ردیف فروش (با `items` از AppDb.sales یا بدون آن).
void openSalePassport(BuildContext context, Map<String, dynamic> sale) {
  Navigator.push<void>(context, MaterialPageRoute<void>(builder: (_) => SalePassportScreen(sale: sale)));
}

class SalePassportScreen extends StatefulWidget {
  final Map<String, dynamic> sale;
  const SalePassportScreen({super.key, required this.sale});

  @override
  State<SalePassportScreen> createState() => _SalePassportScreenState();
}

class _SalePassportScreenState extends State<SalePassportScreen> {
  List<LotPassport>? _lots;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<List<Map<String, dynamic>>> _items() async {
    final dynamic raw = widget.sale['items'];
    if (raw is List && raw.isNotEmpty) return <Map<String, dynamic>>[for (final dynamic x in raw) if (x is Map) Map<String, dynamic>.from(x)];
    final int? id = (widget.sale['id'] as num?)?.toInt();
    if (id == null) return const <Map<String, dynamic>>[];
    for (final Map<String, dynamic> s in await AppDb.I.sales()) {
      if ((s['id'] as num?)?.toInt() == id) return <Map<String, dynamic>>[for (final dynamic x in (s['items'] as List? ?? const <dynamic>[])) Map<String, dynamic>.from(x as Map)];
    }
    return const <Map<String, dynamic>>[];
  }

  /// لات‌های ورودی یک کوت‌ریزی از دادهٔ محلی (برای حالت آفلاین).
  Future<List<Map<String, dynamic>>> _localMixSources(int mixId) async {
    try {
      final rows = await (await AppDb.I.db).rawQuery('''
          SELECT p.code AS code, p.seller AS seller, p.date AS date, p.type_name AS type_name, ms.weight AS weight
          FROM mix_sources ms JOIN purchases p ON p.id = ms.source_purchase_id
          WHERE ms.mix_purchase_id = ? ORDER BY p.date, p.id''', <Object?>[mixId]);
      return <Map<String, dynamic>>[for (final r in rows) Map<String, dynamic>.from(r)];
    } catch (_) {
      return const <Map<String, dynamic>>[];
    }
  }

  Future<void> _load() async {
    try {
      final List<Map<String, dynamic>> items = await _items();
      List<Map<String, dynamic>>? transfers; // یک بار برای همهٔ لات‌ها
      Map<String, String> names = const <String, String>{};
      final List<LotPassport> out = <LotPassport>[];
      for (final Map<String, dynamic> it in items) {
        final int? pid = (it['purchase_id'] as num?)?.toInt();
        final Map<String, dynamic>? local = pid == null ? null : await AppDb.I.purchaseById(pid);
        try {
          final int? sid = pid == null ? null : await AppDb.I.serverIdOf('pur', pid);
          final String code = '${it['code'] ?? local?['code'] ?? ''}'.trim();
          if (sid == null && code.isEmpty) throw StockApiException('این لات هنوز همگام نشده است');
          final Map<String, dynamic> chain =
              await StockApi.call('lot_chain.get', sid != null ? <String, dynamic>{'lot_id': sid} : <String, dynamic>{'code': code});
          if (transfers == null) {
            transfers = <Map<String, dynamic>>[];
            try {
              final Map<String, dynamic> t = await StockApi.call('stock.transfers', <String, dynamic>{});
              for (final dynamic x in (t['items'] as List? ?? const <dynamic>[])) {
                if (x is Map) transfers.add(Map<String, dynamic>.from(x));
              }
              names = await StockLookup.warehouseNames();
            } catch (_) {} // بدون دسترسی انبار: شناسنامه بدون انتقال‌ها
          }
          out.add(passportOnline(widget.sale, it, chain, transfers: transfers, warehouseNames: names));
        } on StockApiException catch (e) {
          final String note = e.network
              ? 'بدون اینترنت — خلاصه از اطلاعات همین دستگاه (برای مسیر کامل، آنلاین شوید)'
              : (e.code == 403 ? 'دسترسی «مسیر پسته» را ندارید — نمایش خلاصه' : '${e.message} — نمایش خلاصه');
          final int isMix = (local?['is_mix'] as num?)?.toInt() ?? 0;
          out.add(passportLocal(widget.sale, it, local, note: note, mixSources: isMix == 1 && pid != null ? await _localMixSources(pid) : const <Map<String, dynamic>>[]));
        }
      }
      if (!mounted) return;
      setState(() => _lots = out);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '$e');
    }
  }

  Future<void> _print() async {
    final List<LotPassport>? lots = _lots;
    if (lots == null) return;
    final String buyer = '${widget.sale['buyer'] ?? ''}'.trim();
    final File file = await PdfService.buildTableReport(
      title: 'شناسنامهٔ پسته',
      subtitle: 'فروش به ${buyer.isEmpty ? '—' : buyer}  •  ${_date(widget.sale['date'] as String?)}',
      headers: const <String>['لات', 'مرحله', 'شرح', 'وزن', 'تاریخ'],
      rows: <List<String>>[
        for (final LotPassport l in lots)
          for (final PassportStep s in l.steps)
            <String>[
              l.code,
              s.title,
              toFaDigits(<String>[
                if (s.code != null && s.code!.isNotEmpty && s.kind != 'sale') 'کد ${s.code}',
                ...s.details,
                if (s.yieldPct != null) 'بازده ${s.yieldPct!.toStringAsFixed(1)}٪',
              ].join(' • ')),
              s.kg > 0 ? _kg(s.kg) : '',
              _date(s.date),
            ],
      ],
      filePrefix: 'lot_passport',
      pageNumbers: true,
    );
    if (!mounted) return;
    await PdfOutput.show(context, file);
  }

  Widget _rail({required Widget child, required Color color, required IconData icon, bool first = false, bool last = false}) {
    return IntrinsicHeight(
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
        SizedBox(
          width: 34,
          child: Column(children: <Widget>[
            Expanded(child: Container(width: 2, color: first ? Colors.transparent : Colors.grey.shade400)),
            CircleAvatar(radius: 13, backgroundColor: color, child: Icon(icon, size: 15, color: Colors.white)),
            Expanded(child: Container(width: 2, color: last ? Colors.transparent : Colors.grey.shade400)),
          ]),
        ),
        Expanded(child: Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: child)),
      ]),
    );
  }

  Widget _stepCard(PassportStep s) {
    final bool sale = s.kind == 'sale';
    final String meta = <String>[
      passportKindLabel(s.kind),
      if (_date(s.date).isNotEmpty) _date(s.date),
      if (s.kg > 0) _kg(s.kg),
      if (s.yieldPct != null) 'بازده ${faNum(s.yieldPct!, dec: 1)}٪',
    ].join(' · ');
    return Card(
      margin: EdgeInsets.zero,
      elevation: sale ? 2 : 0,
      color: sale ? Colors.deepOrange.shade50 : null,
      shape: sale ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(8), side: const BorderSide(color: Colors.deepOrange, width: 1.2)) : null,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
          Row(children: <Widget>[
            Expanded(child: Text(s.title, style: const TextStyle(fontWeight: FontWeight.bold))),
            if (s.code != null && s.code!.isNotEmpty && s.kind != 'transfer') CodeChip(code: s.code, isMix: s.kind == 'mix' ? 1 : 0, fontSize: 11),
          ]),
          Text(meta, style: const TextStyle(fontSize: 12, color: Colors.black54)),
          for (final String d in s.details) Text(toFaDigits(d), style: const TextStyle(fontSize: 12)),
        ]),
      ),
    );
  }

  Widget _lotSection(LotPassport l) {
    final List<Widget> rails = <Widget>[
      for (int i = 0; i < l.steps.length; i++)
        _rail(
          child: _stepCard(l.steps[i]),
          color: _color(l.steps[i].kind),
          icon: _icon(l.steps[i].kind),
          first: i == 0,
          last: i == l.steps.length - 1,
        ),
    ];
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
        Row(children: <Widget>[
          CodeChip(code: l.code, fontSize: 13),
          const SizedBox(width: 8),
          Expanded(child: Text('${l.typeName}${l.soldKg > 0 ? '  •  فروخته‌شده ${_kg(l.soldKg)}' : ''}', style: const TextStyle(fontWeight: FontWeight.w600))),
        ]),
        if (l.note != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(l.note!, style: const TextStyle(fontSize: 12, color: Colors.orange))),
        const SizedBox(height: 6),
        ...rails,
        if (l.truncated)
          const Text('ابتدای مسیر بسیار طولانی است و کامل نمایش داده نشد.', style: TextStyle(fontSize: 12, color: Colors.orange)),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final List<LotPassport>? lots = _lots;
    final String buyer = '${widget.sale['buyer'] ?? ''}'.trim();
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(title: const Text('شناسنامهٔ پسته'), actions: <Widget>[
          IconButton(tooltip: 'چاپ / PDF شناسنامه', icon: const Icon(Icons.print_outlined), onPressed: lots == null || lots.isEmpty ? null : _print),
          const GuideButton('lot_passport'),
        ]),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: ListView(padding: const EdgeInsets.all(12), children: <Widget>[
              Card(
                child: ListTile(
                  leading: const Icon(Icons.badge_outlined),
                  title: Text('فروش به ${buyer.isEmpty ? '—' : buyer}', style: const TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: Text('${_date(widget.sale['date'] as String?)}  •  ${_kg(((widget.sale['net_weight'] as num?) ?? 0).toDouble())}'
                      '  •  از ابتدا (خرید) تا انتها (فروش)'),
                ),
              ),
              if (_error != null) Padding(padding: const EdgeInsets.all(8), child: Text(_error!, style: const TextStyle(color: Colors.red))),
              if (lots == null && _error == null) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
              if (lots != null && lots.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('قلمی برای این فروش پیدا نشد')),
              if (lots != null) for (final LotPassport l in lots) _lotSection(l),
            ]),
          ),
        ),
      ),
    );
  }
}
