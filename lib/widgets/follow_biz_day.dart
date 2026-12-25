import 'dart:async';

import 'package:flutter/widgets.dart';

import '../data/models.dart';

/// 現在是哪個營業日；測試換掉它就能「過一天」
@visibleForTesting
DateTime Function() followBizDayClock = bizToday;

/// App 開著沒關、隔天再回來（櫃檯平板一直開著、手機切走再切回）：原本停在「今天」「這個月」的畫面，
/// 換日之後自己換到新的一天（程式碼檢查 2026-12-25 第 5 件：訂位頁隔天還停在昨天、班表的「你的下一班」還寫昨天那班）。
///
/// - 每 30 秒、從別的 App 切回來時，看一次營業日（[bizToday]）換了沒。
/// - 上面蓋著別的頁面、對話框時先不換（正在填的東西不能在手上變掉），關掉之後再換。
/// - 只換「原本就停在今天／這個月」的；自己切到別天、別的月份看的不動，由各頁的 [onBizDayChanged] 判斷。
mixin FollowBizDay<T extends StatefulWidget> on State<T> {
  static const _every = Duration(seconds: 30);

  DateTime _seen = followBizDayClock();
  Timer? _timer;
  AppLifecycleListener? _life;

  /// 換日了：[was] 是原本的營業日，[now] 是新的營業日
  void onBizDayChanged(DateTime was, DateTime now);

  @override
  void initState() {
    super.initState();
    _seen = followBizDayClock();
    _life = AppLifecycleListener(onResume: checkBizDay);
    _timer = Timer.periodic(_every, (_) => checkBizDay());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _life?.dispose();
    super.dispose();
  }

  /// 現在看一次換日了沒（平常由計時器、切回 App 時呼叫）
  void checkBizDay() {
    if (!mounted) return;
    final now = followBizDayClock();
    if (now == _seen) return;
    if (ModalRoute.of(context)?.isCurrent == false) return;
    final was = _seen;
    _seen = now;
    onBizDayChanged(was, now);
  }
}

/// [month] 是不是 [day] 那個月
bool isMonthOf(DateTime month, DateTime day) =>
    month.year == day.year && month.month == day.month;
