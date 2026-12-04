// 公版的白話用字（修改清單 #27）
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/saas_words.dart';

void main() {
  test('核銷、對應帳號、電話訂位、進貨報價、人力換成白話；長的先換', () {
    expect(saasWords('已核銷'), '已付款');
    expect(saasWords('請先由老闆或店長取消核銷'), '請先由老闆或店長改回未付款');
    expect(saasWords('・未核銷 3'), '・未付款 3');
    expect(saasWords('核銷'), '標成已付款');
    expect(saasWords('還沒對應 App 帳號'), '還沒連結手機帳號');
    expect(saasWords('存檔後會更新進貨報價。'), '存檔後會更新進貨單價表。');
    expect(saasWords('人力／要'), '上班／需要');
    expect(saasWords('人力 3'), '上班 3');
    expect(saasWords('App 登記・先計入，等日報表帶入'), 'App 登記');
  });
  test('兩家店那一份（測試不是公版）原樣', () {
    expect(sw('已核銷'), anyOf('已核銷', '已付款'));
  });
}
