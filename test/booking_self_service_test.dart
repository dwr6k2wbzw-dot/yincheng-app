// 第 6 批「訂位」（ops 0365，2026-12-24）：只關幾個時段（B-26）、至少多久前訂、印訂位表、匯出加桌號和日期（B-29）。
// 人名、電話都是示範資料（虛構）。
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:yincheng_ops/data/booked_impact.dart';
import 'package:yincheng_ops/data/reservation_models.dart';
import 'package:yincheng_ops/data/reservation_sheet.dart';
import 'package:yincheng_ops/data/special_day_plan.dart';
import 'package:yincheng_ops/services/reservation_xlsx.dart';

const _slots = ['12:00', '12:30', '13:00', '18:00', '19:30', '00:30'];
final _fri = DateTime(2027, 1, 1), _sat = DateTime(2027, 1, 2), _sun = DateTime(2027, 1, 3);

Reservation _r(String name, DateTime day, String time,
        {int party = 2, String status = 'confirmed', bool walkIn = false, String phone = '0912345678', String? note, List<String> tables = const [],
        String source = 'web', String? ref, String lang = 'zh', int? want}) =>
    Reservation(
        id: name, date: day, time: time, party: party, name: name, phone: phone, status: status, source: source, walkIn: walkIn, note: note,
        tableIds: tables, ref: ref, lang: lang, createdAt: DateTime(2026, 12, 20), requestedParty: want, partyRequestStatus: want == null ? null : 'pending');

void main() {
  setUpAll(() => initializeDateFormatting('zh_TW'));

  group('只關幾個時段', () {
    test('連著的寫成一段；兩個以內照寫；已經不在時段裡的不寫', () {
      expect(slotRunsText({'12:00', '12:30', '13:00', '19:30'}, _slots), '12:00～13:00、19:30');
      expect(slotRunsText({'12:00', '12:30'}, _slots), '12:00、12:30');
      expect(slotRunsText({'11:00'}, _slots), '');
      expect(slotRunsText({'18:00', '19:30', '00:30'}, _slots), '18:00～00:30');
    });
    test('畫面上的字：關了哪些、名額、說明', () {
      final d = ReservationSpecialDay(day: _fri, closedSlots: const ['12:00', '12:30', '13:00'], maxGroups: 8, note: '中午包場');
      expect(specialDayText(d, _slots), '這天是特殊日期（12:00～13:00 不收網路訂位、最多 8 組）：中午包場');
      expect(specialDayLine(d, _slots), '12:00～13:00 不收網路訂位・最多 8 組・中午包場');
      expect(specialDayLine(ReservationSpecialDay(day: _fri, closed: true, note: '公休', closedSlots: const ['12:00']), _slots), '不開放線上訂位・公休');
      expect([d.slotOff('12:30'), d.slotOff('18:00')], [true, false]);
      expect(ReservationSpecialDay(day: _fri, closed: true, closedSlots: const ['12:00']).slotOff('12:00'), isFalse, reason: '整天不開放看的是 closed');
    });
    test('讀寫資料庫：time[] 是「12:00:00」；舊資料庫沒有這一欄', () {
      final d = ReservationSpecialDay.fromRow({'day': '2027-01-01', 'closed': false, 'closed_slots': ['12:00:00', '00:30:00']});
      expect(d.closedSlots, ['12:00', '00:30']);
      expect(ReservationSpecialDay.fromRow({'day': '2027-01-01'}).closedSlots, isEmpty);
    });
    test('中午、晚上：過半夜的算晚上；只有晚上的店不用分', () {
      expect(splitNoon(_slots).noon, ['12:00', '12:30', '13:00']);
      expect(splitNoon(_slots).evening, ['18:00', '19:30', '00:30']);
      expect(splitNoon(['19:00', '20:00']).noon, isEmpty);
    });

    SpecialDayPlan plan(List<DateTime> days, SpecialDayDraft v, {Set<int> weekly = const {}, List<ReservationSpecialDay> now = const [], ReservationSpecialDay? editing}) =>
        planSpecialDays(days, v, slotsOf: (_) => _slots, weeklyOff: weekly, now: now, editing: editing);
    const noon = SpecialDayDraft(SpecialDayKind.slots, off: {'12:00', '12:30', '13:00', '11:00'}, note: '中午包場');

    test('一次好幾天：每週公休、已經不開放的那幾天不動（不會反而打開）', () {
      final p = plan([_fri, _sat, _sun], noon, weekly: {7}, now: [ReservationSpecialDay(day: _sat, closed: true, note: '包場')]);
      expect([for (final d in p.save) d.day], [_fri]);
      expect(p.skipped, [_sat, _sun]);
      expect(p.save.single.closedSlots, ['12:00', '12:30', '13:00'], reason: '那天沒有的時段不存');
      expect(p.save.single.closed, isFalse);
    });
    test('每週公休的那天另外設過開放：照樣設', () {
      expect(plan([_sat, _sun], noon, weekly: {7}, now: [ReservationSpecialDay(day: _sun, note: '跨年照開')]).skipped, isEmpty);
    });
    test('只選公休那一天、或整段都公休：就是要開，照存', () {
      expect(plan([_sun], noon, weekly: {7}).save.single.closed, isFalse);
      final p = plan([_sat, _sun], const SpecialDayDraft(SpecialDayKind.open), weekly: {6, 7});
      expect((p.save.length, p.skipped.length), (2, 0));
    });
    test('整天不開放：每一天都存，名額和時段清掉', () {
      final p = plan([_fri, _sat, _sun], const SpecialDayDraft(SpecialDayKind.closed, off: {'12:00'}, note: '公休', maxGroups: 5), weekly: {7});
      expect([for (final d in p.save) (d.closed, d.closedSlots.length, d.maxGroups)], [(true, 0, null), (true, 0, null), (true, 0, null)]);
    });
    test('每個時段都關＝整天不開放', () {
      final p = plan([_fri], SpecialDayDraft(SpecialDayKind.slots, off: _slots.toSet(), note: '包場'));
      expect((p.save.single.closed, p.save.single.closedSlots.length), (true, 0));
    });
    test('改原本那一筆：帶著打開時看到的版本；公休前的狀況照舊', () {
      final was = ReservationSpecialDay(day: _fri, closed: true, note: '公休', closedBeforeHoliday: false, updatedAtRaw: 'v1');
      final p = plan([_fri], const SpecialDayDraft(SpecialDayKind.closed, note: '公休・旅遊'), now: [was], editing: was);
      expect((p.save.single.updatedAtRaw, p.save.single.closedBeforeHoliday), ('v1', false));
    });
    test('原本只關中午、後來整天公休：改說明、再設一次整天不開放，關掉的時段都留著（不公休了才回得去）', () {
      final off = ReservationSpecialDay(day: _fri, closed: true, note: '公休', closedSlots: const ['12:00', '12:30']);
      const shut = SpecialDayDraft(SpecialDayKind.closed, note: '公休・旅遊');
      expect(plan([_fri], shut, now: [off], editing: off).save.single.closedSlots.join(' '), '12:00 12:30');
      final noonOff = ReservationSpecialDay(day: _sat, closedSlots: const ['12:00']);
      final p = plan([_fri, _sat, _sun], shut, now: [off, noonOff]);
      expect([for (final d in p.save) (d.closed, d.closedSlots.join(' '))], [(true, '12:00 12:30'), (true, '12:00'), (true, '')]);
      expect(plan([_fri], const SpecialDayDraft(SpecialDayKind.open), now: [off], editing: off).save.single.closedSlots, isEmpty, reason: '自己選照常開＝全部打開');
    });
    test('不知道那天有哪些時段：只改說明、名額，原本關掉的照舊（Codex P2）', () {
      final was = ReservationSpecialDay(day: _fri, closedSlots: const ['12:00'], note: '包場');
      final p = planSpecialDays([_fri], const SpecialDayDraft(SpecialDayKind.open, note: '中午包場', maxGroups: 3), slotsOf: (_) => const [], now: [was], editing: was);
      expect((p.save.single.closed, p.save.single.closedSlots.join(' '), p.save.single.maxGroups), (false, '12:00', 3));
    });
    test('哪幾組會落空：整天不開放的全部；只關時段的看時段，本來就關著的不算', () {
      final all = [_r('中午', _fri, '12:00'), _r('中午晚一點', _fri, '13:00'), _r('晚上', _fri, '18:00'), _r('隔天', _sat, '18:00'), _r('後天', _sun, '12:00')];
      final save = [ReservationSpecialDay(day: _fri, closedSlots: const ['12:00', '13:00']), ReservationSpecialDay(day: _sat, closed: true)];
      expect([for (final r in all.where(specialDayHits(save, const []))) r.name], ['中午', '中午晚一點', '隔天']);
      final before = [ReservationSpecialDay(day: _fri, closedSlots: const ['12:00'])];
      expect([for (final r in all.where(specialDayHits(save, before))) r.name], ['中午晚一點', '隔天']);
    });
    test('問店家的那句話', () {
      expect(specialDayWhat([ReservationSpecialDay(day: _fri, closed: true), ReservationSpecialDay(day: _sat, closed: true)], (_) => _slots), '1/1（五）～1/2（六）不開放訂位');
      expect(specialDayWhat([ReservationSpecialDay(day: _fri, closedSlots: const ['12:00', '12:30', '13:00'])], (_) => _slots), '1/1（五）12:00～13:00 不收網路訂位');
    });
    test('之後改營業時間：那天關掉的時段，店家自己另外收的不算落空', () {
      final at = [_r('自己記的', _fri, '12:00', source: 'app')];
      List<Reservation> hit(List<ReservationSpecialDay> sp) => bookedImpact(at,
          before: const OpenPlan(closed: {}, slots: _slots), after: const OpenPlan(closed: {}, slots: ['18:00']), special: sp, taipeiWallNow: DateTime.utc(2026, 12, 25));
      expect(hit([ReservationSpecialDay(day: _fri, closedSlots: const ['12:00'])]), isEmpty);
      expect(hit([ReservationSpecialDay(day: _fri, maxGroups: 3)]).length, 1);
    });
  });

  test('至少多久前：跟資料庫同一種寫法', () {
    expect([for (final m in [30, 60, 90, 120, 720, 1440, 2880]) noticeText(m)], ['30 分鐘', '1 小時', '1.5 小時', '2 小時', '12 小時', '1 天', '2 天']);
    final row = <String, dynamic>{'store_id': 's', 'slug': 'x', 'first_slot': '19:00', 'last_slot': '23:00', 'same_day_cutoff': '17:00'};
    expect(ReservationSettings.fromRow(row).selfServiceSupported, isFalse, reason: '資料庫還沒更新');
    final s = ReservationSettings.fromRow({...row, 'web_notice_minutes': 120});
    expect((s.selfServiceSupported, s.webNoticeMinutes), (true, 120));
  });

  group('印訂位表', () {
    const tables = [ReservationTable(id: 't1', name: 'A1'), ReservationTable(id: 't2', name: 'A2')];
    final list = [
      _r('半夜的', _fri, '00:30', phone: '0911000333'),
      _r('陳 小姐', _fri, '19:30', party: 4, tables: ['t1', 't2'], phone: '0922-111-222', note: '<b>靠窗</b>', want: 5),
      _r('取消的', _fri, '19:30', status: 'cancelled', phone: '0933444555'),
      _r('現場客', _fri, '18:00', walkIn: true, phone: ''),
      _r('王 先生', _fri, '18:00', status: 'arrived', phone: '', lang: 'en'),
    ];
    String html({bool full = true}) => reservationSheetHtml(
        storeName: '示範 & 酒吧', day: _fri, list: list, tables: tables, fullPhone: full, printedAt: DateTime.utc(2027, 1, 1, 17, 5),
        guests: const {'0922111222': GuestStats(5, 0, GuestProfile(phoneDigits: '0922111222', tags: ['VIP', '過敏'], note: '不吃花生'))});

    test('照店裡的一天排、過半夜的在最後；取消的、現場客不印；空白列留給現場加的', () {
      expect([for (final r in sheetReservations(list)) r.name], ['王 先生', '陳 小姐', '半夜的']);
      final h = html();
      expect(h, contains('3 組・8 位'));
      expect(h, contains('（1/1 17:05 印）'));
      expect('<tr class="b">'.allMatches(h).length, sheetBlankRows);
      expect(h, isNot(contains('取消的')));
      expect(h, contains('<small>1&#47;2 凌晨</small>'), reason: '半夜的寫是哪一天');
    });
    test('桌號、過敏、備註、到了沒；客人打的字不會變成標籤', () {
      final h = html();
      expect(h, contains('<td class="seat">A1、A2</td>'));
      expect(h, contains('VIP・<b class="al">過敏</b>・<b class="al">不吃花生</b>'), reason: '跟吃有關的一律標出來（第 7 批 B-05）');
      expect(h, contains('&lt;b&gt;靠窗&lt;&#47;b&gt;・客人想改 5 位，還沒回'));
      expect(h, contains('>已到</td>'));
      expect(h, contains('英文客人'));
      expect(h, contains('示範 &amp; 酒吧'));
    });
    test('電話預設末三碼；前台公用帳號不放整支電話，也沒有「印全部」', () {
      expect(html(), contains('<span class="pt">…222</span><span class="pf">0922-111-222</span>'));
      final kiosk = html(full: false);
      expect(kiosk, contains('…222'));
      for (final x in ['0922-111-222', '0922111222', '印全部']) {
        expect(kiosk, isNot(contains(x)));
      }
      expect([sheetPhoneTail(''), sheetPhoneTail('12'), sheetPhoneTail('0912-345-678')], ['', '', '…678']);
    });
  });

  test('匯出：桌號、網路訂位來源放最後；過半夜的排在晚上後面；檔名寫日期', () {
    final cells = readXlsxCells(buildReservationsXlsx('示範酒吧', [
      _r('半夜', _fri, '00:30', tables: ['t9']),
      _r('八點', _fri, '20:00', tables: ['t1', 't2'], ref: 'ig'),
    ], tables: const {'t1': 'A1', 't2': 'A2'})).cells;
    expect(cells.first.sublist(11), ['實際到店日期', '桌號', '網路訂位來源']);
    expect(cells[1].sublist(11), ['2027-01-01', 'A1、A2', 'IG']);
    expect(cells[2].sublist(11, 12), ['2027-01-02']);
    expect([for (final r in cells.skip(1)) r[3]], ['八點', '半夜']);
    expect(reservationsXlsxName('店', from: DateTime(2026, 12, 1), to: DateTime(2026, 12, 31)), '店_訂位_20261201-20261231.xlsx');
    expect(reservationsXlsxName('店', now: DateTime(2026, 12, 24)), '店_全部訂位_20261224.xlsx');
  });
}
