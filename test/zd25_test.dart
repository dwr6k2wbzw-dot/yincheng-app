// GPT 上線總驗收 2026-12-25（ZD25）的 7 件：規則那一半。畫面在 easier_screen_test、pos_small_saas_screen_test，
// 客人的狀態頁在 tool/book_check/order_check.cjs。人名、金額都是虛構的。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/pos.dart';
import 'package:yincheng_ops/data/purchase_export.dart';
import 'package:yincheng_ops/data/repository.dart';
import 'package:yincheng_ops/data/subscription.dart';
import 'package:yincheng_ops/services/export_xlsx.dart';

Reservation _res(DateTime day, String time) => Reservation(
    id: 'r', date: day, time: time, party: 2, name: '測試', phone: '', status: 'confirmed', source: 'app', createdAt: DateTime.utc(2026, 12, 1));

PosOrder _order(DateTime? pickup) =>
    PosOrder(id: 'o', bizDate: DateTime(2026, 12, 25), number: 6, total: 140, createdAt: DateTime.utc(2026, 12, 25, 6), pickupAt: pickup);

void main() {
  test('ZD25-02 半夜的訂位寫真的到店那一天，跨月、跨年都對', () {
    final today = DateTime(2026, 12, 25);
    String t(DateTime d, String h) => [reservationWhenText(_res(d, h), today), if (reservationNightText(_res(d, h)) case final n?) n].join('・');
    expect(t(DateTime(2026, 12, 28), '19:00'), '12/28（一） 19:00');
    expect(t(DateTime(2026, 12, 28), '23:59'), '12/28（一） 23:59');
    expect(t(DateTime(2026, 12, 28), '00:00'), '12/29（二） 00:00 凌晨・12/28 那晚的訂位');
    expect(t(DateTime(2026, 12, 31), '00:30'), '2027/1/1（五） 00:30 凌晨・12/31 那晚的訂位');
    expect(t(DateTime(2027, 1, 1), '00:30'), '2027/1/2（六） 00:30 凌晨・1/1 那晚的訂位');
    expect(t(DateTime(2026, 12, 31), '05:59'), startsWith('2027/1/1'));
    expect(t(DateTime(2026, 12, 31), '06:00'), '12/31（四） 06:00');
  });

  test('ZD25-03 離來拿還有 1 小時以上的，完成前先問', () {
    final now = DateTime.utc(2026, 12, 25, 6);
    expect(posDoneTooEarly(_order(null), now), isFalse);
    expect(posDoneTooEarly(_order(now.add(const Duration(minutes: 60))), now), isFalse);
    expect(posDoneTooEarly(_order(now.add(const Duration(minutes: 61))), now), isTrue);
    expect(posDoneTooEarly(_order(now.add(const Duration(days: 1))), now), isTrue);
    expect(posDoneTooEarly(_order(now.subtract(const Duration(hours: 3))), now), isFalse, reason: '過了時間的不問');
  });

  test('ZD25-05 寫的筆數＝檔案裡的筆數：被取代的不算', () {
    Purchase buy(String id, {String? by}) => Purchase(
        id: id, purchaseDate: DateTime(2026, 11, 3), categoryCode: 'c1', amount: 100, paidBy: 'monthly',
        reconciled: false, source: 'app', supersededBy: by);
    expect([for (final p in exportedPurchases(PurchaseExport([buy('a'), buy('b', by: 'a'), buy('c')]))) p.id], ['a', 'c']);
  });

  test('ZD25-07 申請刪除中：不叫他按已經不在的「聯絡開通」', () {
    for (final status in ['trial', 'active', 'past_due', 'cancelled']) {
      final s = SubscriptionStatus(managed: true, status: status, access: 'readonly', closing: true, deleteAfter: DateTime.now().add(const Duration(days: 90)));
      expect(payByContactText(s), isNot(contains('聯絡開通')), reason: status);
      expect(payByContactText(s), contains('恢復，繼續使用'), reason: status);
      expect(payWhenText(s), '申請刪除中，不用付', reason: status);
    }
    final late = SubscriptionStatus(managed: true, status: 'cancelled', access: 'readonly', closing: true, deleteAfter: DateTime.now().subtract(const Duration(days: 1)));
    expect(payByContactText(late), isNot(contains('恢復')), reason: '過了保留期限沒有那顆按鈕');
    expect(payByContactText(const SubscriptionStatus(managed: true, status: 'past_due', access: 'readonly')), contains('聯絡開通'));
  });

  test('ZD25-01 線上刷卡開放前，條款不能寫每月自動扣款；開放時兩邊要一起改', () {
    final terms = File('tool/legal/terms.html').readAsStringSync();
    expect(terms.contains('目前不會自動扣款'), !selfPayOpen, reason: 'selfPayOpen 改了，條款第 4～6 條也要跟著改');
    expect(terms, isNot(contains('以信用卡每月自動扣款')));
    expect(terms, isNot(contains('扣款失敗')));
  });
}
