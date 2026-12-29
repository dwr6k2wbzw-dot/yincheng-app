// 第 3 批「客人會遇到的」（老闆 2026-12-24、ops 0362）：改公休、時段、營業時間會落空哪些已經訂好的客人（B-14），
// 什麼時候可以寄信（B-22），新店當天訂位收到幾點（A-08），匯入檔案裡半夜的客人是哪一晚（B-16）。
// 人名都是虛構的。
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/booked_impact.dart';
import 'package:yincheng_ops/data/booking_import.dart';
import 'package:yincheng_ops/data/onboarding.dart';
import 'package:yincheng_ops/data/reservation_models.dart';
import 'package:yincheng_ops/data/store_hours.dart';
import 'package:yincheng_ops/services/reservation_xlsx.dart';

// 2026-12-28 是週一
final _mon = DateTime(2026, 12, 28), _tue = DateTime(2026, 12, 29);
final _now = DateTime.utc(2026, 12, 24, 15); // 台北牆上時鐘

Reservation _r(String name, DateTime date, String time,
        {String status = 'confirmed', String? email = 'a@example.com', bool walkIn = false, String? emailError, String? guestMail, bool sent = false, String phone = ''}) =>
    Reservation(
        id: name, date: date, time: time, party: 2, name: name, phone: phone, email: email, status: status, source: 'app',
        walkIn: walkIn, emailError: emailError, guestMail: guestMail, guestMailSent: sent, createdAt: DateTime(2026, 12, 1));

const _slots = ['18:00', '19:00', '20:00', '00:30'];
const _open = OpenPlan(closed: {}, slots: _slots);

List<String> _hit(List<Reservation> all, {OpenPlan before = _open, required OpenPlan after, List<ReservationSpecialDay> special = const []}) =>
    [for (final r in bookedImpact(all, before: before, after: after, special: special, taipeiWallNow: _now)) r.name];

void main() {
  group('改了之後，哪些客人會落空', () {
    test('週一改公休：週一的都算；已取消、現場客、已經過了的不算', () {
      final all = [
        _r('一早', _mon, '18:00'),
        _r('一晚', _mon, '00:30'),
        _r('週二', _tue, '18:00'),
        _r('取消了', _mon, '19:00', status: 'cancelled'),
        _r('現場', _mon, '19:00', walkIn: true),
        _r('上週一', DateTime(2026, 12, 21), '18:00'),
      ];
      expect(_hit(all, after: const OpenPlan(closed: {1}, slots: _slots)), ['一早', '一晚']);
    });

    test('那天本來就不開放（公休、包場）的不再問；那天另外設成開放的照開放', () {
      final all = [_r('一', _mon, '18:00')];
      const closed = OpenPlan(closed: {1}, slots: _slots);
      expect(_hit(all, before: closed, after: const OpenPlan(closed: {1, 2}, slots: _slots)), isEmpty, reason: '本來就公休');
      expect(_hit(all, after: closed, special: [ReservationSpecialDay(day: _mon, closed: true)]), isEmpty, reason: '那天本來就包場');
      expect(_hit(all, after: closed, special: [ReservationSpecialDay(day: _mon, note: '跨年照開')]), isEmpty, reason: '那天另外設成開放');
    });

    test('拿掉時段：只算訂在那個時段的；某個星期另外設的照那一天', () {
      final all = [_r('一', _mon, '20:00'), _r('二', _tue, '20:00'), _r('二早', _tue, '18:00')];
      const cut = OpenPlan(closed: {}, slots: ['18:00', '19:00', '00:30']);
      expect(_hit(all, after: cut), ['一', '二']);
      expect(_hit(all, after: const OpenPlan(closed: {}, slots: ['18:00', '19:00', '00:30'], weekdaySlots: {2: _slots})), ['一']);
    });

    test('縮短營業時間：不在時段清單裡的電話訂位才看營業時間；過半夜的算那一晚', () {
      const h = StoreHours(open: '18:00', close: '02:00'), short = StoreHours(open: '18:00', close: '20:00');
      const before = OpenPlan(closed: {}, slots: _slots, hours: h), after = OpenPlan(closed: {}, slots: _slots, hours: short);
      final all = [
        _r('20:15', _mon, '20:15'),
        _r('01:15', _mon, '01:15'),
        _r('18:15', _mon, '18:15'),
        _r('時段', _mon, '20:00'),
        _r('本來就在外面', _mon, '12:00'),
      ];
      expect(_hit(all, before: before, after: after), ['20:15', '01:15'], reason: '20:00 還在時段清單裡（店家選了「留著」）');
    });

    test('照到店先後排：半夜的排在那一晚最後', () {
      final all = [_r('隔天', _tue, '18:00'), _r('半夜', _mon, '00:30'), _r('八點', _mon, '20:00')];
      expect([for (final r in comingBookings(all, _now)) r.name], ['八點', '半夜', '隔天']);
    });
  });

  test('拿掉了哪幾個時段：照時間排，半夜的在後面；某個星期另外設的也算', () {
    const s = ReservationSettings(
        storeId: 'x', slug: 'x', enabled: true, displayName: 'x', firstSlot: '18:00', lastSlot: '00:30', slotMinutes: 30, maxGuestsPerSlot: 99,
        maxParty: 6, daysAhead: 14, sameDayCutoff: '17:00', slotTimes: _slots, weekdaySlotTimes: {6: ['12:00', '18:00']});
    expect(slotsRemoved(s, _slots, const {6: ['12:00', '18:00']}), isEmpty);
    expect(slotsRemoved(s, const ['19:00'], const {6: ['18:00']}), ['12:00', '18:00', '20:00', '00:30']);
  });

  group('寄信給客人', () {
    test('還沒到、已確認、有留 Email 才寄', () {
      expect(_r('a', _mon, '18:00').canMail(_now), isTrue);
      expect(_r('a', _mon, '18:00', email: null).canMail(_now), isFalse);
      expect(_r('a', _mon, '18:00', email: '').canMail(_now), isFalse);
      expect(_r('a', _mon, '18:00', status: 'cancelled').canMail(_now), isFalse);
      expect(_r('a', _mon, '18:00', walkIn: true).canMail(_now), isFalse);
      expect(_r('a', DateTime(2026, 12, 24), '14:00').canMail(_now), isFalse, reason: '時間過了');
    });

    test('沒寄出去的那一行字：分得出是哪一封；補寄成功就不寫', () {
      expect(_r('a', _mon, '18:00').mailProblem, isNull);
      expect(_r('a', _mon, '18:00', emailError: 'x').mailProblem, '確認信寄送失敗');
      expect(_r('a', _mon, '18:00', emailError: 'x', guestMail: 'cancel', phone: '0912-000-111').mailProblem, '取消通知信沒寄出去，請打電話');
      expect(_r('a', _mon, '18:00', emailError: 'x', guestMail: 'change', phone: '0912-000-111').mailProblem, '更改通知信沒寄出去，請打電話');
      // 沒留電話的不要叫人打電話（全店實測 2026-12-30 C10）
      expect(_r('a', _mon, '18:00', emailError: 'x', guestMail: 'cancel').mailProblem, '取消通知信沒寄出去，請用原本聯絡的方式告訴客人');
      expect(_r('a', _mon, '18:00', guestMail: 'change', sent: true).mailProblem, isNull);
    });

    test('資料庫回的一列讀得懂；還沒有 0362 的欄位時當作沒有', () {
      final row = {
        'id': 'r1', 'slot_date': '2026-12-28', 'slot_time': '18:00:00', 'party_size': 2, 'guest_name': '王 先生', 'guest_phone': '',
        'status': 'cancelled', 'source': 'web', 'created_at': '2026-12-01T00:00:00Z',
      };
      expect([Reservation.fromRow(row).guestMail, Reservation.fromRow(row).guestMailSent], [null, false]);
      final r = Reservation.fromRow({...row, 'guest_mail': {'kind': 'cancel', 'sorry': true}, 'guest_mail_sent_at': '2026-12-24T01:00:00Z'});
      expect([r.guestMail, r.guestMailSent], ['cancel', true]);
      final c = StaffCancelRow.fromRow({'id': 'r1', 'result': 'cancelled', 'mail': 'queued'});
      expect([c.id, c.result, c.mail], ['r1', 'cancelled', 'queued']);
    });

    test('「通知信沒寄出去」的通知照原文，不會被換成改人數的結果', () {
      final r = _r('王 先生', _mon, '18:00');
      expect(reservationNoticeBody('通知信沒寄出去', '王 先生・12/28 18:00・2 位', r), '王 先生・12/28 18:00・2 位');
    });
  });

  test('新店當天訂位收到幾點：最後一個時段前 1 小時，半夜的時段算那一晚最後（A-08）', () {
    expect(suggestedSameDayCutoff(['19:00', '22:00', '20:00']), '21:00');
    expect(suggestedSameDayCutoff(['19:00', '00:30']), '23:30');
    expect(suggestedSameDayCutoff(['19:00', '01:30']), '00:30');
    expect(suggestedSameDayCutoff(['05:30', '11:00'], bizCutoff: 180), '10:00', reason: '早餐店凌晨 3 點換日，05:30 是早上');
    expect(suggestedSameDayCutoff([]), isNull);
  });

  group('匯入：半夜的客人是哪一晚（B-16）', () {
    const night = ImportRow(line: 2, date: '2026-12-28', time: '00:30', party: '2', name: '半夜');
    const noon = ImportRow(line: 3, date: '2026-12-28', time: '12:30', party: '2', name: '中午');

    test('只有換日時間前、日期看得懂的才算半夜的', () {
      const bad = ImportRow(line: 4, date: '下週一', time: '00:30', name: 'x');
      const noTime = ImportRow(line: 5, date: '2026-12-28', time: '晚上', name: 'x');
      const noDay = ImportRow(line: 6, date: '2027-02-30', time: '00:30', name: 'x');
      expect([for (final r in nightRows(const [night, noon, bad, noTime, noDay])) r.line], [2]);
      // 沒有這一天：照原本的字交給預覽說日期不對，不會被算成 3/1（Codex P2）
      expect(applyNightDate(const [noDay], NightDate.calendar, _now).rows.single.date, '2027-02-30');
    });

    test('檔案寫客人到店那天：換成前一晚；寫營業日：照原本', () {
      final a = applyNightDate(const [night, noon], NightDate.calendar, _now);
      expect([for (final r in a.rows) r.date], ['2026-12-27', '2026-12-28']);
      expect(a.rows.first.name, '半夜');
      expect(a.passed, isEmpty);
      expect([for (final r in applyNightDate(const [night, noon], NightDate.bizDay, _now).rows) r.date], ['2026-12-28', '2026-12-28']);
      const newYear = ImportRow(line: 2, date: '2027-01-01', time: '01:00', name: 'x');
      expect(applyNightDate(const [newYear], NightDate.calendar, _now).rows.single.date, '2026-12-31', reason: '跨年');
    });

    test('今天剛過的半夜略過、寫原因；今天之後的照收', () {
      const passed = ImportRow(line: 2, date: '2026-12-24', time: '00:30', name: '早上回家了');
      const next = ImportRow(line: 3, date: '2026-12-25', time: '00:30', name: '今晚');
      final a = applyNightDate(const [passed, next], NightDate.calendar, _now);
      expect([for (final r in a.rows) (r.name, r.date)], [('今晚', '2026-12-24')]);
      expect([for (final p in a.passed) (p.line, p.text)], [(2, '12/24 00:30 已經過了')]);
    });

    test('匯出有一欄寫實際到店日期；自己匯出的檔案匯回來不用再問是哪一晚', () {
      final cells = readXlsxCells(buildReservationsXlsx('示範酒吧', [_r('半夜', _mon, '00:30'), _r('八點', _mon, '20:00')])).cells;
      final at = cells.first.indexOf('實際到店日期');
      expect(at, 11);
      expect({for (final r in cells.skip(1)) r[3]: (r[0], r[at])}, {'八點': ('2026-12-28', '2026-12-28'), '半夜': ('2026-12-28', '2026-12-29')});
      final t = readImportTable(cells);
      expect(t.bizDates, isTrue);
      expect(t.rows.length, 2);
      expect(readImportTable([['日期', '時間', '人數', '姓名'], ['2026-12-28', '00:30', '2', '王']]).bizDates, isFalse);
    });
  });
}
