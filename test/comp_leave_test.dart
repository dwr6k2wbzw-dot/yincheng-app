// 未休／補休自動累計（老闆 2026-12-02）
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/comp_leave.dart';

void main() {
  test('沒休完的加進去、多休的扣掉，一路累計', () {
    expect(
        compLeaveBalance([
          (manual: null, shouldOff: 9, taken: 8), // +1
          (manual: null, shouldOff: 10, taken: 10), // 0
          (manual: null, shouldOff: 9, taken: 7), // +2
        ]),
        3);
  });

  test('補休不夠扣時是負數', () {
    expect(compLeaveBalance([(manual: null, shouldOff: 9, taken: 11)]), -2);
    expect(compLeaveEnd(1, shouldOff: 9, taken: 12), -2);
  });

  test('沒填應休的月份不加不扣', () {
    expect(compLeaveBalance([(manual: null, shouldOff: 9, taken: 7), (manual: null, shouldOff: null, taken: 20)]), 2);
    expect(compLeaveEnd(null, shouldOff: null, taken: 3), isNull);
  });

  test('手動填的月底數字優先，之後從它接著算', () {
    expect(
        compLeaveBalance([
          (manual: null, shouldOff: 11, taken: 12), // -1
          (manual: 0, shouldOff: 10, taken: 11), // 手動改成 0
          (manual: null, shouldOff: 9, taken: 8), // +1
        ]),
        1);
    expect(compLeaveEnd(5, manual: 2, shouldOff: 9, taken: 0), 2);
  });

  test('小城外：接 10 月紙本的數字，11 月沒填應休不算，12 月應休 9 休 9', () {
    expect(
        compLeaveBalance([
          (manual: 3, shouldOff: null, taken: 10),
          (manual: null, shouldOff: null, taken: 8),
          (manual: null, shouldOff: 9, taken: 9),
        ]),
        3);
  });

  test('完全沒有資料是 null（畫面顯示「—」）', () {
    expect(compLeaveBalance(const []), isNull);
  });
}
