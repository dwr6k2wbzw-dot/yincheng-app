import 'package:yincheng_ops/zg_now.dart';
import 'package:intl/intl.dart';

import '../config.dart';

// 金額格式（從 common.dart 拆出來：不依賴 app_state，單元測試可以直接用）
final money = NumberFormat('#,##0', 'zh_TW');

/// 金額：負號放在錢字號前面（−$174,200，跟明細列同一種寫法），
/// 四捨五入後是 0 就不帶負號（不會出現「−$0」）。公版試用報告 2026-12-02
String ntd(num v) => _signed(money.format(v.abs()), v);

/// 要扣掉的金額（損益的租金、進貨…）：−$1,200；0 元寫 $0；本身是負的（退款）就寫正的
String ntdLess(num v) => ntd(-v);

String _signed(String abs, num v) => v < 0 && abs.replaceAll(RegExp(r'[0.,]'), '').isNotEmpty ? '−\$$abs' : '\$$abs';

/// 百分比：負的跟金額一樣用「−」，四捨五入後是 0 就不帶負號
String pct(double? v) {
  if (v == null) return '—';
  // 先算到萬分位再進位：資料庫給的 0.1545 乘 100 會變 15.4499…，直接取一位會寫 15.4%（GPT63E-02）
  final s = ((v.abs() * 1000 + 1e-9).round() / 10).toStringAsFixed(1);
  return v < 0 && s != '0.0' ? '−$s%' : '$s%';
}

/// 品項金額（0101 以分分配時可能有小數）：整數照 [ntd]，有角分就顯示到分——
/// 這樣畫面上每一列加起來剛好等於小計，不會因為四捨五入差 1 元
final _moneyCents = NumberFormat('#,##0.00', 'zh_TW');
String ntdExact(num v) {
  final c = (v * 100).round();
  return c % 100 == 0 ? ntd(c ~/ 100) : _signed(_moneyCents.format(c.abs() / 100), c);
}

/// 單獨出現的日期（到期日、最近進貨）：「1 月 2 日」，不寫「1/2」（旁邊有「2 件」時會看成二分之一）；
/// 不是今年的加上年份
String dateText(DateTime d, {DateTime? now}) {
  final y = (now ?? zgNow()).year;
  return d.year == y ? '${d.month} 月 ${d.day} 日' : '${d.year} 年 ${d.month} 月 ${d.day} 日';
}

/// 人數、份數這類一定是整數的數字：不帶小數（「125.0 位」→「125」）
String countText(num v) => money.format(v.round());

/// 一小段字整段不斷行（「冰塊」不會拆成兩行）：字跟字中間放 U+2060、空白換成不斷行空白
String noBreak(String s) => s.replaceAll(' ', '\u00A0').runes.map(String.fromCharCode).join('\u2060');

/// 頁首標題：公版只寫頁名（店名在主畫面最上面）；隱城／小城外照舊帶店名
/// （第四批驗收 2026-12-03：有的店名在前、有的在後、有的沒有）
String pageTitle(String page, String store, {bool storeFirst = false}) =>
    AppConfig.selfSignup ? page : (storeFirst ? '$store・$page' : '$page・$store');
