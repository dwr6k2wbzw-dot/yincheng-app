import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/models.dart';

// ops 0187：進貨的成本算到下個月（老闆 2026-12-03）
Map<String, dynamic> _row(Object? shifts, {String? period = '2026-11-01'}) => {
      'id': 'p1',
      'purchase_date': '2026-11-30',
      'period_month': period,
      'category_code': 'xc_bar_food',
      'amount': 3600,
      'paid_by': 'vendor',
      'purchase_cost_shifts': shifts,
    };

void main() {
  test('有記號＝算到下個月（陣列或物件都接）', () {
    for (final s in [
      [
        {'purchase_id': 'p1'}
      ],
      {'purchase_id': 'p1'}
    ]) {
      final p = Purchase.fromRow(_row(s));
      expect(p.nextMonth, isTrue);
      expect(p.bookMonth, DateTime(2026, 11));
      expect(p.costMonth, DateTime(2026, 12));
    }
  });

  test('沒有記號＝照原本的月份；12 月算到隔年 1 月', () {
    expect(Purchase.fromRow(_row(null)).nextMonth, isFalse);
    expect(Purchase.fromRow(_row(const [])).costMonth, DateTime(2026, 11));
    final dec = Purchase.fromRow({..._row(const [{'purchase_id': 'p1'}]), 'period_month': '2026-12-01'});
    expect(dec.costMonth, DateTime(2027, 1));
  });

  test('資料庫還沒有歸屬月份時用進貨日的月份', () {
    final p = Purchase.fromRow(_row(null, period: null));
    expect(p.bookMonth, DateTime(2026, 11));
  });

  // GPT63D-01：讀記號的查詢失敗、改走不含記號的讀法時，這一欄整個不在 → 不能說成本算在當月
  test('查詢有帶記號欄位才算讀到；沒帶＝讀不到', () {
    expect(Purchase.fromRow(_row(null)).costMonthKnown, isTrue);
    final noKey = Map<String, dynamic>.from(_row(null))..remove('purchase_cost_shifts');
    final p = Purchase.fromRow(noKey);
    expect(p.costMonthKnown, isFalse);
    expect(p.nextMonth, isFalse);
  });

  // purchase_cost_shifts 有兩條外鍵連到 purchases：嵌入沒指定外鍵，伺服器回 PGRST201，
  // App 就整批改走不含記號的讀法（GPT63D-01）。擋住之後又寫回沒指定的嵌入
  test('讀記號的查詢一定指定外鍵', () {
    final src = File('lib/data/supabase_repository.dart').readAsStringSync();
    expect(RegExp(r"purchase_cost_shifts(\(|!inner)").hasMatch(src), isFalse);
    expect(src, contains('purchase_cost_shifts!purchase_cost_shifts_store_id_purchase_id_fkey'));
  });
}
