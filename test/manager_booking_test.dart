// 店長也能改訂位設定、特殊日期、營業時間與公休、訂位頁的樣子（老闆 2026-12-25，ops 0374）：規則和說明的字。
// 兩家店、公版都跑得過；畫面在 manager_booking_browser.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/booking_profile.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/help_topics.dart';
import 'package:yincheng_ops/data/member_perms.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/reservation_models.dart';

Future<DemoRepository> _as(String who) async {
  final repo = DemoRepository();
  await repo.signIn('$who@demo', 'x');
  return repo;
}

Matcher _denied(String text) => throwsA(predicate((e) => '$e'.contains(text), '擋下來，寫「$text」'));

void main() {
  test('訂位設定那一頁的每一欄店長都存得進去；店名、地址、電話、網址不行', () async {
    final repo = await _as('manager');
    // App 存檔送的就是這些欄位（資料庫 app.reservation_settings_guard 的 k_page 同一份，多一欄兩邊要一起加）
    final s = (await repo.reservationSettings('yc'))!;
    expect(bookingSettingsRow(s).keys.toSet(), bookingSettingsNames.keys.toSet());
    await repo.saveReservationSettings('yc', {'enabled': false, 'days_ahead': 9, 'max_party': 7});
    final now = (await repo.reservationSettings('yc'))!;
    expect((now.enabled, now.daysAhead, now.maxParty), (false, 9, 7));
    for (final (k, v) in [('display_name', '假店名'), ('address', '假地址'), ('phone', '0900000000'), ('slug', 'stolen')]) {
      await expectLater(repo.saveReservationSettings('yc', {'days_ahead': 1, k: v}), _denied('只有老闆能改'), reason: k);
    }
    expect((await repo.reservationSettings('yc'))!.daysAhead, 9, reason: '一起送的也沒存');
    await repo.setTodayWebOff('yc', true); // 今天先不收照舊可以
    expect((await repo.reservationSettings('yc'))!.webOffOnDay(bizToday()), isTrue);
  });

  test('營業時間與公休：店長可以、正職不行', () async {
    final mgr = await _as('manager');
    final h = await mgr.setStoreHours('yc', closed: [2], open: '17:00', close: '01:00');
    expect((h.closed.join(), h.open, h.close), ('2', '17:00', '01:00'));
    final staff = await _as('staff');
    await expectLater(staff.setStoreHours('yc', closed: [3]), _denied('只有老闆、店長'));
    await expectLater(staff.saveReservationSettings('yc', {'days_ahead': 1}), _denied('只有老闆、店長'));
    await expectLater(staff.saveBookingProfile('yc', const BookingProfile()), _denied('只有老闆、店長'));
  });

  test('訂位頁的樣子：店長改得到；公版的中文大標、簡稱就是店名，店長改不到', () async {
    final repo = await _as('manager');
    final p = (await repo.bookingProfile('yc'))!;
    BookingProfile next({Map<String, String>? title, Map<String, String>? shortName}) => BookingProfile(
        langs: p.langs, title: title ?? p.title, shortName: shortName ?? p.shortName, intro: const {'zh': '新的介紹'}, theme: p.theme);
    await repo.saveBookingProfile('yc', next(title: {...p.title, 'en': 'New'}));
    expect((await repo.bookingProfile('yc'))!.intro['zh'], '新的介紹');
    for (final bad in [next(title: {...p.title, 'zh': '假店名'}), next(shortName: {'zh': '假簡稱'})]) {
      if (AppConfig.selfSignup) {
        await expectLater(repo.saveBookingProfile('yc', bad), _denied('店名只有老闆能改'));
      } else {
        await repo.saveBookingProfile('yc', bad); // 兩家店的大標不等於店名，就在那一頁改
      }
    }
  });

  test('老闆看得懂：店長的「訂位」開關還管訂位設定、營業時間；別的身分照舊', () {
    final a = permArea('reservations')!;
    expect(a.textFor(true, role: Role.manager), '看得到訂位，可以登記、修改，也能改訂位設定、營業時間');
    expect(a.textFor(false, role: Role.manager), '看不到訂位，也不能改訂位設定、營業時間');
    expect(a.textFor(true, pos: true, role: Role.manager), '可以點單、收錢、看單，也能改營業時間');
    for (final r in [null, Role.staff, Role.parttime]) {
      expect(a.textFor(true, role: r), '看得到訂位，可以登記、修改');
    }
    expect(permArea('stock')!.textFor(true, role: Role.manager), '可以盤點、管理品項');
  });

  test('App 說明：這幾頁寫老闆、店長都能改', () {
    String faq(String q) => helpFaq.firstWhere((f) => f.$1 == q).$2;
    expect(faq('訂位的時段、名額在哪裡改？可以暫停線上訂位嗎？'), allOf(contains('訂位設定」（老闆、店長）'), contains('店長按了都會通知老闆')));
    expect(faq('訂位頁的 logo、封面照、介紹怎麼換？'), contains('（老闆、店長）'));
    expect(faq('營業時間、公休在哪裡改？'), contains('老闆、店長能改'));
    expect(faq('資料誰看得到？'), contains('改訂位設定和營業時間'));
  });
}
