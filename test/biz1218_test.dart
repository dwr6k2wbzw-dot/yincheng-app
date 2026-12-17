// BIZ-1218 店家老闆實測（三種店型的第一個月，2026-12-18）第一批的邏輯。
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/booking_profile.dart';
import 'package:yincheng_ops/data/help_topics.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/onboarding.dart';
import 'package:yincheng_ops/data/payroll.dart';
import 'package:yincheng_ops/data/reservation_models.dart';
import 'package:yincheng_ops/data/revenue_lines.dart';
import 'package:yincheng_ops/data/schedule_health.dart';
import 'package:yincheng_ops/data/start_todo.dart';
import 'package:yincheng_ops/data/store_features.dart';

Reservation _r(DateTime date, String time) => Reservation(
    id: 'r', date: date, time: time, party: 2, name: '王', phone: '0912345678', status: 'confirmed', source: 'web',
    createdAt: DateTime(2026, 12, 1));

void main() {
  group('#04 凌晨的時段', () {
    test('營業日 12/18 的 00:30 寫成 12/19 凌晨；晚上的時段照舊', () {
      expect(afterMidnightTag(DateTime(2026, 12, 18), '00:30'), '12/19 凌晨');
      expect(slotTimeText(DateTime(2026, 12, 18), '00:30'), '00:30（12/19 凌晨）');
      expect(afterMidnightTag(DateTime(2026, 12, 18), '23:30'), isNull);
      expect(slotTimeText(DateTime(2026, 12, 31), '01:00'), '01:00（1/1 凌晨）');
    });
    test('當天截止設在半夜以後寫（半夜）', () {
      expect(cutoffText('01:00:00'), '01:00（半夜）');
      expect(cutoffText('17:00'), '17:00');
    });
  });

  group('#06 還沒到時間就標未到', () {
    test('中午那組，凌晨就要標未到：寫還有多久', () {
      final t = noShowTooEarlyText(_r(DateTime(2026, 12, 18), '12:00'), DateTime(2026, 12, 18, 0, 10));
      expect(t, '離 12/18 12:00 還有 11 小時 50 分');
    });
    test('時間到了、過了：不提醒', () {
      expect(noShowTooEarlyText(_r(DateTime(2026, 12, 18), '12:00'), DateTime(2026, 12, 18, 12, 20)), isNull);
    });
    test('凌晨的時段算營業日的隔天', () {
      final t = noShowTooEarlyText(_r(DateTime(2026, 12, 17), '00:30'), DateTime(2026, 12, 18, 0, 10));
      expect(t, '離 12/18 00:30 還有 20 分鐘');
    });
  });

  test('#07 過了半夜、還沒換日寫提醒：說會列在這一班，不是「已經過了」', () {
    final t = reminderDueNoteFor(DateTime(2026, 12, 17), DateTime(2026, 12, 18, 0, 30));
    expect(t, contains('列在今晚這一班的提醒清單'));
    expect(t, contains('選 12/18'));
    expect(reminderDueNoteFor(DateTime(2026, 12, 16), DateTime(2026, 12, 18, 0, 30)), '這天已經過了，不會再通知。');
  });

  group('#10 營業時間沒人上班', () {
    test('咖啡廳 08–20，週三只排 12–20、16–20：08:00–12:00 沒人', () {
      expect(uncoveredTimes('08:00', '20:00', ['12:00-20:00', '16:00-20:00']), ['08:00–12:00']);
    });
    test('排滿就沒有', () {
      expect(uncoveredTimes('08:00', '20:00', ['08:00-16:00', '12:00-20:00']), isEmpty);
    });
    test('過半夜的酒吧 18–02：晚班只到 00:00，00:00–02:00 沒人', () {
      expect(uncoveredTimes('18:00', '02:00', ['18:00-00:00']), ['00:00–02:00']);
      expect(uncoveredTimes('18:00', '02:00', ['18:00-02:00']), isEmpty);
    });
    test('不到 30 分鐘的空檔不算；營業時間沒設不算', () {
      expect(uncoveredTimes('08:00', '20:00', ['08:20-20:00']), isEmpty);
      expect(uncoveredTimes(null, null, ['08:00-16:00']), isEmpty);
    });
  });

  group('#17 照班表一次帶入', () {
    final est = PayrollEstimate(const [
      PayrollEstimateRow(personId: 'a', name: '小美', payType: 'hourly', schedHours: 8),
      PayrollEstimateRow(personId: 'b', name: '小安', payType: 'hourly', schedHours: 12),
      PayrollEstimateRow(personId: 'c', name: '阿凱', payType: 'hourly', schedHours: 10),
      PayrollEstimateRow(personId: 'd', name: '阿明', payType: 'monthly', schedHours: 160),
    ]);
    test('沒手動改過的時薪才列；手動改過、月薪不列', () {
      final rows = [
        const PayrollRow(personId: 'a', name: '小美', payType: 'hourly', hours: 0, editable: true),
        const PayrollRow(personId: 'b', name: '小安', payType: 'hourly', hours: 0, editable: true),
        const PayrollRow(personId: 'c', name: '阿凱', payType: 'hourly', hours: 6, hoursOverride: 6, editable: true),
        const PayrollRow(personId: 'd', name: '阿明', payType: 'monthly', editable: true),
      ];
      final l = batchScheduleFills(rows, est);
      expect([for (final x in l) '${x.row.name}${x.fill.value}'], ['小美8.0', '小安12.0']);
    });
    test('有打卡帶入的、已經一樣的、已發布的不列', () {
      final rows = [
        const PayrollRow(personId: 'a', name: '小美', payType: 'hourly', autoHours: 7, hours: 7, editable: true),
        const PayrollRow(personId: 'b', name: '小安', payType: 'hourly', hours: 12, editable: true),
        const PayrollRow(personId: 'c', name: '阿凱', payType: 'hourly', hours: 0, status: 'published', editable: true),
      ];
      expect(batchScheduleFills(rows, est), isEmpty);
    });
  });

  test('#21 低消：手打【金額】、[金額]、（金額）也認得', () {
    for (final s in ['每人低消【金額】元', '每人低消[金額]元', '每人低消（金額）元', '每人低消〔金額〕元', '每人低消［ 金額 ］元']) {
      expect(minTextForSave(s), '每人低消{amount}元', reason: s);
    }
    expect(minTextForSave('金額另計'), '金額另計');
  });

  group('#18、#19 新手待辦', () {
    const store = 'BIZ 咖啡';
    final owner = Membership(storeId: 's9', storeName: store, role: Role.owner, displayName: 'x');
    setUp(() => StoreFeatures.remember('s9', store, const StoreFeatures(schedule: true)));
    tearDown(() => StoreFeatures.remember('s9', store, null));
    List<StartTodo> todos(String? focus) =>
        buildStartTodos(m: owner, s: const OnboardingStatus(), revenue: false, purchases: false, focus: focus);
    test('選「每天記帳、看成本」：記帳兩件先，訂位兩件放最後', () {
      final ids = [for (final t in todos('money')) t.id];
      expect(ids.take(2), ['revenue', 'purchases']);
      expect(ids.indexOf('booking'), greaterThan(ids.indexOf('members')));
      expect(ids.sublist(ids.length - 2), ['booking', 'page']);
    });
    test('選「現場、外帶為主」：記帳先；訂位兩件是選的當下寫進略過清單，放回來就回來（Codex P2）', () {
      expect(startFocusChoices.map((c) => c.$1), contains('walkin'));
      expect(walkinSkips, ['booking', 'page']);
      List<StartTodo> withSkips(Set<String> skipped) =>
          buildStartTodos(m: owner, s: const OnboardingStatus(), revenue: false, purchases: false, focus: 'walkin', skipped: skipped);
      final l = withSkips(walkinSkips.toSet());
      expect([for (final t in l) if (t.skipped) t.id], ['booking', 'page']);
      expect(l.first.id, 'revenue');
      // 「訂位頁的樣子」放回來（從略過清單拿掉）：就不算略過
      expect([for (final t in withSkips({'booking'})) if (t.skipped) t.id], ['booking']);
    });
    test('邀請同事：寫清楚要有人加入 App 才打勾', () {
      final m = todos(null).firstWhere((t) => t.id == 'members');
      expect(m.title, '邀請同事加入 App');
      expect(m.desc, contains('有人加入才打勾'));
    });
  });

  group('#16 說明整句問也找得到', () {
    test('報告裡整句問的幾題', () {
      expect(searchFaq('本店 12 月客單價怎麼算？請列金額和人數。').first.$1, contains('客單價'));
      expect(searchFaq('本店 12 月飲品成本率怎麼算？').first.$1, contains('成本率'));
      expect(searchFaq('四人要坐兩張雙人桌，怎麼併桌？'), isNotEmpty);
      expect(searchGuides('沒開打卡，怎麼把兼職班表時數帶進薪資草稿？').map((g) => g.title), contains('薪資'));
    });
    test('短的照舊（原本找得到的不受影響）', () {
      expect(searchFaq('併桌'), isNotEmpty);
    });
  });

  group('BIZ-1218 #01 外送抽成照當時的 %', () {
    final set = RevenueLineSet(const [
      RevenueLine(id: 'c', kind: 'pay', name: '現金', bucket: 'cash'),
      RevenueLine(id: 'd', kind: 'pay', name: 'Uber Eats', bucket: 'delivery', feeRate: 30),
    ]);
    RevenueEntry day(int d, double fee, {double amt = 1000}) =>
        RevenueEntry(bizDate: DateTime(2026, 12, d), lines: {'c': 500, 'd': amt}, deliveryFee: fee);

    test('照現在的 % 對不上的日子才列出來，舊到新', () {
      final m = deliveryFeeMismatches([day(5, 300), day(3, 250), day(4, 299.5)], set);
      expect(m.map((x) => x.$1.bizDate.day), [3]);
      expect(m.single.$2, 250);
      expect(m.single.$3, 300);
      expect(deliveryFeeMismatches([day(3, 250)], RevenueLineSet.empty), isEmpty);
    });

    test('只改備註、來客數：照原本存的；金額改了才照現在的 %', () {
      final e = day(3, 250);
      expect(deliveryFeeAfterSave(e, {'c': 500, 'd': 1000}, set), 250);
      expect(deliveryFeeAfterSave(e, {'c': 500, 'd': 1000, 'x': 0}, set), 250);
      expect(deliveryFeeAfterSave(e, {'c': 500, 'd': 2000}, set), 600);
      expect(deliveryFeeAfterSave(null, {'d': 1000}, set), 300);
    });
  });
}
