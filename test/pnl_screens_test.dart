import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pesteh_bazar/pnl_analysis_ui.dart';
import 'package:pesteh_bazar/pnl_center_ui.dart';
import 'package:pesteh_bazar/pnl_model.dart';

// v104 — دود‌آزمون صفحه‌ها با نمونهٔ واقعی پاسخ سرور، در تم روشن و تیره و اندازهٔ گوشی و دسکتاپ (بدون خطای چیدمان/نمودار).

PnlSuite _suite() {
  final Map<String, dynamic> j = jsonDecode(File('test/fixtures/pnl_suite_sample.json').readAsStringSync()) as Map<String, dynamic>;
  j['kg'] = <String, dynamic>{
    'group': 'type',
    'rows': <Map<String, dynamic>>[
      <String, dynamic>{'label': 'اکبری', 'kg': 1200.0, 'sales': 400000, 'cogs': 250000, 'gm': 150000, 'gm_pct': 37.5, 'gm_kg': 125},
      <String, dynamic>{'label': 'فندقی', 'kg': 800.0, 'sales': 140000, 'cogs': 110000, 'gm': 30000, 'gm_pct': 21.4, 'gm_kg': 38},
    ],
    'kg': 2000.0,
    'sales': 540000,
    'cogs': 360000,
    'gm': 180000,
    'gm_pct': 33.3,
    'gm_kg': 90,
  };
  return PnlSuite.fromJson(j);
}

Future<void> _pump(WidgetTester t, Widget w, {required bool dark, required Size size}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(theme: dark ? ThemeData(brightness: Brightness.dark, useMaterial3: true) : ThemeData(useMaterial3: true), home: w));
  await t.pumpAndSettle();
}

void main() {
  for (final bool dark in <bool>[false, true]) {
    for (final Size size in <Size>[const Size(420, 900), const Size(1400, 1000)]) {
      final String tag = '${dark ? 'تیره' : 'روشن'} ${size.width.toInt()}';

      testWidgets('مرکز سود و زیان: همهٔ زبانه‌ها، خلاصه و تفصیلی ($tag)', (WidgetTester t) async {
        await _pump(t, PnlCenterScreen(preset: _suite()), dark: dark, size: size);
        expect(find.text('مرکز سود و زیان'), findsOneWidget);
        expect(find.textContaining('همهٔ کنترل‌ها درست'), findsNothing); // یک هشدار پیش‌نویس دارد
        expect(find.textContaining('هشدار'), findsWidgets);
        for (final String tab in <String>['سود و زیان', 'سود و زیان ارز', 'ترازنامه', 'مراکز هزینه', 'کنترل‌ها']) {
          await t.tap(find.widgetWithText(Tab, tab).first);
          await t.pumpAndSettle();
          if (tab != 'کنترل‌ها') {
            await t.tap(find.descendant(of: find.byType(SegmentedButton<bool>), matching: find.text('تفصیلی')));
            await t.pumpAndSettle();
            await t.tap(find.descendant(of: find.byType(SegmentedButton<bool>), matching: find.text('خلاصه')));
            await t.pumpAndSettle();
          }
        }
        expect(t.takeException(), isNull);
      });

      testWidgets('صفحهٔ تحلیل: نمودارها و شاخص‌ها ($tag)', (WidgetTester t) async {
        await _pump(t, PnlAnalysisScreen(preset: _suite()), dark: dark, size: size);
        expect(find.text('تحلیل سود و زیان'), findsOneWidget);
        expect(find.text('نکته‌های تصمیم‌گیری'), findsOneWidget);
        await t.drag(find.byType(ListView).first, const Offset(0, -6000));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
      });
    }
  }
}
