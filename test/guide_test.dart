// v127: راهنمای تصویری — سازگاری داده‌ها و نمایش بی‌خطای همهٔ صفحه‌ها
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pesteh_bazar/guide.dart';

void main() {
  test('شناسه‌ها یکتا و گروه‌ها معتبرند', () {
    final Set<String> ids = <String>{};
    for (final GuideTopic t in kGuideTopics) {
      expect(ids.add(t.id), isTrue, reason: 'شناسهٔ تکراری: ${t.id}');
      expect(kGuideGroups.contains(t.group), isTrue, reason: '${t.id}: گروه نامعتبر «${t.group}»');
      expect(t.title.trim(), isNotEmpty, reason: t.id);
      expect(t.summary.trim(), isNotEmpty, reason: t.id);
      expect(t.where.trim(), isNotEmpty, reason: t.id);
    }
    expect(kGuideTopics.length, greaterThan(50));
  });

  test('بخش‌های مرتبط وجود دارند', () {
    for (final GuideTopic t in kGuideTopics) {
      for (final String r in t.related) {
        expect(guideTopic(r), isNotNull, reason: '${t.id} → بخش مرتبط ناموجود «$r»');
      }
    }
  });

  test('شمارهٔ هر گام در تصویر نمونه هست و برعکس', () {
    for (final GuideTopic t in kGuideTopics) {
      final Set<int> mockMarks = t.mock.map((MockPart p) => p.mark).whereType<int>().toSet();
      final Set<int> stepMarks = t.steps.map((GuideStep s) => s.mark).whereType<int>().toSet();
      expect(stepMarks.difference(mockMarks), isEmpty, reason: '${t.id}: گام با شماره‌ای که در تصویر نیست');
      expect(mockMarks.difference(stepMarks), isEmpty, reason: '${t.id}: شماره‌ای در تصویر بدون گام');
    }
  });

  testWidgets('مرکز راهنما و همهٔ صفحه‌ها بی‌خطا نمایش داده می‌شوند', (WidgetTester tester) async {
    Widget host(Widget child) => MaterialApp(home: Directionality(textDirection: TextDirection.rtl, child: child));

    await tester.pumpWidget(host(const GuideCenterScreen()));
    expect(find.text('راهنمای برنامه'), findsOneWidget);
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(host(const GuideCenterScreen()));
    await tester.pump();
    expect(tester.takeException(), isNull, reason: 'مرکز راهنما در گوشی');

    for (final Size size in const <Size>[Size(400, 900), Size(1280, 900)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      for (final GuideTopic t in kGuideTopics) {
        await tester.pumpWidget(host(GuideScreen(topic: t)));
        await tester.pump();
        expect(tester.takeException(), isNull, reason: '${t.id} در اندازهٔ $size');
        if (size.width < 900) {
          for (final int m in t.mock.map((MockPart p) => p.mark).whereType<int>()) {
            await tester.pumpWidget(host(Scaffold(body: SingleChildScrollView(child: GuideMockView(parts: t.mock, selected: m)))));
            expect(tester.takeException(), isNull, reason: '${t.id} با گام $m انتخاب‌شده');
          }
        }
      }
    }
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}
