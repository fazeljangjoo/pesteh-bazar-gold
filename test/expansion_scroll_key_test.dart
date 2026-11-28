import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// v96: کارتکس — بستن و باز کردن ردیفِ ExpansionTile که جدول افقی دارد نباید خطا بدهد (صفحهٔ خاکستری).
/// ExpansionTile باز/بسته را با کلید خودش در PageStorage می‌نویسد (bool)؛ اسکرول داخلش بدون کلید جدا همان شناسه را
/// می‌گرفت و موقعیت (double) را از همان‌جا می‌خواند.
Widget _tile(String k, {required bool scrollKey}) => Card(
      child: ExpansionTile(
        key: PageStorageKey<String>(k),
        initiallyExpanded: true,
        title: Text('t$k'),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          SingleChildScrollView(
            key: scrollKey ? const PageStorageKey<String>('hscroll') : null,
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 560),
              child: DataTable(
                columns: const <DataColumn>[DataColumn(label: Text('a')), DataColumn(label: Text('b'), numeric: true)],
                rows: <DataRow>[for (int i = 0; i < 5; i++) DataRow(cells: <DataCell>[DataCell(Text('x$i')), DataCell(Text('$i'))])],
              ),
            ),
          ),
        ],
      ),
    );

Future<Object?> _toggleTwice(WidgetTester t, {required bool scrollKey}) async {
  await t.pumpWidget(MaterialApp(home: Scaffold(body: ListView(children: <Widget>[_tile('a', scrollKey: scrollKey), _tile('b', scrollKey: scrollKey)]))));
  await t.tap(find.text('ta'));
  await t.pumpAndSettle();
  await t.tap(find.text('ta'));
  await t.pumpAndSettle();
  return t.takeException();
}

void main() {
  testWidgets('without its own key the scroll view crashes on re-expand (the bug)', (WidgetTester t) async {
    expect(await _toggleTwice(t, scrollKey: false), isA<TypeError>());
  });

  testWidgets('with its own key collapse and expand work', (WidgetTester t) async {
    expect(await _toggleTwice(t, scrollKey: true), isNull);
    expect(find.text('x0'), findsWidgets);
  });
}
