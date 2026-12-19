// v127: محتوای راهنمای تصویری — گروه «شروع کار» (نمای کلی برنامه)
import 'package:flutter/material.dart';

import 'guide_model.dart';

const List<GuideTopic> kGuideTopicsStart = <GuideTopic>[
  GuideTopic(
    id: 'overview',
    title: 'آشنایی با پسته بازار',
    icon: Icons.school_outlined,
    group: 'شروع کار',
    summary: 'پسته بازار همهٔ کار یک تجارت پسته را در یک جا نگه می‌دارد: خرید از باغدار و فروشنده، نگهداری در انبار، '
        'فراوری (شکست، جداسازی، کوت‌ریزی)، فروش داخلی و صادراتی، حساب طرف‌حساب‌ها، چک و صراف، و در نسخهٔ طلایی حسابداری کامل. '
        'هر سندی که ثبت می‌کنید خودش موجودی انبار و حساب طرف‌حساب را به‌روز می‌کند و نیازی به ثبت دوباره نیست.',
    where: 'همهٔ برنامه',
    flow: <FlowNode>[
      FlowNode('خرید', Icons.shopping_cart_outlined),
      FlowNode('انبار', Icons.warehouse_outlined),
      FlowNode('فراوری', Icons.precision_manufacturing_outlined),
      FlowNode('فروش', Icons.point_of_sale),
      FlowNode('دریافت و پرداخت', Icons.payments_outlined),
      FlowNode('گزارش و حسابداری', Icons.insights_outlined),
    ],
    mock: <MockPart>[
      MockPart.appBar('پسته بازار', actions: <IconData>[Icons.notifications_none, Icons.alarm, Icons.calendar_month], mark: 1),
      MockPart.card('خلاصهٔ امروز', lines: <String>['موجودی انبار، فروش‌های اخیر و سررسیدهای نزدیک'], icon: Icons.dashboard_outlined, mark: 2),
      MockPart.buttonRow(<String>['خرید جدید', 'فروش جدید', 'اسکن بارکد'], mark: 3),
      MockPart.fab('بیشتر', icon: Icons.menu, mark: 4),
      MockPart.chips(<String>['خانه', 'خرید', 'فروش', 'موجودی'], mark: 5),
    ],
    steps: <GuideStep>[
      GuideStep('نوار بالا',
          'زنگ هشدارها، مرکز یادآوری و سال مالی جاری اینجاست. با زدن روی سال مالی می‌توانید سال دیگری را ببینید.',
          icon: Icons.notifications_none, mark: 1),
      GuideStep('صفحهٔ خانه', 'خلاصه‌ای از وضع کار: موجودی، فروش‌ها و سررسیدهای نزدیک. هر کارمند فقط کارت‌هایی را می‌بیند که دسترسی‌اش را دارد.',
          icon: Icons.home_outlined, mark: 2),
      GuideStep('دکمه‌های سریع', 'برای کارهای پرتکرار: ثبت خرید یا فروش تازه و خواندن بارکد بستهٔ پسته.', icon: Icons.bolt, mark: 3),
      GuideStep('منوی «بیشتر»',
          'در گوشی همهٔ بخش‌های دیگر (گزارشات، فراوری، طرف‌حساب‌ها، چک، حسابداری، تنظیمات و «راهنمای برنامه») در این منو هستند. '
              'در ویندوز همین فهرست همیشه در منوی کناری دیده می‌شود.',
          icon: Icons.menu, mark: 4),
      GuideStep('زبانه‌های پایین', 'چهار بخش اصلی: خانه، خرید، فروش و موجودی. هر زبانه فقط برای کسی دیده می‌شود که دسترسی آن را دارد.',
          icon: Icons.tab, mark: 5),
      GuideStep('راهنمای هر صفحه', 'در بالای بیشتر صفحه‌ها دکمهٔ ؟ هست. آن را بزنید تا آموزش همان صفحه با تصویر و گام‌به‌گام باز شود.',
          icon: Icons.help_outline),
    ],
    tips: <String>[
      'ترتیب پیشنهادی برای شروع: مشخصات شرکت ← طرف‌حساب‌ها ← انبارها و انواع پسته ← اولین خرید ← اولین فروش.',
      'برنامه بدون اینترنت هم کار می‌کند؛ اسناد ذخیره می‌شوند و با وصل شدن اینترنت خودکار به سرور فرستاده می‌شوند.',
      'بخش‌های حسابداری (سند، تراز، صورت‌های مالی، ارز و مالیات) فقط در نسخهٔ طلایی دیده می‌شوند.',
    ],
    related: <String>['guide_how', 'home', 'purchases', 'sales', 'inventory', 'parties'],
    keywords: <String>['شروع', 'آموزش', 'معرفی', 'منو'],
  ),
  GuideTopic(
    id: 'guide_how',
    title: 'کار با راهنما',
    icon: Icons.help_outline,
    group: 'شروع کار',
    summary: 'هر بخش راهنما چند قسمت دارد: «مسیر کار» که نشان می‌دهد این بخش کجای کار شماست، '
        '«تصویر نمونهٔ صفحه» با شماره‌های قرمز، «گام‌به‌گام» که هر گام با همان شماره روی تصویر جفت است، '
        'توضیح فیلدها، نکته‌ها، هشدارها و پرسش‌های رایج.',
    where: 'منو ← راهنمای برنامه، یا دکمهٔ ؟ بالای هر صفحه',
    mock: <MockPart>[
      MockPart.appBar('راهنما: خرید', actions: <IconData>[Icons.menu_book_outlined], mark: 1),
      MockPart.card('مسیر کار', lines: <String>['خرید ← انبار ← فروش'], icon: Icons.account_tree_outlined, mark: 2),
      MockPart.card('تصویر نمونهٔ صفحه', lines: <String>['شماره‌های قرمز را بزنید'], icon: Icons.phone_android, mark: 3),
      MockPart.listItem('۱. انتخاب فروشنده', sub: 'توضیح گام', icon: Icons.format_list_numbered, mark: 4),
      MockPart.search('جستجو در راهنما', mark: 5),
    ],
    steps: <GuideStep>[
      GuideStep('همهٔ راهنماها', 'از هر صفحهٔ راهنما با این دکمه به فهرست کامل راهنماها می‌روید.', icon: Icons.menu_book_outlined, mark: 1),
      GuideStep('مسیر کار', 'نمودار کوچکی که نشان می‌دهد کار از کجا شروع می‌شود و به کجا می‌رسد.', icon: Icons.account_tree_outlined, mark: 2),
      GuideStep('تصویر نمونه', 'یک تصویر سادهٔ صفحهٔ واقعی. روی هر شمارهٔ قرمز بزنید تا گام مربوطش پررنگ شود.', icon: Icons.phone_android, mark: 3),
      GuideStep('گام‌ها', 'روی هر گام بزنید تا همان قسمت در تصویر با کادر قرمز نشان داده شود.', icon: Icons.touch_app_outlined, mark: 4),
      GuideStep('جستجو', 'در «راهنمای برنامه» هر واژه‌ای را بنویسید (مثلاً چک، تسعیر، شکست) تا بخش مربوط پیدا شود.', icon: Icons.search, mark: 5),
    ],
    tips: <String>['تصویرها نمونه‌اند و عددهایشان واقعی نیست؛ جای دکمه‌ها و فیلدها مانند صفحهٔ واقعی است.'],
    related: <String>['overview'],
    keywords: <String>['راهنما', 'آموزش', 'کمک', 'help'],
  ),
];
