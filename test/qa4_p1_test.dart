// 第四份報告（收費前 QA，2026-12-07）下一批：不用老闆決定的
// （Q10 開始盤點的畫面要用瀏覽器跑：test/qa4_p1_browser_test.dart）
// - Q17 示範版：班表上已經對應帳號的人，員工資料也算有對應
// - Q18 漏打下班：CSV 跟原始紀錄同一句（不計入工時）；示範版出勤不再自己補下班時間
// - Q19 示範版：勾「沒有單據可以拍」的進貨存得進去（沒單據篩選找得到）
// - Q20 示範版許願單：「已完成」的範例是真的有做的功能
import 'package:yincheng_ops/zg_now.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/data/attendance_models.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/platform_wish.dart';
import 'package:yincheng_ops/services/attendance_csv.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<DemoRepository> signIn(String email) async {
    final repo = DemoRepository();
    await repo.signIn(email, 'x');
    return repo;
  }

  test('Q17 示範版：阿凱在班表上已經對應店長的帳號，員工資料也是已對應', () async {
    final repo = await signIn('owner@demo');
    final dir = {
      for (final e in await repo.staffDirectory('yc')) e.personId: e
    };
    expect(dir['p1']!.userId, 'u2');
    expect(dir['p1']!.userName, isNotNull);
    expect(dir['p1']!.userVerified, isTrue);
    expect(dir['f0']!.userId, 'demo-user', reason: '原本就有的照舊');
    expect(dir['p0']!.userId, isNull, reason: '沒對應的照舊是空的');
  });

  group('Q18 漏打下班', () {
    AttendanceExportRow punch(String id, String type, DateTime at,
            {String? review}) =>
        AttendanceExportRow(
            businessDate: DateTime(2026, 12, 6),
            personName: '阿明',
            punchType: type,
            punchedAt: at,
            storeName: '示範酒吧',
            source: 'qr',
            status: 'ok',
            flags: '',
            review: review,
            counted: review != 'rejected',
            punchId: id);

    test('CSV：只有上班卡、超過 14 小時沒有下班 → 不計入工時；有下班的照舊計入', () {
      final now = DateTime.utc(2026, 12, 7, 6);
      final lines = buildAttendanceCsv([
        punch('a', 'in', DateTime.utc(2026, 12, 6, 10)),
        punch('b', 'in', DateTime.utc(2026, 12, 5, 10)),
        punch('c', 'out', DateTime.utc(2026, 12, 5, 15, 30)),
      ], now: now)
          .split('\r\n');
      expect(lines[1], endsWith(',漏打下班（這段不計入工時，要補登下班）,a'));
      expect(lines[2], endsWith(',計入工時,b'));
      expect(lines[3], endsWith(',計入工時,c'));
    });

    test('CSV：上班還不到 14 小時＝還在上班，不算漏打', () {
      final lines = buildAttendanceCsv(
              [punch('a', 'in', DateTime.utc(2026, 12, 6, 10))],
              now: DateTime.utc(2026, 12, 6, 15))
          .split('\r\n');
      expect(lines[1], endsWith(',計入工時,a'));
    });

    test('示範版：出勤跟原始紀錄同一份，只有上班卡就沒有下班時間、不算工時', () async {
      final repo = await signIn('owner@demo');
      final now = zgNow();
      final s = await repo.attendanceSessions(
          'yc', now.subtract(const Duration(days: 7)), now);
      final raw = await repo.attendanceExport(
          'yc', now.subtract(const Duration(days: 7)), now);
      for (final x in s) {
        final hasOut = raw
            .any((r) => r.personName == x.personName && r.punchType == 'out');
        if (!hasOut) {
          expect(x.outAt, isNull, reason: '${x.personName} 原始紀錄沒有下班卡');
          expect(x.countedMinutes, 0);
        }
      }
    });
  });

  test('Q19 示範版：勾「沒有單據可以拍」存得進去', () async {
    final repo = await signIn('owner@demo');
    final id = await repo.savePurchaseWithItems(
        purchase: NewPurchase(
            storeId: 'yc',
            purchaseDate: zgNow(),
            categoryCode: 'yc_misc',
            vendorName: '測試五金',
            amount: 350,
            paidBy: 'petty_cash',
            clientRequestId: 'qa4-q19',
            noReceipt: true));
    final p = (await repo.recentPurchases('yc', limit: 500))
        .firstWhere((x) => x.id == id);
    expect(p.noReceipt, isTrue);
    // 改金額不會把沒單據拿掉
    await repo.savePurchaseWithItems(
        purchaseId: id,
        purchase: NewPurchase(
            storeId: 'yc',
            purchaseDate: zgNow(),
            categoryCode: 'yc_misc',
            vendorName: '測試五金',
            amount: 380,
            paidBy: 'petty_cash',
            clientRequestId: 'qa4-q19-edit'));
    final q = (await repo.recentPurchases('yc', limit: 500))
        .firstWhere((x) => x.id == id);
    expect(q.noReceipt, isTrue);
    expect(q.amount, 380);
  });

  test('Q20 示範版許願單：已完成的範例不再寫盤點掃條碼（App 沒有這個功能）', () async {
    final repo = await signIn('owner@demo');
    final ws = await repo.platformWishes('yc');
    expect(ws.any((w) => w.title.contains('掃條碼')), isFalse);
    expect(ws.where((w) => w.status == PlatformWishStatus.done).single.reply,
        contains('產生叫貨單'));
  });
}
