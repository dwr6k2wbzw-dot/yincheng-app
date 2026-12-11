// 右上角 ⋯ →「AI」：「接到我的 AI」＋「AI 設定」合成一頁（老闆 2026-12-11）
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/repository.dart';

void main() {
  test('雲端程式寫的「AI 設定」換成新的位置', () {
    expect(friendlyError(Exception('message: 讀不到你的 AI 金鑰，請到「AI 設定」重新儲存,')),
        '讀不到你的 AI 金鑰，請到「AI → App 用我的金鑰」重新儲存');
  });
}
