// 公版的白話用字（修改清單 #27，三份報告 2026-12-04）：兩家店照舊用原本的說法，公版換成一般店家聽得懂的。
// 用法：把畫面上的字包一層 sw('…')；兩家店那一份原樣回傳。
import '../config.dart';

/// 換字的順序：長的先換（「取消核銷」要在「核銷」前面）
const saasWordMap = <(String, String)>[
  // 公版的訂位頁工具改成上面有字的按鈕（修改清單 #31）
  ('按右上角「桌位設定」', '按上面的「桌位」'),
  ('（老闆可在右上角設定開啟）', '（老闆可按上面的「訂位設定」開啟）'),
  ('・先計入，等日報表帶入', ''),
  // 核銷照兩家店的說法（老闆 2026-12-10：進貨打勾是「單據核對過」，不是付了錢；付錢看待匯款的「已匯款」）
  ('對應 App 帳號', '連結手機帳號'),
  ('對應帳號', '連結手機帳號'),
  ('電話訂位', '手動新增訂位'),
  ('進貨報價', '進貨單價表'),
  ('訂位網址代號', '訂位網址結尾'),
  ('人力／要', '上班／需要'),
  ('人力', '上班'),
];

/// 照 [saasWordMap] 換字（不看是不是公版；測試用）
String saasWords(String s) {
  var out = s;
  for (final (a, b) in saasWordMap) {
    out = out.replaceAll(a, b);
  }
  return out;
}

/// 公版換成白話；兩家店原樣
String sw(String s) => AppConfig.selfSignup ? saasWords(s) : s;

/// 公版：帳號的「對應」說成「連結」（員工頁、邀請，修改清單 #30）；兩家店原樣
String swBind(String s) => AppConfig.selfSignup ? saasWords(s).replaceAll('對應', '連結') : s;
