// 只給預覽用，不會合併：把 App 的時鐘撥到 2027/1/1 中午（台北），打開之後時間照常往下走。
// 做法跟每月的日期預演（tool/date_check/run.py）一樣：lib 裡的 DateTime.now() 換成 zgNow()。
final Duration _off = DateTime.parse('2027-01-01T12:00:00+08:00').difference(DateTime.now());
DateTime zgNow() => DateTime.now().add(_off);
