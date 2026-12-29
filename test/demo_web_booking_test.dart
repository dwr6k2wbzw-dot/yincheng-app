// 示範版：示範訂位頁（tool/book_demo/demo.js）送出的訂位讀進 App（公版試用報告 2026-12-02）。
// Codex 審查兩點：店家在 App 處理過的，再讀一次不會被訂位頁那筆舊資料蓋回去；
// 重新整理（新的一次示範）不會讀到之前訂的、也不會再跳「新訂位」。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/data/booking_profile.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/reservation_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  // 開一次示範版：App 讀訂位設定時，把設定（含這一次的代號）寫給訂位頁
  Future<DemoRepository> open() async {
    final repo = DemoRepository();
    await repo.reservationSettings('yc');
    await pumpEventQueue();
    return repo;
  }

  // 像 demo.js 一樣送出一筆：帶著訂位設定裡這一次的代號
  Future<String> book(String name) async {
    final prefs = await SharedPreferences.getInstance();
    final conf = jsonDecode(prefs.getString('zg_demo_booking')!) as Map;
    final list = jsonDecode(prefs.getString('zg_demo_booked') ?? '[]') as List;
    final d = DateTime.now();
    final token = 'tok-${list.length + 1}';
    list.add({
      'token': token,
      'slug': 'demo',
      'session': (conf['demo'] as Map)['session'],
      'date': '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}',
      'time': '23:30',
      'party': 2,
      'name': name,
      'phone': '0912345678',
      'email': 'guest@example.com',
      'lang': 'zh',
      'at': d.toUtc().toIso8601String(),
      'status': 'confirmed',
      'party_request_status': null,
      'requested_party': null,
    });
    await prefs.setString('zg_demo_booked', jsonEncode(list));
    return 'web-$token';
  }

  // 客人在「我的訂位」做的事（demo.js 改同一筆）
  Future<void> guest(String id, Map<String, dynamic> values) async {
    final prefs = await SharedPreferences.getInstance();
    final list = [
      for (final b in jsonDecode(prefs.getString('zg_demo_booked')!) as List) Map<String, dynamic>.from(b as Map),
    ];
    list.firstWhere((b) => 'web-${b['token']}' == id).addAll(values);
    await prefs.setString('zg_demo_booked', jsonEncode(list));
  }

  Future<Map<String, dynamic>> stored(String id) async {
    final prefs = await SharedPreferences.getInstance();
    return Map<String, dynamic>.from(
      (jsonDecode(prefs.getString('zg_demo_booked')!) as List).cast<Map>().firstWhere((b) => 'web-${b['token']}' == id),
    );
  }

  test('訂位頁送出的訂位讀得進來，跳一次「新訂位」', () async {
    final repo = await open();
    final id = await book('林 小姐');
    final list = await repo.allReservations('yc');
    expect(list.where((r) => r.id == id).single.source, 'web');
    await repo.allReservations('yc'); // 再讀一次不重複
    final events = await repo.reservationEvents('yc');
    expect(events.where((e) => e.body?.contains('林 小姐') ?? false).length, 1);
  });

  test('店家同意改人數之後再讀一次，不會被訂位頁那筆「待確認」蓋回去；客人寫回看得到結果', () async {
    final repo = await open();
    final id = await book('林 小姐');
    await repo.allReservations('yc');
    await guest(id, {'party_request_status': 'pending', 'requested_party': 4});
    var r = (await repo.allReservations('yc')).firstWhere((x) => x.id == id);
    expect(r.partyRequestStatus, 'pending');
    expect(r.requestedParty, 4);

    await repo.decidePartyRequest(id, true, 4);
    r = (await repo.allReservations('yc')).firstWhere((x) => x.id == id);
    expect(r.party, 4);
    expect(r.partyRequestStatus, 'approved');
    final b = await stored(id);
    expect(b['party'], 4);
    expect(b['party_request_status'], 'approved');

    // 客人之後又申請改成 3 位：是新的動作，照樣讀進來
    await guest(id, {'party_request_status': 'pending', 'requested_party': 3});
    r = (await repo.allReservations('yc')).firstWhere((x) => x.id == id);
    expect(r.partyRequestStatus, 'pending');
    expect(r.requestedParty, 3);
    expect(r.party, 4);
  });

  test('店家排的桌、不同意的結果都留著；客人取消照訂位頁', () async {
    final repo = await open();
    final id = await book('王 先生');
    await repo.allReservations('yc');
    await repo.updateReservation(id, {'table_ids': ['A1']});
    await guest(id, {'party_request_status': 'pending', 'requested_party': 5});
    await repo.allReservations('yc');
    await repo.decidePartyRequest(id, false, 5);
    var r = (await repo.allReservations('yc')).firstWhere((x) => x.id == id);
    expect(r.partyRequestStatus, 'rejected');
    expect(r.party, 2);
    expect(r.tableIds, ['A1']);

    await guest(id, {'status': 'cancelled'});
    r = (await repo.allReservations('yc')).firstWhere((x) => x.id == id);
    expect(r.status, 'cancelled');
    expect(r.tableIds, ['A1']);
  });

  test('客人取消、申請改人數也進小鈴鐺，點了到那一天那一筆（全店實測 2026-12-30 A05、第三份報告 三-1）', () async {
    final repo = await open();
    final id = await book('林 小姐');
    await repo.allReservations('yc');
    await guest(id, {'party_request_status': 'pending', 'requested_party': 4});
    await repo.allReservations('yc');
    await guest(id, {'status': 'cancelled'});
    await repo.allReservations('yc');
    await repo.allReservations('yc'); // 再讀一次不重複
    final r = (await repo.allReservations('yc')).firstWhere((x) => x.id == id);
    final mine = [for (final e in await repo.reservationEvents('yc')) if (e.refId == id) e];
    expect([for (final e in mine) e.title], ['訂位取消', '改人數申請', '新訂位'], reason: '新的在前');
    expect(mine[1].body, contains('2 → 4 位'));
    for (final e in mine) {
      expect(e.refMonth, r.date, reason: '${e.title} 點了要到那一天');
      expect(e.body, contains('林 小姐・${r.date.month}/${r.date.day} 23:30'));
    }
    // 小鈴鐺（通知清單）也是同一份；範例的那一則也點得到那一天那一筆
    final bell = (await repo.notifications('yc')).items.where((n) => n.kind == 'reservation').toList();
    expect(bell.where((n) => n.refId == id).length, 3);
    final all = await repo.allReservations('yc');
    for (final n in bell) {
      final x = all.firstWhere((x) => x.id == n.refId, orElse: () => fail('${n.title} ${n.body} 沒有連到訂位'));
      expect(n.refMonth, x.date);
      expect(n.body, contains(x.name.split(' ').first));
    }
  });

  test('客人自己改了日期、時間（ops 0365）：App 看得到新的時間、桌子要重排、小鈴鐺多一則；店家排好之後再讀一次不會變回去', () async {
    final repo = await open();
    final id = await book('林 小姐');
    await repo.allReservations('yc');
    await repo.updateReservation(id, {'table_ids': ['A1']});
    await guest(id, {'date': '2030-01-05', 'time': '20:30', 'moves': 1});
    var r = (await repo.allReservations('yc')).firstWhere((x) => x.id == id);
    expect((r.date, r.time, r.tableIds.length, r.status), (DateTime(2030, 1, 5), '20:30', 0, 'confirmed'));
    final e = (await repo.reservationEvents('yc')).where((e) => e.title == '客人改時間').toList();
    expect(e.length, 1);
    expect(e.single.body, contains('→ 1/5 20:30'));
    expect(e.single.refMonth, DateTime(2030, 1, 5));

    await repo.updateReservation(id, {'table_ids': ['A2']});
    r = (await repo.allReservations('yc')).firstWhere((x) => x.id == id);
    expect(r.tableIds, ['A2']);
    expect((await repo.reservationEvents('yc')).where((e) => e.title == '客人改時間').length, 1);
  });

  test('店家在 App 改的狀態寫回訂位頁，再讀一次不會變回去', () async {
    final repo = await open();
    final id = await book('陳 小姐');
    await repo.allReservations('yc');
    await repo.updateReservation(id, {'status': 'arrived'});
    expect((await stored(id))['status'], 'arrived');
    final r = (await repo.allReservations('yc')).firstWhere((x) => x.id == id);
    expect(r.status, 'arrived');
  });

  test('重新整理（新的一次示範）：之前訂的不會跑出來，也不會再跳「新訂位」；之後訂的看得到', () async {
    final first = await open();
    final old = await book('林 小姐');
    expect((await first.allReservations('yc')).any((r) => r.id == old), isTrue);

    final again = await open(); // 重新整理
    expect((await again.allReservations('yc')).any((r) => r.id == old), isFalse);
    expect((await again.reservationEvents('yc')).any((e) => e.body?.contains('林 小姐') ?? false), isFalse);

    final fresh = await book('張 先生');
    expect((await again.allReservations('yc')).any((r) => r.id == fresh), isTrue);
  });

  test('存了訂位頁的樣子、訂位設定，馬上寫給示範訂位頁（已經打開的那一頁重新整理就看得到）', () async {
    final repo = await open();
    await repo.saveBookingProfile('yc', const BookingProfile(title: {'zh': '改過的店名'}));
    final prefs = await SharedPreferences.getInstance();
    var conf = jsonDecode(prefs.getString('zg_demo_booking')!) as Map;
    expect(((conf['demo'] as Map)['profile'] as Map)['title'], {'zh': '改過的店名'});

    await repo.saveReservationSettings('yc', {'contact_note': '改過的說明'});
    conf = jsonDecode(prefs.getString('zg_demo_booking')!) as Map;
    expect(((conf['demo'] as Map)['settings'] as Map)['contact_note'], '改過的說明');
  });

  test('特殊日期（整天不開放、改名額）存了馬上寫給示範訂位頁，刪掉也是', () async {
    final repo = await open();
    final day = DateTime.now().add(const Duration(days: 2));
    final key = DateTime(day.year, day.month, day.day).toIso8601String().substring(0, 10);
    await repo.saveSpecialDay('yc', ReservationSpecialDay(day: DateTime(day.year, day.month, day.day), closed: true, note: '包場'));
    final prefs = await SharedPreferences.getInstance();
    Map special() => ((jsonDecode(prefs.getString('zg_demo_booking')!) as Map)['demo'] as Map)['special'] as Map;
    expect((special()[key] as Map)['closed'], isTrue);
    await repo.deleteSpecialDay('yc', DateTime(day.year, day.month, day.day));
    expect(special().containsKey(key), isFalse);
    // 只關幾個時段、至少多久前（ops 0365）
    await repo.saveSpecialDay('yc', ReservationSpecialDay(day: DateTime(day.year, day.month, day.day), closedSlots: const ['19:00'], note: '提早包場'));
    expect((special()[key] as Map)['closed_slots'], ['19:00']);
    expect((special()[key] as Map)['note'], '提早包場');
    await repo.saveReservationSettings('yc', {'web_notice_minutes': 120});
    final conf = (jsonDecode(prefs.getString('zg_demo_booking')!) as Map)['demo'] as Map;
    expect((conf['settings'] as Map)['web_notice_minutes'], 120);
  });

  test('App 這邊的電話訂位也寫給示範訂位頁算名額，現場客不算', () async {
    final repo = await open();
    final d = DateTime.now().add(const Duration(days: 3));
    final day = DateTime(d.year, d.month, d.day);
    final key = day.toIso8601String().substring(0, 10);
    await repo.addReservation('yc', date: day, time: '20:00', party: 3, name: '電話 先生', phone: '0911111111');
    final prefs = await SharedPreferences.getInstance();
    Map app() => ((jsonDecode(prefs.getString('zg_demo_booking')!) as Map)['demo'] as Map)['app'] as Map;
    expect(app()[key], [3]);
    // 店家取消那筆：不再佔名額
    final id = (await repo.allReservations('yc')).firstWhere((r) => r.name == '電話 先生').id;
    await repo.updateReservation(id, {'status': 'cancelled'});
    expect(app().containsKey(key), isFalse);
  });
}

