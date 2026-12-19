// v127: مدل دادهٔ «راهنمای تصویری» — هر بخش برنامه یک GuideTopic دارد.
// محتوای هر بخش در فایل‌های guide_topics_*.dart نوشته شده و صفحهٔ نمایش در guide.dart است.
import 'package:flutter/material.dart';

/// نوع هر جزء در «تصویر نمونهٔ صفحه» (ماکت ساده‌ای از ظاهر واقعی صفحه)
enum MockKind { appBar, tabs, search, field, fieldRow, listItem, card, button, buttonRow, chips, total, fab, note, table }

/// یک جزء از تصویر نمونهٔ صفحه. [mark] شمارهٔ گامی است که این جزء را توضیح می‌دهد
/// (دایرهٔ شماره‌دار کنار جزء نشان داده می‌شود و با انتخاب آن گام، جزء پررنگ می‌شود).
class MockPart {
  final MockKind kind;
  final String label;
  final String? sub;
  final String? trailing;
  final IconData? icon;
  final List<String> items;
  final List<IconData> icons;
  final int? mark;
  final bool filled;

  /// سطرهای جدول (هر سطر با «|» جدا شده)
  final List<String> rows;

  const MockPart._(this.kind, this.label,
      {this.sub,
      this.trailing,
      this.icon,
      this.items = const <String>[],
      this.icons = const <IconData>[],
      this.rows = const <String>[],
      this.mark,
      this.filled = false});

  /// نوار بالای صفحه با عنوان و آیکن‌های سمت چپ
  const MockPart.appBar(String title, {List<IconData> actions = const <IconData>[], int? mark})
      : this._(MockKind.appBar, title, icons: actions, mark: mark);

  /// زبانه‌ها (تب‌ها)؛ اولی فعال نشان داده می‌شود
  const MockPart.tabs(List<String> tabs, {int? mark}) : this._(MockKind.tabs, '', items: tabs, mark: mark);

  /// کادر جستجو
  const MockPart.search(String hint, {int? mark}) : this._(MockKind.search, hint, mark: mark);

  /// یک فیلد ورود اطلاعات. [hint] مقدار نمونه داخل فیلد است.
  const MockPart.field(String label, {String? hint, IconData? icon, int? mark})
      : this._(MockKind.field, label, sub: hint, icon: icon, mark: mark);

  /// چند فیلد کنار هم (فقط برچسب‌ها)
  const MockPart.fieldRow(List<String> labels, {int? mark}) : this._(MockKind.fieldRow, '', items: labels, mark: mark);

  /// یک ردیف فهرست
  const MockPart.listItem(String title, {String? sub, String? trailing, IconData? icon, int? mark})
      : this._(MockKind.listItem, title, sub: sub, trailing: trailing, icon: icon, mark: mark);

  /// کارت با عنوان و چند سطر
  const MockPart.card(String title, {List<String> lines = const <String>[], IconData? icon, int? mark})
      : this._(MockKind.card, title, items: lines, icon: icon, mark: mark);

  /// یک دکمه؛ [filled] دکمهٔ اصلی (پررنگ)
  const MockPart.button(String label, {IconData? icon, bool filled = true, int? mark})
      : this._(MockKind.button, label, icon: icon, filled: filled, mark: mark);

  /// چند دکمه کنار هم
  const MockPart.buttonRow(List<String> labels, {int? mark}) : this._(MockKind.buttonRow, '', items: labels, mark: mark);

  /// برچسب‌های قابل انتخاب (فیلتر، نوع، وضعیت)
  const MockPart.chips(List<String> chips, {int? mark}) : this._(MockKind.chips, '', items: chips, mark: mark);

  /// سطر جمع / خلاصه با مقدار
  const MockPart.total(String label, String value, {int? mark}) : this._(MockKind.total, label, trailing: value, mark: mark);

  /// دکمهٔ شناور پایین صفحه
  const MockPart.fab(String label, {IconData icon = Icons.add, int? mark}) : this._(MockKind.fab, label, icon: icon, mark: mark);

  /// یادداشت یا پیام کوچک داخل صفحه
  const MockPart.note(String text, {int? mark}) : this._(MockKind.note, text, mark: mark);

  /// جدول کوچک: [header] ستون‌ها، [rows] هر سطر با «|» جدا شده
  const MockPart.table(List<String> header, List<String> rows, {int? mark})
      : this._(MockKind.table, '', items: header, rows: rows, mark: mark);
}

/// یک گام آموزشی. [mark] اگر داده شود، با جزء هم‌شمارهٔ تصویر نمونه جفت می‌شود.
class GuideStep {
  final String title;
  final String body;
  final IconData icon;
  final int? mark;
  const GuideStep(this.title, this.body, {this.icon = Icons.touch_app_outlined, this.mark});
}

/// توضیح یک فیلد: نام، معنا و مثال
class GuideField {
  final String name;
  final String what;
  final String? example;
  const GuideField(this.name, this.what, [this.example]);
}

/// یک گره در نمودار جریان کار (مثلاً خرید ← انبار ← فراوری ← فروش)
class FlowNode {
  final String label;
  final IconData icon;
  const FlowNode(this.label, this.icon);
}

class GuideFaq {
  final String q;
  final String a;
  const GuideFaq(this.q, this.a);
}

/// گروه‌های فهرست «راهنمای برنامه» به ترتیب نمایش
const List<String> kGuideGroups = <String>[
  'شروع کار',
  'خرید، فروش و صندوق',
  'انبار و موجودی',
  'فراوری و کارگاه',
  'طرف‌حساب، پول و همکاران',
  'حسابداری و گزارش مالی',
  'ارز',
  'تنظیمات و مدیریت',
];

class GuideTopic {
  /// شناسهٔ یکتا؛ دکمهٔ راهنمای هر صفحه با همین شناسه این بخش را باز می‌کند
  final String id;
  final String title;
  final IconData icon;

  /// یکی از [kGuideGroups]
  final String group;

  /// این بخش برای چیست (یک یا دو پاراگراف کوتاه)
  final String summary;

  /// از کجای برنامه باز می‌شود، مثلاً «منو ← حسابداری ← تراز آزمایشی»
  final String where;

  /// چه کسی می‌بیند (دسترسی لازم یا نسخهٔ طلایی). خالی = همه
  final String? access;

  /// نمودار جریان کار این بخش
  final List<FlowNode> flow;

  /// تصویر نمونهٔ صفحه
  final List<MockPart> mock;

  final List<GuideStep> steps;
  final List<GuideField> fields;
  final List<String> tips;
  final List<String> warnings;
  final List<GuideFaq> faq;

  /// شناسهٔ بخش‌های مرتبط
  final List<String> related;

  /// واژه‌های اضافه برای جستجو
  final List<String> keywords;

  const GuideTopic({
    required this.id,
    required this.title,
    required this.icon,
    required this.group,
    required this.summary,
    required this.where,
    this.access,
    this.flow = const <FlowNode>[],
    this.mock = const <MockPart>[],
    this.steps = const <GuideStep>[],
    this.fields = const <GuideField>[],
    this.tips = const <String>[],
    this.warnings = const <String>[],
    this.faq = const <GuideFaq>[],
    this.related = const <String>[],
    this.keywords = const <String>[],
  });
}
