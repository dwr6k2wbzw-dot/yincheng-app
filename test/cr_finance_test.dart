import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/data/payable_pending.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/payables.dart';
import 'package:yincheng_ops/data/revenue_lines.dart';

void main() {
  test('AC-02 日結載入中才出現的匯款必須先取得分類，舊零值不影響', () {
    const cash = RevenueLine(id: 'cash', name: '現金', kind: 'pay', bucket: 'cash');
    const wire = RevenueLine(id: 'wire', name: '匯款', kind: 'pay', bucket: 'cash', active: false);
    const previous = RevenueLineSet([cash]);
    const current = RevenueLineSet([cash, wire]);
    const entry = <String, double>{'cash': 1000, 'wire': 500};
    expect(previous.coversAmounts(entry), isFalse);
    expect(current.coversAmounts(entry), isTrue);
    expect(previous.coversAmounts({'wire': 0}), isTrue);
    expect(RevenueLineSet.empty.coversAmounts(null), isTrue);
  });

  test('NEW-17 合併廠商比對原文，勾選後不遺失', () {
    final item = PayableItem.fromRow({
      'item_key': 'v:test', 'kind': 'vendor', 'due_date': '2030-01-10',
      'detail': '2 筆進貨・含 大同人力、乙公司',
    });
    expect(item.copyWith(paid: true).mergedMembers, '大同人力、乙公司');
    final localized = PayableItem(key: 'v:test', kind: 'vendor', name: '甲公司', amount: 10,
        dueDate: DateTime(2030, 1, 10), detail: '含 大同上班', originalDetail: '含 大同人力');
    expect(localized.mergedMembers, '大同人力');
  });

  test('AC-18 請求代號跨重開保留，依帳號、店、月份隔離，分頁獨立清除', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    PendingPayable instance([String user = 'u', String store = 'a', int month = 11]) =>
        PendingPayable(prefs, user, store, DateTime(2030, month));
    await instance().begin('request-one');
    expect(await instance().read(), 'request-one');
    expect(await instance('u', 'b').read(), isNull);
    expect(await instance('u', 'a', 12).read(), isNull);
    expect(await instance('other').read(), isNull);
    await instance().begin('request-two');
    await instance().finish('request-one');
    expect(await instance().read(), 'request-two');
    await instance().finish('request-two');
    expect(await instance().read(), isNull);
  });

  test('NEW-09 讀取資料庫的原始微秒版本與新增代號', () {
    const time = '2031-01-01T12:20:03.123456+00:00';
    final row = PayableManual.fromRow({'id': 'm', 'updated_at': time, 'request_id': 'r'});
    expect(row.updatedAtRaw, time);
    expect(row.requestId, 'r');
  });
}
