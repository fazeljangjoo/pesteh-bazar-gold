import 'dart:io';

import 'package:flutter/material.dart';
import 'guide.dart';

import 'excel_io.dart';
import 'fmt.dart' show Fmt;
import 'ledger_labels.dart';
import 'pdf_output.dart';
import 'pdf_service.dart';
import 'utils.dart';
import 'warehouse_ui.dart' show StockApi, StockApiException;

/// v126 — صورت‌های مالی و کاربرگ به روش کتاب «اصول حسابداری ۱». Gold, perm accounting.view.
/// Server: `reports.book` (صورت سود و زیان چندمرحله‌ای، صورت تغییرات حقوق صاحبان سرمایه، ترازنامهٔ طبقه‌بندی‌شده با حساب‌های کاهنده)
/// and `reports.worksheet` (کاربرگ ده‌ستونی). Figures are pre-closing (closing entries left out), integer RIAL.

int _i(dynamic v) => (v is num) ? v.toInt() : (int.tryParse('${v ?? 0}') ?? 0);
List<Map<String, dynamic>> _list(dynamic v) => <Map<String, dynamic>>[
      for (final dynamic e in (v as List<dynamic>? ?? <dynamic>[])) Map<String, dynamic>.from(e as Map),
    ];
Map<String, dynamic> _map(dynamic v) => Map<String, dynamic>.from(v as Map? ?? <String, dynamic>{});

/// Plain table form of the statements (screen, PDF and Excel share it). Amounts in the company display unit;
/// a negative amount is written in parentheses, as in the book.
class BookTables {
  BookTables._();

  static const List<String> stmtHeaders = <String>['شرح', 'مبلغ', 'جمع'];

  static String m(dynamic v) {
    final int x = _i(v);
    return x < 0 ? '(${voucherMoney(-x)})' : voucherMoney(x);
  }

  static String _blank(dynamic v) => _i(v) == 0 ? '' : m(v);

  static String _name(Map<String, dynamic> l) => '${l['name']}';

  /// صورت سود و زیان (چندمرحله‌ای).
  static List<List<String>> income(Map<String, dynamic> r) {
    final Map<String, dynamic> i = _map(r['income']);
    final Map<String, dynamic> s = _map(i['sales']);
    final Map<String, dynamic> c = _map(i['cogs']);
    final Map<String, dynamic> o = _map(i['opex']);
    final Map<String, dynamic> x = _map(i['other']);
    final List<List<String>> t = <List<String>>[];
    final List<Map<String, dynamic>> sales = _list(s['lines']);
    final List<Map<String, dynamic>> less = _list(s['less']);
    if (sales.length == 1 && less.isEmpty) {
      t.add(<String>['فروش (${_name(sales.first)})', '', m(s['gross'])]);
    } else {
      for (final Map<String, dynamic> l in sales) {
        t.add(<String>[_name(l), m(l['amount']), '']);
      }
      t.add(<String>['فروش', '', m(s['gross'])]);
    }
    if (less.isNotEmpty) {
      t.add(<String>['کسر می‌شود:', '', '']);
      for (final Map<String, dynamic> l in less) {
        t.add(<String>['    ${_name(l)}', m(l['amount']), '']);
      }
      t.add(<String>['فروش خالص', '', m(s['net'])]);
    }
    final List<Map<String, dynamic>> cogs = _list(c['lines']);
    for (final Map<String, dynamic> l in cogs.length > 1 ? cogs : <Map<String, dynamic>>[]) {
      t.add(<String>['    ${_name(l)}', m(l['amount']), '']);
    }
    t.add(<String>['کسر می‌شود: بهای تمام‌شده کالای فروش‌رفته', '', m(c['total'])]);
    t.add(<String>['سود ناخالص', '', m(i['gross_profit'])]);
    t.add(<String>['هزینه‌های عملیاتی:', '', '']);
    for (final Map<String, dynamic> l in _list(o['lines'])) {
      t.add(<String>['    ${_name(l)}', m(l['amount']), '']);
    }
    t.add(<String>['جمع هزینه‌های عملیاتی', '', m(o['total'])]);
    t.add(<String>['سود (زیان) عملیاتی', '', m(i['operating_profit'])]);
    final List<Map<String, dynamic>> orev = _list(x['income']);
    final List<Map<String, dynamic>> oexp = _list(x['expense']);
    if (orev.isNotEmpty || oexp.isNotEmpty) {
      t.add(<String>['سایر درآمدها و هزینه‌ها:', '', '']);
      for (final Map<String, dynamic> l in orev) {
        t.add(<String>['    ${_name(l)}', m(l['amount']), '']);
      }
      for (final Map<String, dynamic> l in oexp) {
        t.add(<String>['    ${_name(l)}', m(-_i(l['amount'])), '']);
      }
      t.add(<String>['خالص سایر درآمدها و هزینه‌ها', '', m(x['net'])]);
    }
    t.add(<String>[_i(i['net_income']) >= 0 ? 'سود خالص' : 'زیان خالص', '', m(i['net_income'])]);
    return t;
  }

  /// صورت تغییرات حقوق صاحبان سرمایه.
  static List<List<String>> equity(Map<String, dynamic> r) {
    final Map<String, dynamic> e = _map(r['equity']);
    final int ni = _i(e['net_income']);
    final List<List<String>> t = <List<String>>[
      <String>['سرمایه (حقوق صاحبان سرمایه) اول دوره', '', m(e['opening'])],
    ];
    for (final Map<String, dynamic> l in _list(e['investments'])) {
      t.add(<String>['اضافه می‌شود: سرمایه‌گذاری طی دوره', m(l['amount']), '']);
    }
    t.add(<String>[ni >= 0 ? 'اضافه می‌شود: سود خالص' : 'کسر می‌شود: زیان خالص', m(ni.abs()), '']);
    for (final Map<String, dynamic> l in _list(e['other'])) {
      t.add(<String>['سایر تغییرات: ${_name(l)}', m(l['amount']), '']);
    }
    for (final Map<String, dynamic> l in _list(e['draws'])) {
      t.add(<String>['کسر می‌شود: ${_name(l)}', m(l['amount']), '']);
    }
    t.add(<String>['سرمایه (حقوق صاحبان سرمایه) پایان دوره', '', m(e['closing'])]);
    return t;
  }

  static void _groups(List<List<String>> t, List<Map<String, dynamic>> groups) {
    for (final Map<String, dynamic> g in groups) {
      t.add(<String>['${g['name']}:', '', '']);
      for (final Map<String, dynamic> it in _list(g['items'])) {
        final List<Map<String, dynamic>> less = _list(it['less']);
        t.add(<String>['    ${_name(it)}', m(it['amount']), '']);
        for (final Map<String, dynamic> l in less) {
          t.add(<String>['        کسر می‌شود: ${_name(l)}', '(${voucherMoney(_i(l['amount']))})', '']);
        }
        if (less.isNotEmpty) t.add(<String>['        خالص ${_name(it)}', m(it['net']), '']);
      }
      for (final Map<String, dynamic> l in _list(g['less'])) {
        t.add(<String>['    کسر می‌شود: ${_name(l)}', '(${voucherMoney(_i(l['amount']))})', '']);
      }
      t.add(<String>['جمع ${g['name']}', '', m(g['total'])]);
    }
  }

  /// ترازنامهٔ طبقه‌بندی‌شده.
  static List<List<String>> balance(Map<String, dynamic> r) {
    final Map<String, dynamic> b = _map(r['balance']);
    final List<List<String>> t = <List<String>>[<String>['دارایی‌ها', '', '']];
    _groups(t, _list(b['assets']));
    t.add(<String>['جمع دارایی‌ها', '', m(b['total_assets'])]);
    t.add(<String>['بدهی‌ها و حقوق صاحبان سرمایه', '', '']);
    _groups(t, _list(b['liabilities']));
    t.add(<String>['جمع بدهی‌ها', '', m(b['total_liabilities'])]);
    t.add(<String>['حقوق صاحبان سرمایه (طبق صورت تغییرات سرمایه)', '', m(b['equity'])]);
    t.add(<String>['جمع بدهی‌ها و حقوق صاحبان سرمایه', '', m(b['total_liabilities_equity'])]);
    return t;
  }

  static const List<String> wsHeaders = <String>[
    'کد', 'حساب', 'تراز آزمایشی بد', 'تراز آزمایشی بس', 'تعدیلات بد', 'تعدیلات بس', 'تراز تعدیل‌شده بد', 'تراز تعدیل‌شده بس',
    'سود و زیان بد', 'سود و زیان بس', 'ترازنامه بد', 'ترازنامه بس', //
  ];
  static const List<String> wsCols = <String>['tb_d', 'tb_c', 'adj_d', 'adj_c', 'atb_d', 'atb_c', 'is_d', 'is_c', 'bs_d', 'bs_c'];

  /// کاربرگ ده‌ستونی (with the total, net income and final total rows).
  static List<List<String>> worksheet(Map<String, dynamic> w) {
    final List<List<String>> t = <List<String>>[];
    List<String> row(String code, String name, Map<String, dynamic> v) => <String>[code, name, for (final String k in wsCols) _blank(v[k])];
    for (final Map<String, dynamic> r in _list(w['rows'])) {
      t.add(row('${r['code']}', '${r['name']}', r));
    }
    t.add(row('', 'جمع', _map(w['totals'])));
    t.add(row('', _i(w['net_income']) >= 0 ? 'سود خالص' : 'زیان خالص', _map(w['net_income_row'])));
    t.add(row('', 'جمع نهایی', _map(w['final_totals'])));
    return t;
  }
}

class BookStatementsScreen extends StatefulWidget {
  const BookStatementsScreen({super.key});

  @override
  State<BookStatementsScreen> createState() => _BookStatementsScreenState();
}

class _BookStatementsScreenState extends State<BookStatementsScreen> with SingleTickerProviderStateMixin {
  static const List<String> _tabs = <String>['سود و زیان', 'تغییرات سرمایه', 'ترازنامه', 'کاربرگ'];
  late final TabController _tc = TabController(length: _tabs.length, vsync: this);
  List<Map<String, dynamic>> _years = <Map<String, dynamic>>[];
  int? _fy;
  Map<String, dynamic>? _book;
  Map<String, dynamic>? _ws;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _tc.addListener(() => setState(() {}));
    _bootstrap();
  }

  @override
  void dispose() {
    _tc.dispose();
    super.dispose();
  }

  Future<void> _bootstrap() async {
    try {
      final Map<String, dynamic> y = await StockApi.call('fiscal_years.list');
      if (!mounted) return;
      setState(() {
        _years = _list(y['items']);
        for (final Map<String, dynamic> f in _years) {
          if (f['is_current'] == true) _fy = _i(f['id']);
        }
        _fy ??= _years.isEmpty ? null : _i(_years.last['id']);
      });
      await _load();
    } on StockApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _load() async {
    if (_fy == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final Map<String, dynamic> b = await StockApi.call('reports.book', <String, dynamic>{'fiscal_year_id': _fy});
      final Map<String, dynamic> w = await StockApi.call('reports.worksheet', <String, dynamic>{'fiscal_year_id': _fy});
      if (!mounted) return;
      setState(() {
        _book = b;
        _ws = w;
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

  String get _yearName => _book == null ? '' : '${_map(_book!['fiscal_year'])['name']}';

  (String, List<String>, List<List<String>>) _current() {
    switch (_tc.index) {
      case 0:
        return ('صورت سود و زیان سال مالی $_yearName', BookTables.stmtHeaders, BookTables.income(_book!));
      case 1:
        return ('صورت تغییرات حقوق صاحبان سرمایه سال مالی $_yearName', BookTables.stmtHeaders, BookTables.equity(_book!));
      case 2:
        return ('ترازنامه پایان سال مالی $_yearName', BookTables.stmtHeaders, BookTables.balance(_book!));
      default:
        return ('کاربرگ سال مالی $_yearName', BookTables.wsHeaders, BookTables.worksheet(_ws!));
    }
  }

  Future<void> _pdf() async {
    if (_book == null || _ws == null) return;
    final (String title, List<String> h, List<List<String>> rows) = _current();
    final File f = await PdfService.buildTableReport(title: title, subtitle: 'پیش از بستن حساب‌ها · مبالغ به ${Fmt.unitLabel()}', headers: h, rows: rows, filePrefix: 'book');
    if (!mounted) return;
    await PdfOutput.show(context, f);
  }

  Future<void> _excel() async {
    if (_book == null || _ws == null) return;
    final (String title, List<String> h, List<List<String>> rows) = _current();
    final File f = await ExcelIo.exportTable(columns: h, rows: rows, sheetName: _tabs[_tc.index], filePrefix: 'book');
    if (!mounted) return;
    await ExcelIo.saveOrShare(context, f);
  }

  Widget _check() {
    final bool okBs = _map(_map(_book!['balance'])['check'])['balanced'] == true;
    final Map<String, dynamic> wc = _map(_ws!['check']);
    final bool okWs = wc.values.every((dynamic v) => v == true);
    final bool ok = _tc.index == 3 ? okWs : okBs;
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      color: ok ? cs.secondaryContainer : cs.errorContainer,
      padding: const EdgeInsets.all(8),
      child: Text(
        _tc.index == 3
            ? (ok ? 'هر پنج جفت ستون تراز است · ${faNum(_i(_ws!['adjusting_vouchers']), dec: 0)} سند تعدیلی در ستون تعدیلات' : 'کاربرگ تراز نیست؛ اسناد را بررسی کنید')
            : (ok ? 'ترازنامه تراز است: دارایی‌ها = بدهی‌ها + حقوق صاحبان سرمایه' : 'ترازنامه تراز نیست (${BookTables.m(_map(_map(_book!['balance'])['check'])['diff'])})'),
        style: const TextStyle(fontSize: 12),
      ),
    );
  }

  Widget _stmt(List<List<String>> rows) {
    return ListView.separated(
      padding: const EdgeInsets.all(12),
      itemCount: rows.length,
      separatorBuilder: (_, __) => const SizedBox(height: 2),
      itemBuilder: (BuildContext c, int i) {
        final List<String> r = rows[i];
        final bool head = r[1].isEmpty && r[2].isEmpty;
        final bool total = r[2].isNotEmpty;
        final TextStyle st = TextStyle(fontWeight: head || total ? FontWeight.bold : FontWeight.normal, fontSize: 13);
        return Container(
          decoration: total ? BoxDecoration(border: Border(top: BorderSide(color: Colors.grey.shade400))) : null,
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(children: <Widget>[
            Expanded(child: Text(r[0], style: st)),
            SizedBox(width: 130, child: Text(r[1], style: st, textAlign: TextAlign.left)),
            SizedBox(width: 140, child: Text(r[2], style: st, textAlign: TextAlign.left)),
          ]),
        );
      },
    );
  }

  Widget _worksheet() {
    final List<List<String>> rows = BookTables.worksheet(_ws!);
    final int n = rows.length;
    return Scrollbar(
      child: SingleChildScrollView(
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            columnSpacing: 14,
            headingRowHeight: 40,
            dataRowMinHeight: 30,
            dataRowMaxHeight: 36,
            columns: <DataColumn>[for (final String h in BookTables.wsHeaders) DataColumn(label: Text(h, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold)))],
            rows: <DataRow>[
              for (int i = 0; i < n; i++)
                DataRow(
                  color: i >= n - 3 ? WidgetStatePropertyAll<Color>(Theme.of(context).colorScheme.surfaceContainerHighest) : null,
                  cells: <DataCell>[
                    for (final String v in rows[i]) DataCell(Text(v, style: TextStyle(fontSize: 12, fontWeight: i >= n - 3 ? FontWeight.bold : FontWeight.normal))),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool ready = _book != null && _ws != null;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('صورت‌های مالی و کاربرگ (روش کتاب)', style: TextStyle(fontSize: 16)),
          actions: <Widget>[
            IconButton(tooltip: 'خروجی PDF', onPressed: !ready || _busy ? null : _pdf, icon: const Icon(Icons.picture_as_pdf_outlined)),
            IconButton(tooltip: 'خروجی اکسل', onPressed: !ready || _busy ? null : _excel, icon: const Icon(Icons.table_chart_outlined)),
            IconButton(tooltip: 'تازه‌سازی', onPressed: _busy ? null : _load, icon: const Icon(Icons.refresh)),
            const GuideButton('book_statements'),
          ],
          bottom: TabBar(controller: _tc, isScrollable: true, tabs: <Widget>[for (final String t in _tabs) Tab(text: t)]),
        ),
        body: Column(children: <Widget>[
          if (_busy) const LinearProgressIndicator(),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Row(children: <Widget>[
              const Text('سال مالی: '),
              DropdownButton<int>(
                value: _fy,
                items: <DropdownMenuItem<int>>[
                  for (final Map<String, dynamic> y in _years) DropdownMenuItem<int>(value: _i(y['id']), child: Text('${y['name']}')),
                ],
                onChanged: (int? v) {
                  setState(() => _fy = v);
                  _load();
                },
              ),
              const SizedBox(width: 12),
              Expanded(child: Text('پیش از بستن حساب‌ها · مبالغ به ${Fmt.unitLabel()}', style: const TextStyle(fontSize: 11))),
            ]),
          ),
          if (_error != null) Padding(padding: const EdgeInsets.all(12), child: Text(_error!, style: const TextStyle(color: Colors.red))),
          if (ready) _check(),
          Expanded(
            child: !ready
                ? const SizedBox.shrink()
                : switch (_tc.index) {
                    0 => _stmt(BookTables.income(_book!)),
                    1 => _stmt(BookTables.equity(_book!)),
                    2 => _stmt(BookTables.balance(_book!)),
                    _ => _worksheet(),
                  },
          ),
        ]),
      ),
    );
  }
}
