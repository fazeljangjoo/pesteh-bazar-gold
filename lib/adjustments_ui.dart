import 'package:flutter/material.dart';
import 'guide.dart';

import 'fmt.dart' show Fmt;
import 'ledger_labels.dart';
import 'perms.dart';
import 'utils.dart';
import 'vouchers_ui.dart' show VoucherDetailScreen;
import 'warehouse_ui.dart' show StockApi, StockApiException;
import 'widgets.dart';

/// v125 — سندهای تعدیلی پایان دوره (کتاب اصول حسابداری ۱): استهلاک دارایی‌های ثابت، پیش‌پرداخت هزینه‌ها، هزینه‌های پرداختنی و ذخیره مطالبات
/// مشکوک‌الوصول. Gold, perm accounting.view (edit/post: accounting.edit). Server: `adjust.get|asset_save|asset_delete|item_save|item_delete|
/// allowance_save|post` (adjustments.php). Every amount is integer RIAL from/to the server, shown and typed in the company display unit.

int _i(dynamic v) => (v is num) ? v.toInt() : (int.tryParse('${v ?? 0}') ?? 0);
String _m(dynamic v) => voucherMoney(v);
String _jd(dynamic iso) => (iso == null || '$iso'.isEmpty) ? '-' : jalaliDate('$iso');
String _iso(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
List<Map<String, dynamic>> _list(dynamic v) => <Map<String, dynamic>>[
      for (final dynamic e in (v as List<dynamic>? ?? <dynamic>[])) Map<String, dynamic>.from(e as Map),
    ];

/// Rial amount ⇄ text in the display unit.
String rialText(dynamic r) => r == null || '$r'.isEmpty ? '' : Fmt.liveGroup(Fmt.toDisplay(_i(r), from: 'rial').toString());
int? rialOf(String text) => Fmt.parseMoney(text, from: 'rial');

const Map<String, String> kAdjVoucherFa = <String, String>{
  'adj_dep': 'استهلاک دارایی‌های ثابت',
  'adj_prepaid': 'پیش‌پرداخت هزینه‌ها',
  'adj_accrual': 'هزینه‌های پرداختنی',
  'adj_doubtful': 'ذخیره مطالبات مشکوک‌الوصول',
};

class AdjustmentsScreen extends StatefulWidget {
  const AdjustmentsScreen({super.key});

  @override
  State<AdjustmentsScreen> createState() => _AdjustmentsScreenState();
}

class _AdjustmentsScreenState extends State<AdjustmentsScreen> {
  List<Map<String, dynamic>> _years = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> _accounts = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> _tafsilis = <Map<String, dynamic>>[];
  Set<int> _parents = <int>{};
  int? _fy;
  Map<String, dynamic>? _d;
  bool _busy = false;
  String? _error;
  final TextEditingController _target = TextEditingController();
  final TextEditingController _pct = TextEditingController();

  bool get _canEdit => StaffPerms.I.can('accounting.edit');
  bool get _open => _d != null && (_d!['fiscal_year'] as Map)['status'] == 'open';

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  @override
  void dispose() {
    _target.dispose();
    _pct.dispose();
    super.dispose();
  }

  Future<void> _bootstrap() async {
    try {
      final Map<String, dynamic> y = await StockApi.call('fiscal_years.list');
      final Map<String, dynamic> a = await StockApi.call('accounts.list');
      final Map<String, dynamic> t = await StockApi.call('tafsili.list');
      if (!mounted) return;
      setState(() {
        _years = _list(y['items']);
        _accounts = _list(a['items']);
        _tafsilis = _list(t['items']);
        _parents = <int>{for (final Map<String, dynamic> x in _accounts) if (x['parent_id'] != null) _i(x['parent_id'])};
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
      final Map<String, dynamic> r = await StockApi.call('adjust.get', <String, dynamic>{'fiscal_year_id': _fy});
      if (!mounted) return;
      final Map<String, dynamic> dd = Map<String, dynamic>.from(r['doubtful'] as Map? ?? <String, dynamic>{});
      setState(() {
        _d = r;
        _target.text = rialText(dd['target']);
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

  Future<void> _call(String action, Map<String, dynamic> p, {String done = 'ذخیره شد'}) async {
    setState(() => _busy = true);
    try {
      final Map<String, dynamic> r = await StockApi.call(action, p);
      if (!mounted) return;
      final List<dynamic> warn = (r['warnings'] as List<dynamic>?) ?? <dynamic>[]; // v126: e.g. reversing entry waits for the next year
      snack(context, warn.isEmpty ? done : '$done\n${warn.join('\n')}');
      await _load();
    } on StockApiException catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      snack(context, e.message);
    }
  }

  /* ---------------- pickers ---------------- */

  String _accName(int id, {String none = 'پیش‌فرض'}) {
    if (id <= 0) return none;
    for (final Map<String, dynamic> a in _accounts) {
      if (_i(a['id']) == id) return '${a['code']} ${a['name']}';
    }
    return '#$id';
  }

  String _tafName(int id) {
    if (id <= 0) return 'بدون تفصیلی';
    for (final Map<String, dynamic> t in _tafsilis) {
      if (_i(t['id']) == id) return '${t['code']} ${t['name']}';
    }
    return '#$id';
  }

  /// Leaf (معین) active accounts only, as the server requires. Returns 0 for «پیش‌فرض / هیچ».
  Future<int?> _pickAccount(String title, {String noneLabel = 'پیش‌فرض'}) => _pick(
        title,
        <Map<String, dynamic>>[
          for (final Map<String, dynamic> a in _accounts)
            if (!_parents.contains(_i(a['id'])) && a['active'] != false) a,
        ],
        noneLabel,
      );

  Future<int?> _pickTafsili(String title) => _pick(title, _tafsilis, 'بدون تفصیلی');

  Future<int?> _pick(String title, List<Map<String, dynamic>> items, String noneLabel) async {
    final TextEditingController q = TextEditingController();
    final int? r = await showDialog<int>(
      context: context,
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, StateSetter set) {
          final String f = toEnDigits(q.text.trim());
          final List<Map<String, dynamic>> shown =
              items.where((Map<String, dynamic> a) => f.isEmpty || '${a['code']}'.contains(f) || '${a['name']}'.contains(f)).toList();
          return Directionality(
            textDirection: TextDirection.rtl,
            child: AlertDialog(
              title: Text(title),
              content: SizedBox(
                width: double.maxFinite,
                height: 380,
                child: Column(children: <Widget>[
                  TextField(controller: q, decoration: const InputDecoration(labelText: 'جستجوی کد یا نام'), onChanged: (String _) => set(() {})),
                  ListTile(dense: true, title: Text(noneLabel), leading: const Icon(Icons.clear), onTap: () => Navigator.pop(ctx, 0)),
                  Expanded(
                    child: ListView(children: <Widget>[
                      for (final Map<String, dynamic> a in shown)
                        ListTile(dense: true, title: Text('${a['code']} — ${a['name']}'), onTap: () => Navigator.pop(ctx, _i(a['id']))),
                    ]),
                  ),
                ]),
              ),
            ),
          );
        },
      ),
    );
    q.dispose();
    return r;
  }

  /* ---------------- dialogs ---------------- */

  Future<void> _assetDialog([Map<String, dynamic>? a]) async {
    final Map<String, dynamic> v = <String, dynamic>{...?a};
    final TextEditingController name = TextEditingController(text: '${v['name'] ?? ''}');
    final TextEditingController cost = TextEditingController(text: rialText(v['cost']));
    final TextEditingController salvage = TextEditingController(text: rialText(v['salvage'] ?? 0));
    final TextEditingController life = TextEditingController(text: '${v['life_months'] ?? 60}');
    final TextEditingController dispAmt = TextEditingController(text: rialText(v['dispose_amount']));
    final TextEditingController note = TextEditingController(text: '${v['note'] ?? ''}');
    String acq = '${v['acquire_date'] ?? _iso(DateTime.now())}';
    String? disp = v['dispose_date'] == null ? null : '${v['dispose_date']}';
    int assetAcc = _i(v['asset_account_id']), expAcc = _i(v['expense_account_id']), payAcc = _i(v['pay_account_id']), payTaf = _i(v['pay_tafsili_id']);
    int dispAcc = _i(v['dispose_account_id']), dispTaf = _i(v['dispose_tafsili_id']);
    final bool? save = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, StateSetter set) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: Text(a == null ? 'دارایی ثابت تازه' : 'ویرایش دارایی ثابت'),
            content: SizedBox(
              width: 520,
              child: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
                  TextField(controller: name, decoration: const InputDecoration(labelText: 'نام دارایی (مثلاً وانت، دستگاه درجه‌بندی)')),
                  _dateTile('تاریخ خرید / شروع استفاده', acq, (String d) => set(() => acq = d)),
                  TextField(controller: cost, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: 'بهای تمام‌شده (${Fmt.unitLabel()})')),
                  TextField(controller: salvage, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: 'ارزش اسقاط (${Fmt.unitLabel()})')),
                  TextField(controller: life, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'عمر مفید (ماه)', helperText: 'استهلاک خط مستقیم، روزشمار')),
                  _accTile('حساب دارایی', assetAcc, 'دارایی‌های ثابت مشهود (پیش‌فرض)', (int x) => set(() => assetAcc = x)),
                  _accTile('حساب هزینه استهلاک', expAcc, 'هزینه استهلاک (پیش‌فرض)', (int x) => set(() => expAcc = x)),
                  _accTile('پرداخت از حساب', payAcc, 'سند خرید صادر نشود (از قبل ثبت شده)', (int x) => set(() => payAcc = x)),
                  if (payAcc > 0) _tafTile('تفصیلی پرداخت', payTaf, (int x) => set(() => payTaf = x)),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('فروخته یا کنار گذاشته شد'),
                    value: disp != null,
                    onChanged: (bool on) => set(() => disp = on ? _iso(DateTime.now()) : null),
                  ),
                  if (disp != null) ...<Widget>[
                    _dateTile('تاریخ فروش / کنار گذاشتن', disp!, (String d) => set(() => disp = d)),
                    TextField(controller: dispAmt, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: 'مبلغ فروش (${Fmt.unitLabel()})', helperText: 'صفر = اسقاط بدون فروش')),
                    _accTile('دریافت به حساب', dispAcc, 'صندوق (پیش‌فرض)', (int x) => set(() => dispAcc = x)),
                    if (dispAcc > 0) _tafTile('تفصیلی دریافت', dispTaf, (int x) => set(() => dispTaf = x)),
                  ],
                  TextField(controller: note, decoration: const InputDecoration(labelText: 'یادداشت')),
                ]),
              ),
            ),
            actions: <Widget>[
              if (a != null)
                TextButton(
                  onPressed: () async {
                    if (await confirm(ctx, 'دارایی و سندهای خرید و فروش آن حذف (یا اگر قطعی است، معکوس) می‌شود. ادامه می‌دهید؟') && ctx.mounted) {
                      Navigator.pop(ctx, false);
                      _call('adjust.asset_delete', <String, dynamic>{'id': a['id']}, done: 'حذف شد');
                    }
                  },
                  child: const Text('حذف', style: TextStyle(color: Colors.red)),
                ),
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('انصراف')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('ذخیره')),
            ],
          ),
        ),
      ),
    );
    if (save == true) {
      await _call('adjust.asset_save', <String, dynamic>{
        if (a != null) 'id': a['id'],
        'name': name.text.trim(),
        'acquire_date': acq,
        'cost': rialOf(cost.text),
        'salvage': rialOf(salvage.text) ?? 0,
        'life_months': int.tryParse(toEnDigits(life.text.trim())) ?? 0,
        'asset_account_id': assetAcc,
        'expense_account_id': expAcc,
        'pay_account_id': payAcc,
        'pay_tafsili_id': payAcc > 0 ? payTaf : 0,
        'dispose_date': disp,
        'dispose_amount': disp == null ? null : (rialOf(dispAmt.text) ?? 0),
        'dispose_account_id': disp == null ? 0 : dispAcc,
        'dispose_tafsili_id': disp == null || dispAcc <= 0 ? 0 : dispTaf,
        'note': note.text.trim(),
      });
    }
    for (final TextEditingController c in <TextEditingController>[name, cost, salvage, life, dispAmt, note]) {
      c.dispose();
    }
  }

  Future<void> _itemDialog(String kind, [Map<String, dynamic>? it]) async {
    final bool prepaid = kind == 'prepaid';
    final Map<String, dynamic> v = <String, dynamic>{...?it};
    final TextEditingController name = TextEditingController(text: '${v['name'] ?? ''}');
    final TextEditingController amount = TextEditingController(text: rialText(v['amount']));
    final Map<String, dynamic> fy = Map<String, dynamic>.from(_d!['fiscal_year'] as Map);
    String start = '${v['start_date'] ?? fy['start_date']}';
    String end = '${v['end_date'] ?? fy['end_date']}';
    int accId = _i(v['account_id']), taf = _i(v['tafsili_id']);
    final bool? save = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, StateSetter set) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: Text(prepaid ? 'پیش‌پرداخت هزینه' : 'هزینهٔ پرداختنی (تحقق‌یافته، پرداخت‌نشده)'),
            content: SizedBox(
              width: 480,
              child: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
                  TextField(controller: name, decoration: InputDecoration(labelText: prepaid ? 'شرح (مثلاً اجارهٔ یک‌سالهٔ انبار)' : 'شرح (مثلاً قبض برق اسفند)')),
                  TextField(controller: amount, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: 'مبلغ (${Fmt.unitLabel()})')),
                  if (prepaid) ...<Widget>[
                    _dateTile('شروع دورهٔ استفاده', start, (String d) => set(() => start = d)),
                    _dateTile('پایان دورهٔ استفاده', end, (String d) => set(() => end = d)),
                    const Text('مبلغ پرداخت‌شده باید پیش‌تر به حساب «پیش‌پرداخت هزینه‌ها» ثبت شده باشد؛ سهم هر سال به نسبت روز به هزینه می‌رود.', style: TextStyle(fontSize: 11)),
                  ],
                  _accTile('حساب هزینه', accId, 'هزینه‌های عمومی (پیش‌فرض)', (int x) => set(() => accId = x)),
                  if (!prepaid) _tafTile('طرف حساب (بستانکار)', taf, (int x) => set(() => taf = x)),
                ]),
              ),
            ),
            actions: <Widget>[
              if (it != null)
                TextButton(
                  onPressed: () {
                    Navigator.pop(ctx, false);
                    _call('adjust.item_delete', <String, dynamic>{'id': it['id']}, done: 'حذف شد');
                  },
                  child: const Text('حذف', style: TextStyle(color: Colors.red)),
                ),
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('انصراف')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('ذخیره')),
            ],
          ),
        ),
      ),
    );
    if (save == true) {
      await _call('adjust.item_save', <String, dynamic>{
        if (it != null) 'id': it['id'],
        'kind': kind,
        'name': name.text.trim(),
        'amount': rialOf(amount.text),
        'account_id': accId,
        'tafsili_id': prepaid ? 0 : taf,
        if (prepaid) 'start_date': start,
        if (prepaid) 'end_date': end,
        if (!prepaid) 'fiscal_year_id': _fy,
      });
    }
    name.dispose();
    amount.dispose();
  }

  /// v126 — سوخت مطالبات یک مشتری از محل ذخیره (یا برگشت مبلغ سوخت‌شده).
  Future<void> _writeoffDialog([Map<String, dynamic>? w]) async {
    final Map<String, dynamic> v = <String, dynamic>{...?w};
    final TextEditingController amount = TextEditingController(text: rialText(v['amount']));
    final TextEditingController note = TextEditingController(text: '${v['note'] ?? ''}');
    String kind = '${v['kind'] ?? 'writeoff'}';
    String date = '${v['date'] ?? _iso(DateTime.now())}';
    int taf = _i(v['tafsili_id']);
    final bool? save = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, StateSetter set) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('سوخت / برگشت مطالبات'),
            content: SizedBox(
              width: 460,
              child: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
                  SegmentedButton<String>(
                    segments: const <ButtonSegment<String>>[
                      ButtonSegment<String>(value: 'writeoff', label: Text('سوخت')),
                      ButtonSegment<String>(value: 'recovery', label: Text('برگشت سوخت‌شده')),
                    ],
                    selected: <String>{kind},
                    onSelectionChanged: (Set<String> s) => set(() => kind = s.first),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    kind == 'writeoff'
                        ? 'طلب وصول‌نشدنی این مشتری از حساب‌های دریافتنی حذف می‌شود: بدهکار ذخیره مطالبات مشکوک‌الوصول، بستانکار حساب‌های دریافتنی. هزینه‌ای ثبت نمی‌شود؛ هزینه با سند تعدیلی ذخیره شناسایی شده است.'
                        : 'مبلغ سوخت‌شده‌ای که مشتری دوباره پرداخت می‌کند اول به طلب برمی‌گردد (بدهکار حساب‌های دریافتنی، بستانکار ذخیره)؛ سپس دریافت را مثل همیشه ثبت کنید.',
                    style: const TextStyle(fontSize: 11),
                  ),
                  _tafTile('مشتری (تفصیلی)', taf, (int x) => set(() => taf = x)),
                  _dateTile('تاریخ', date, (String d) => set(() => date = d)),
                  TextField(controller: amount, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: 'مبلغ (${Fmt.unitLabel()})')),
                  TextField(controller: note, decoration: const InputDecoration(labelText: 'شرح (مثلاً ورشکستگی مشتری)')),
                ]),
              ),
            ),
            actions: <Widget>[
              if (w != null)
                TextButton(
                  onPressed: () async {
                    if (await confirm(ctx, 'سند این سوخت حذف (یا اگر قطعی است، معکوس) می‌شود. ادامه می‌دهید؟') && ctx.mounted) {
                      Navigator.pop(ctx, false);
                      _call('adjust.writeoff_delete', <String, dynamic>{'id': w['id']}, done: 'حذف شد');
                    }
                  },
                  child: const Text('حذف', style: TextStyle(color: Colors.red)),
                ),
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('انصراف')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('ثبت')),
            ],
          ),
        ),
      ),
    );
    if (save == true) {
      await _call('adjust.writeoff_save', <String, dynamic>{
        if (w != null) 'id': w['id'],
        'kind': kind,
        'date': date,
        'tafsili_id': taf,
        'amount': rialOf(amount.text),
        'note': note.text.trim(),
      }, done: 'سند ثبت شد');
    }
    amount.dispose();
    note.dispose();
  }

  Widget _dateTile(String label, String iso, ValueChanged<String> onPick) => ListTile(
        contentPadding: EdgeInsets.zero,
        dense: true,
        title: Text(label, style: const TextStyle(fontSize: 12)),
        subtitle: Text(_jd(iso)),
        trailing: const Icon(Icons.calendar_today_outlined, size: 18),
        onTap: () async {
          final DateTime? d = await pickDate(context, initial: DateTime.tryParse(iso) ?? DateTime.now());
          if (d != null) onPick(_iso(d));
        },
      );

  Widget _accTile(String label, int id, String none, ValueChanged<int> onPick) => ListTile(
        contentPadding: EdgeInsets.zero,
        dense: true,
        title: Text(label, style: const TextStyle(fontSize: 12)),
        subtitle: Text(_accName(id, none: none)),
        trailing: const Icon(Icons.account_tree_outlined, size: 18),
        onTap: () async {
          final int? x = await _pickAccount(label, noneLabel: none);
          if (x != null) onPick(x);
        },
      );

  Widget _tafTile(String label, int id, ValueChanged<int> onPick) => ListTile(
        contentPadding: EdgeInsets.zero,
        dense: true,
        title: Text(label, style: const TextStyle(fontSize: 12)),
        subtitle: Text(_tafName(id)),
        trailing: const Icon(Icons.person_outline, size: 18),
        onTap: () async {
          final int? x = await _pickTafsili(label);
          if (x != null) onPick(x);
        },
      );

  /* ---------------- sections ---------------- */

  Widget _section({required String title, required String help, required List<Widget> children, VoidCallback? onAdd, String? total}) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
          Row(children: <Widget>[
            Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.bold))),
            if (onAdd != null && _canEdit && _open) IconButton(tooltip: 'افزودن', onPressed: _busy ? null : onAdd, icon: const Icon(Icons.add_circle_outline)),
          ]),
          Text(help, style: TextStyle(fontSize: 11, color: Colors.grey.shade700)),
          const SizedBox(height: 4),
          ...children,
          if (total != null) Align(alignment: AlignmentDirectional.centerEnd, child: Text(total, style: const TextStyle(fontWeight: FontWeight.bold))),
        ]),
      ),
    );
  }

  Widget _assets() {
    final List<Map<String, dynamic>> rows = _list(_d!['assets']);
    return _section(
      title: 'استهلاک دارایی‌های ثابت',
      help: 'بدهکار هزینه استهلاک، بستانکار استهلاک انباشته؛ خط مستقیم به نسبت روز تا پایان سال (یا تاریخ فروش).',
      onAdd: () => _assetDialog(),
      total: 'استهلاک امسال: ${_m(((_d!['totals'] as Map)['dep_year']))}',
      children: <Widget>[
        if (rows.isEmpty) const Text('دارایی ثابتی ثبت نشده است.'),
        for (final Map<String, dynamic> a in rows)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            onTap: _canEdit ? () => _assetDialog(a) : null,
            title: Text('${a['name']}${a['dispose_date'] == null ? '' : ' (فروخته‌شده ${_jd(a['dispose_date'])})'}'),
            subtitle: Text('خرید ${_jd(a['acquire_date'])} · بها ${_m(a['cost'])} · عمر ${toFaDigits('${a['life_months']}')} ماه · '
                'استهلاک انباشتهٔ پایان سال ${_m(a['accum_end'])} · ارزش دفتری ${_m(a['book_value_end'])}'),
            trailing: Text(_m(a['dep_year']), style: const TextStyle(fontWeight: FontWeight.bold)),
          ),
      ],
    );
  }

  Widget _items(String kind) {
    final bool prepaid = kind == 'prepaid';
    final List<Map<String, dynamic>> rows = _list(_d![prepaid ? 'prepaid' : 'accruals']);
    final Map<String, dynamic> t = Map<String, dynamic>.from(_d!['totals'] as Map);
    return _section(
      title: prepaid ? 'پیش‌پرداخت هزینه‌ها' : 'هزینه‌های پرداختنی (معوق)',
      help: prepaid
          ? 'سهم منقضی‌شدهٔ امسال: بدهکار هزینه، بستانکار پیش‌پرداخت هزینه‌ها.'
          : 'هزینهٔ امسال که تا پایان سال پرداخت نشده: بدهکار هزینه، بستانکار هزینه‌های پرداختنی. پرداخت سال بعد به همین حساب بدهکار می‌شود.',
      onAdd: () => _itemDialog(kind),
      total: '${prepaid ? 'هزینهٔ امسال' : 'جمع'}: ${_m(prepaid ? t['prepaid_year'] : t['accrual_year'])}',
      children: <Widget>[
        if (rows.isEmpty) const Text('قلمی ثبت نشده است.'),
        for (final Map<String, dynamic> it in rows)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            onTap: _canEdit && _open ? () => _itemDialog(kind, it) : null,
            title: Text('${it['name']}'),
            subtitle: Text(<String>[
              'مبلغ ${_m(it['amount'])}',
              if (prepaid) '${_jd(it['start_date'])} تا ${_jd(it['end_date'])}',
              if (prepaid) 'مانده برای سال‌های بعد ${_m(it['remaining_end'])}',
              _accName(_i(it['account_id']), none: 'هزینه‌های عمومی'),
              if (!prepaid && _i(it['tafsili_id']) > 0) _tafName(_i(it['tafsili_id'])),
            ].join(' · ')),
            trailing: Text(_m(prepaid ? it['share_year'] : it['amount']), style: const TextStyle(fontWeight: FontWeight.bold)),
          ),
        if (!prepaid) _reverseSwitch(),
      ],
    );
  }

  /// v126 — سند عکس (برگشتی) هزینه‌های پرداختنی در روز اول سال بعد (کتاب، فصل ۴؛ اختیاری).
  Widget _reverseSwitch() {
    final bool on = _d!['reverse_accruals'] == true;
    final Map<String, dynamic>? next = _d!['next_year'] == null ? null : Map<String, dynamic>.from(_d!['next_year'] as Map);
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      dense: true,
      value: on,
      onChanged: !_canEdit || !_open || _busy
          ? null
          : (bool v) => _call('adjust.fy_save', <String, dynamic>{'fiscal_year_id': _fy, 'reverse_accruals': v ? 1 : 0},
              done: v ? 'با «ثبت سندهای تعدیلی» سند عکس صادر می‌شود' : 'با «ثبت سندهای تعدیلی» سند عکس حذف می‌شود'),
      title: const Text('سند عکس در روز اول سال بعد'),
      subtitle: Text(
        next == null
            ? 'سال مالی بعد هنوز تعریف نشده است؛ سند عکس پس از تعریف آن صادر می‌شود.'
            : 'بدهکار هزینه‌های پرداختنی، بستانکار هزینه، به تاریخ ${_jd(next['start_date'])} (سال ${next['name']}). پرداخت سال بعد را می‌توان مثل یک هزینهٔ عادی ثبت کرد.',
        style: const TextStyle(fontSize: 11),
      ),
    );
  }

  Widget _doubtful() {
    final Map<String, dynamic> dd = Map<String, dynamic>.from(_d!['doubtful'] as Map);
    final int ar = _i(dd['ar_balance']);
    return _section(
      title: 'ذخیره مطالبات مشکوک‌الوصول',
      help: 'روش ذخیره: ماندهٔ ذخیره به مبلغ هدف می‌رسد (بدهکار هزینه مطالبات مشکوک‌الوصول، بستانکار ذخیره). '
          'طلب وصول‌نشدنی یک مشتری را با «سوخت مطالبات» از محل همین ذخیره حذف کنید.',
      children: <Widget>[
        Text('ماندهٔ بدهکاران در پایان سال: ${_m(ar)} · ماندهٔ فعلی ذخیره: ${_m(dd['allowance_now'])}'),
        const SizedBox(height: 6),
        Row(children: <Widget>[
          Expanded(
            child: TextField(
              controller: _target,
              enabled: _canEdit && _open,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: 'ماندهٔ هدف ذخیره (${Fmt.unitLabel()})', helperText: 'خالی = سند ذخیره صادر نشود'),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 90,
            child: TextField(
              controller: _pct,
              enabled: _canEdit && _open,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'درصد'),
              onChanged: (String s) {
                final double? p = double.tryParse(toEnDigits(s.trim()));
                if (p != null) _target.text = rialText((ar * p / 100).round());
              },
            ),
          ),
          const SizedBox(width: 8),
          if (_canEdit && _open)
            FilledButton.tonal(
              onPressed: _busy ? null : () => _call('adjust.allowance_save', <String, dynamic>{'fiscal_year_id': _fy, 'target': _target.text.trim().isEmpty ? null : rialOf(_target.text)}),
              child: const Text('ذخیره'),
            ),
        ]),
        if (dd['target'] != null && _i(dd['delta']) != 0)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('${_i(dd['delta']) > 0 ? 'افزایش' : 'کاهش'} ذخیره با ثبت سند: ${_m(_i(dd['delta']).abs())}', style: TextStyle(color: Colors.orange.shade900)),
          ),
        // v126: write-offs and recoveries of the year
        const Divider(),
        Row(children: <Widget>[
          const Expanded(child: Text('سوخت و برگشت مطالبات امسال', style: TextStyle(fontWeight: FontWeight.w600))),
          if (_canEdit)
            TextButton.icon(onPressed: _busy ? null : () => _writeoffDialog(), icon: const Icon(Icons.remove_circle_outline, size: 18), label: const Text('سوخت مطالبات')),
        ]),
        if (_list(_d!['writeoffs']).isEmpty) const Text('سندی ثبت نشده است.', style: TextStyle(fontSize: 12)),
        for (final Map<String, dynamic> w in _list(_d!['writeoffs']))
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            onTap: _canEdit ? () => _writeoffDialog(w) : null,
            leading: Icon(w['kind'] == 'recovery' ? Icons.undo : Icons.money_off, size: 20),
            title: Text('${w['kind'] == 'recovery' ? 'برگشت' : 'سوخت'} · ${w['party']}'),
            subtitle: Text('${_jd(w['date'])}${'${w['note'] ?? ''}'.isEmpty ? '' : ' · ${w['note']}'}'),
            trailing: Text(_m(w['amount']), style: const TextStyle(fontWeight: FontWeight.bold)),
          ),
      ],
    );
  }

  Widget _vouchers() {
    final Map<String, dynamic> vs = Map<String, dynamic>.from(_d!['vouchers'] as Map? ?? <String, dynamic>{});
    final Map<String, dynamic> fy = Map<String, dynamic>.from(_d!['fiscal_year'] as Map);
    return _section(
      title: 'اسناد تعدیلی',
      help: 'همه به تاریخ پایان سال (${_jd(fy['end_date'])}) صادر می‌شوند. سند قطعی دوباره نوشته نمی‌شود: سند معکوس و سند تازه می‌گیرد.',
      children: <Widget>[
        for (final MapEntry<String, String> e in kAdjVoucherFa.entries)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(e.value),
            subtitle: Text(vs[e.key] == null
                ? 'ثبت نشده'
                : 'سند ${(vs[e.key] as Map)['number'] == null ? 'پیش‌نویس' : faNum(_i((vs[e.key] as Map)['number']), dec: 0)} · ${voucherStatusFa((vs[e.key] as Map)['status'])}'),
            trailing: vs[e.key] == null ? null : const Icon(Icons.chevron_left),
            onTap: vs[e.key] == null
                ? null
                : () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => VoucherDetailScreen(id: _i((vs[e.key] as Map)['id'])))).then((_) => _load()),
          ),
        if (vs['adj_accrual_rev'] != null) // v126
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: const Text('سند عکس هزینه‌های پرداختنی (اول سال بعد)'),
            subtitle: Text('سند ${(vs['adj_accrual_rev'] as Map)['number'] == null ? 'پیش‌نویس' : faNum(_i((vs['adj_accrual_rev'] as Map)['number']), dec: 0)} · ${voucherStatusFa((vs['adj_accrual_rev'] as Map)['status'])}'),
            trailing: const Icon(Icons.chevron_left),
            onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => VoucherDetailScreen(id: _i((vs['adj_accrual_rev'] as Map)['id'])))).then((_) => _load()),
          ),
        if (_canEdit && _open)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: FilledButton.icon(
              onPressed: _busy ? null : () => _call('adjust.post', <String, dynamic>{'fiscal_year_id': _fy}, done: 'سندهای تعدیلی ثبت شد'),
              icon: const Icon(Icons.playlist_add_check),
              label: const Text('ثبت / به‌روزرسانی سندهای تعدیلی'),
            ),
          ),
        if (!_open) const Text('سال مالی بسته است؛ فقط مشاهده.', style: TextStyle(color: Colors.red)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('سندهای تعدیلی پایان دوره', style: TextStyle(fontSize: 16)),
          actions: <Widget>[IconButton(tooltip: 'تازه‌سازی', onPressed: _busy ? null : _load, icon: const Icon(Icons.refresh)), const GuideButton('adjustments')],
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
            ]),
          ),
          if (_error != null) Padding(padding: const EdgeInsets.all(12), child: Text(_error!, style: const TextStyle(color: Colors.red))),
          Expanded(
            child: _d == null
                ? const SizedBox.shrink()
                : ListView(padding: const EdgeInsets.all(8), children: <Widget>[
                    _assets(),
                    _items('prepaid'),
                    _items('accrual'),
                    _doubtful(),
                    _vouchers(),
                  ]),
          ),
        ]),
      ),
    );
  }
}
