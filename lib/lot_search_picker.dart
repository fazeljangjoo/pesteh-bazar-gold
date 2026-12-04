// v103: انتخاب لات با جست‌وجو (نام لات/کد، فروشنده، نوع، دسته) برای همهٔ فرم‌های انبار:
// کوت‌ریزی، کارگاه (شکست/تولید/آبخندان)، برون‌سپاری، گزارش خط شکست و … .
// LotPickField جای DropdownButtonFormField می‌نشیند: همان قاب و برچسب، با لمس ⇒ برگهٔ جست‌وجو.
import 'package:flutter/material.dart';

import 'utils.dart';

class LotPickItem<T> {
  const LotPickItem({required this.value, required this.title, this.subtitle = '', this.search = '', this.selectedText});
  final T value;
  final String title;
  final String subtitle;

  /// متن اضافه برای جست‌وجو (کد، فروشنده، نوع، دسته …). عنوان و زیرعنوان خودشان هم جست‌وجو می‌شوند.
  final String search;

  /// متن داخل کادر پس از انتخاب (پیش‌فرض: عنوان).
  final String? selectedText;
}

/// یکسان‌سازی برای جست‌وجو: ی/ک عربی، ارقام فارسی/عربی ⇒ لاتین، فاصله‌ها، حروف کوچک.
String lotSearchNorm(String s) {
  const String fa = '۰۱۲۳۴۵۶۷۸۹', ar = '٠١٢٣٤٥٦٧٨٩';
  final StringBuffer b = StringBuffer();
  for (final int r in s.runes) {
    String ch = String.fromCharCode(r);
    final int i = fa.indexOf(ch), j = ar.indexOf(ch);
    if (i >= 0) ch = '$i';
    if (j >= 0) ch = '$j';
    if (ch == 'ي') ch = 'ی';
    if (ch == 'ك') ch = 'ک';
    if (ch == '‌') ch = ' ';
    b.write(ch);
  }
  return b.toString().toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// هر کلمهٔ عبارت جست‌وجو باید جایی در متن لات باشد.
bool lotSearchMatch(String query, String haystack) {
  final String q = lotSearchNorm(query);
  if (q.isEmpty) return true;
  final String h = lotSearchNorm(haystack);
  return q.split(' ').every((String w) => w.isEmpty || h.contains(w));
}

Future<T?> showLotSearchPicker<T>(BuildContext context, {required String title, required List<LotPickItem<T>> items, T? selected}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (BuildContext ctx) => _LotSearchSheet<T>(title: title, items: items, selected: selected),
  );
}

class _LotSearchSheet<T> extends StatefulWidget {
  const _LotSearchSheet({required this.title, required this.items, this.selected});
  final String title;
  final List<LotPickItem<T>> items;
  final T? selected;

  @override
  State<_LotSearchSheet<T>> createState() => _LotSearchSheetState<T>();
}

class _LotSearchSheetState<T> extends State<_LotSearchSheet<T>> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final List<LotPickItem<T>> shown =
        widget.items.where((LotPickItem<T> e) => lotSearchMatch(_q, '${e.title} ${e.subtitle} ${e.search}')).toList();
    final double h = MediaQuery.of(context).size.height;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(
        height: h * 0.8,
        child: Column(children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
            child: Row(children: <Widget>[
              Expanded(child: Text(widget.title, style: Theme.of(context).textTheme.titleMedium)),
              IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: TextField(
              autofocus: true,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'جست‌وجو: نام لات، فروشنده، نوع یا دسته',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: (String v) => setState(() => _q = v),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 2),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text(toFaDigits('${shown.length} لات'), style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor)),
            ),
          ),
          Expanded(
            child: shown.isEmpty
                ? const Center(child: Text('لاتی پیدا نشد'))
                : ListView.separated(
                    itemCount: shown.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (BuildContext c, int i) {
                      final LotPickItem<T> e = shown[i];
                      final bool sel = widget.selected != null && e.value == widget.selected;
                      return ListTile(
                        selected: sel,
                        title: Text(e.title, overflow: TextOverflow.ellipsis),
                        subtitle: e.subtitle.isEmpty ? null : Text(e.subtitle, style: const TextStyle(fontSize: 12), maxLines: 2, overflow: TextOverflow.ellipsis),
                        trailing: sel ? const Icon(Icons.check) : null,
                        onTap: () => Navigator.pop(context, e.value),
                      );
                    },
                  ),
          ),
        ]),
      ),
    );
  }
}

/// کادر انتخاب لات با جست‌وجو؛ هم‌شکل DropdownButtonFormField (برچسب، قاب، اعتبارسنجی).
class LotPickField<T> extends StatelessWidget {
  const LotPickField({
    super.key,
    required this.label,
    required this.items,
    required this.value,
    required this.onChanged,
    this.validator,
    this.enabled = true,
    this.sheetTitle,
  });

  final String label;
  final List<LotPickItem<T>> items;
  final T? value;
  final ValueChanged<T?>? onChanged;
  final String? Function(T?)? validator;
  final bool enabled;
  final String? sheetTitle;

  @override
  Widget build(BuildContext context) {
    LotPickItem<T>? cur;
    for (final LotPickItem<T> e in items) {
      if (value != null && e.value == value) {
        cur = e;
        break;
      }
    }
    final bool on = enabled && onChanged != null;
    return FormField<T>(
      key: ValueKey<Object?>('lpf-$value-${items.length}'),
      initialValue: cur?.value,
      validator: validator,
      builder: (FormFieldState<T> st) => InkWell(
        onTap: !on
            ? null
            : () async {
                final T? v = await showLotSearchPicker<T>(context, title: sheetTitle ?? label, items: items, selected: cur?.value);
                if (v == null) return;
                st.didChange(v);
                onChanged!(v);
              },
        child: InputDecorator(
          isEmpty: cur == null,
          decoration: InputDecoration(
            labelText: label,
            border: const OutlineInputBorder(),
            enabled: on,
            errorText: st.errorText,
            suffixIcon: const Icon(Icons.search),
          ),
          child: cur == null
              ? const SizedBox(height: 20)
              : Text(cur.selectedText ?? cur.title, overflow: TextOverflow.ellipsis, maxLines: 1),
        ),
      ),
    );
  }
}
