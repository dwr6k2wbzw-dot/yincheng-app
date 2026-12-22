// 程式碼檢查第 7 批「其他小問題」（GPT 報告 2026-12-19，2026-12-22 修）：不用畫面就能驗的部分
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/attendance_models.dart';
import 'package:yincheng_ops/data/member_perms.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/payables.dart';
import 'package:yincheng_ops/data/pos_report_import.dart';
import 'package:yincheng_ops/data/purchase_items_math.dart';
import 'package:yincheng_ops/data/reservation_models.dart';
import 'package:yincheng_ops/data/revenue_lines.dart';
import 'package:yincheng_ops/data/shift_planner.dart';
import 'package:yincheng_ops/data/vendor_rules.dart';
import 'package:yincheng_ops/screens/reservation_timeline.dart';
import 'package:yincheng_ops/widgets/number_field.dart';

final _now = DateTime(2026, 12, 17, 15);

const _lines = RevenueLineSet([
  RevenueLine(id: 'cash', kind: 'pay', name: '現金', bucket: 'cash', sortOrder: 1),
  RevenueLine(id: 'card', kind: 'pay', name: '信用卡', bucket: 'card', sortOrder: 2),
  RevenueLine(id: 'wallet', kind: 'pay', name: '儲值金', bucket: 'cash', sortOrder: 3),
  RevenueLine(id: 'food', kind: 'sale', name: '餐食', bucket: 'food', sortOrder: 4),
]);

void main() {
  group('帳務', () {
    test('訂單狀態「完成」、付款狀態「未付款」的不算營收（CR-AC-11）', () {
      final r = readPosReport([
        ['訂單編號', '日期', '訂單狀態', '付款狀態', '付款方式', '金額'],
        ['A1', '2026-12-01 12:00', '完成', '已付款', '現金', '1000'],
        ['A2', '2026-12-01 13:00', '完成', '未付款', '現金', '700'],
        ['A3', '2026-12-01 14:00', '取消', '已付款', '現金', '300'],
      ], saleKey: 'food_revenue', now: _now);
      expect(r.table.rows.single.v('cash'), '1000');
      expect(r.notes.join('\n'), contains('2 筆訂單不算'));
    });

    test('店裡自己取名的收款方式（儲值金）那一欄也算；固定欄位的店提醒對不上（CR-AC-12）', () {
      final cells = [
        ['營業日', '營業額', '現金', '信用卡', '儲值金'],
        ['2026/12/15', '6000', '3000', '2000', '1000'],
      ];
      final t = readPosReport(cells, lines: _lines, saleKey: 'sale:food', now: _now);
      expect(t.table.rows.single.toJson()['lines'], {'cash': '3000', 'card': '2000', 'wallet': '1000', 'food': '6000'});
      expect(t.notes.join('\n'), isNot(contains('跟營業額不一樣')));
      final f = readPosReport(cells, saleKey: 'food_revenue', now: _now);
      expect(f.notes.join('\n'), contains('各種收款加起來跟營業額不一樣'));
    });

    test('只改備註不把角分四捨五入；真的改了金額照新的（CR-AC-30）', () {
      expect(amountOf('1,235', 1234.5), 1234.5);
      expect(amountOf('1235', 1235), 1235);
      expect(amountOf('1300', 1234.5), 1300);
      expect(amountOf('', 1234.5), 0);
      expect(amountOf('88', null), 88);
    });

    test('進貨數量存兩位小數，明細加總跟資料庫一樣（CR-AC-28）', () {
      expect(roundQty(1.236), 1.24);
      expect(roundQty(-1.234), -1.23);
      expect(roundQty(0.004), 0.01);
      expect(roundQty(-0.004), -0.01);
      expect(roundQty(0), 0);
    });

    test('待匯款：手動加的、勞健保沒有「填收款帳號」（CR-AC-31）', () {
      bool ok(String key) => PayableItem(key: key, kind: 'fixed', name: 'x', detail: '', amount: 1, dueDate: _now, paid: false).payeeEditable;
      expect([ok('rent_base'), ok('rec:1'), ok('exp:1')], everyElement(isTrue));
      expect([ok('man:1'), ok('ins'), ok('vendor:甲')], everyElement(isFalse));
    });

    test('校對過的月份照校對當時的廠商名字，其他照現在的設定（CR-AC-32）', () {
      Purchase p(String id) => Purchase(id: id, purchaseDate: DateTime(2026, 11, 3), categoryCode: 'fruit',
          supplierName: '德哥', amount: 100, paidBy: 'vendor', reconciled: true, source: 'app');
      final rules = VendorRules(const [VendorRule(kind: 'alias', name: '德哥', target: '阿德水果')]).withFixed(const {'old': '德哥'});
      expect(vendorGroupName(p('old'), rules), '德哥');
      expect(vendorGroupName(p('new'), rules), '阿德水果');
    });
  });

  group('訂位', () {
    test('桌號重複兩邊都擋：每天都有的、只有一天加開的（CR-BK-24）', () {
      final all = [
        const ReservationTable(id: 'a', name: 'A1', seats: 4),
        ReservationTable(id: 'b', name: 'B1', seats: 4, onlyDate: DateTime(2026, 12, 25)),
        ReservationTable(id: 'c', name: 'C1', seats: 4, onlyDate: DateTime(2026, 12, 1)),
      ];
      bool taken(String n, DateTime? only) => tableNameTaken(all, n, only, today: DateTime(2026, 12, 20));
      expect(taken('A1', DateTime(2026, 12, 31)), isTrue, reason: '那天已經有每天都有的 A1');
      expect(taken('B1', null), isTrue, reason: '12/25 會有兩張 B1');
      expect(taken('B1', DateTime(2026, 12, 26)), isFalse);
      expect(taken('C1', null), isFalse, reason: '加開的那天已經過了');
    });
  });

  group('班表、權限', () {
    test('還沒到職的日子不排：到職前鎖住、到職後照常補（CR-HR-23）', () {
      final row = fixedDraftGaps(
          draft: const {3: '晚'}, live: const {}, locked: const {}, days: 6, past: 0, supportOnly: false, hireFrom: 5, leaveAfter: null);
      expect(row, {1: '', 2: '', 3: '晚', 4: ''});
    });

    test('老闆開「員工資料」給正職：邀不了店長；店長、老闆照舊（CR-DB-23）', () {
      List<Role> can(Role mine) => [for (final r in const [Role.manager, Role.staff, Role.parttime]) if (canInviteRole(mine, r)) r];
      expect(can(Role.owner), [Role.manager, Role.staff, Role.parttime]);
      expect(can(Role.manager), [Role.manager, Role.staff, Role.parttime]);
      expect(can(Role.staff), [Role.staff, Role.parttime]);
      expect(can(Role.parttime), [Role.parttime]);
    });

    test('同名的兩個人：一個只打上班、一個只打下班，不會湊成一對（CR-HR-35）', () {
      AttendanceExportRow row(String id, String? person, String type, int h) => AttendanceExportRow(
          personId: person, businessDate: DateTime(2026, 12, 16), personName: '小明', punchType: type,
          punchedAt: DateTime(2026, 12, 16, h), storeName: '店', source: 'qr', status: 'ok', flags: '', counted: true, punchId: id);
      final now = DateTime(2026, 12, 18);
      final rows = [row('in', 'p1', 'in', 12), row('out', 'p2', 'out', 20)];
      expect(missingOutPunchIds(rows, now), {'in'});
      expect(missingInPunchIds(rows), {'out'});
      // 資料庫還沒給 id：照店名＋名字，跟以前一樣
      final old = [row('in', null, 'in', 12), row('out', null, 'out', 20)];
      expect(missingOutPunchIds(old, now), isEmpty);
      expect(missingInPunchIds(old), isEmpty);
    });
  });
}
