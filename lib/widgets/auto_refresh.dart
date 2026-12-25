import 'package:yincheng_ops/zg_now.dart';
import 'dart:async';

import 'package:flutter/widgets.dart';

/// 自動更新（老闆 2026-10-24：別人在 App 新增訂位，這邊不用手動往下拉）。
/// - 每 [autoRefreshEvery] 安靜重讀一次（畫面不轉圈、不閃；讀取失敗就保留原本的畫面）。
/// - 從別的 App 切回來：超過 20 秒沒更新就馬上重讀。
/// - 上面蓋著別的頁面或對話框（例如正在填訂位資料）時先不讀，免得資料在手上變動。
mixin AutoRefresh<T extends StatefulWidget> on State<T>, WidgetsBindingObserver {
  Duration get autoRefreshEvery => const Duration(minutes: 1);

  /// 從別的 App（或瀏覽器別的分頁）切回來：距離上次更新超過這麼久才馬上重讀
  Duration get resumeMinAge => const Duration(seconds: 20);

  /// 安靜重讀：成功才換掉畫面上的資料；失敗請丟出錯誤（會被忽略，下次再試）。
  Future<void> autoRefresh();

  Timer? _arTimer;
  DateTime _arLast = zgNow();
  bool _arBusy = false;

  /// 使用者自己重新整理（往下拉、換日期、存檔）後呼叫：計時從這裡重新算。
  void markRefreshed() => _arLast = zgNow();

  /// 馬上安靜重讀一次（距離上次更新至少 [minAge]；上面蓋著別的頁面、對話框時不讀）
  Future<void> refreshNow([Duration minAge = Duration.zero]) => _arTick(minAge);

  /// 這一頁現在看不到（例如下方分頁切到別頁）：定時的自動重讀先跳過，切回來再讀
  bool get autoRefreshPaused => false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 計時器每 15 秒看一次（要更快的頁面照它的間隔，例如點單 10 秒；GPT CR-POS-38：原本寫 10 秒、實際 15 秒），
    // 距離上次更新滿 autoRefreshEvery 才真的讀；少算 1 秒，讀取花掉的時間才不會讓它多等一輪
    const base = Duration(seconds: 15), slack = Duration(seconds: 1);
    _arTimer = Timer.periodic(autoRefreshEvery < base ? autoRefreshEvery : base, (_) {
      if (!autoRefreshPaused) _arTick(autoRefreshEvery - slack);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _arTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 看不到的分頁（例如切到別的分頁的訂位頁）切回 App 時也不讀（程式審查 2026-12-08）
    if (state == AppLifecycleState.resumed && !autoRefreshPaused) _arTick(resumeMinAge);
  }

  Future<void> _arTick(Duration minAge) async {
    if (!mounted || _arBusy) return;
    if (ModalRoute.of(context)?.isCurrent == false) return;
    if (zgNow().difference(_arLast) < minAge) return;
    _arBusy = true;
    try {
      await autoRefresh();
    } catch (_) {
      // 網路不穩：保留原本的畫面，下次再試
    } finally {
      _arLast = zgNow();
      _arBusy = false;
    }
  }
}
