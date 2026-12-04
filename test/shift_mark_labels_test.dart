import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/shift_marks.dart';

// ops 0196（修改清單 #26）：班別代碼照舊，另外加中文名稱；只有公版畫面顯示
void main() {
  test('讀資料列：有名稱帶名稱、空白當作沒有', () {
    ShiftMarkOption row(Object? label) =>
        ShiftMarkOption.fromRow({'id': 'x', 'kind': 'code', 'mark': 'L', 'time_range': '10:30-15:00', 'sort_order': 1, 'label': label});
    expect(row('午班').label, '午班');
    expect(row(null).label, isNull);
    expect(row('').label, isNull);
    // 資料庫還沒有這一欄（舊欄位讀法）
    expect(ShiftMarkOption.fromRow({'id': 'x', 'kind': 'code', 'mark': 'L', 'time_range': '10:30-15:00'}).label, isNull);
  });

  test('隱城／小城外這一份（沒有 SELF_SIGNUP）一律顯示代碼', () {
    const o = ShiftOptions([
      ShiftMarkOption(kind: 'code', mark: 'B', timeRange: '17:00-00:30', label: '晚班'),
    ]);
    expect(storeCodeLabels(o), isEmpty);
    expect(storeCodeLabels(null), isEmpty);
  });
}
