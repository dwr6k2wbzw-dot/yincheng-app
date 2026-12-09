import 'package:flutter/material.dart';

/// 跟 IndexedStack 一樣一次只顯示一頁，但每一頁「第一次顯示時才建立」；看過的留著（捲動位置、輸入都保留）。
///
/// 為什麼（2026-11-30 健檢）：原本下方五個分頁在 App 一打開就全部建立、同時載入資料，
/// 一台裝置一分鐘送出 100 多個請求，資料庫要排隊，偶爾等 5～18 秒才出現資料。
///
/// [ids] 是每一頁的代號（頁面的位置可能會變，例如前面多插一頁；代號不變）。
/// [scope] 變了（例如換店家）就當成全部沒看過，重新算。
class LazyIndexedStack extends StatefulWidget {
  const LazyIndexedStack({
    super.key,
    required this.index,
    required this.ids,
    required this.scope,
    required this.children,
  }) : assert(ids.length == children.length);

  final int index;
  final List<String> ids;
  final Object scope;
  final List<Widget> children;

  @override
  State<LazyIndexedStack> createState() => _LazyIndexedStackState();
}

class _LazyIndexedStackState extends State<LazyIndexedStack> {
  final Set<String> _seen = {};

  @override
  void didUpdateWidget(LazyIndexedStack old) {
    super.didUpdateWidget(old);
    if (old.scope != widget.scope) _seen.clear();
  }

  @override
  Widget build(BuildContext context) {
    _seen.add(widget.ids[widget.index]);
    return IndexedStack(
      index: widget.index,
      children: [
        // 看不到的分頁停掉動畫；分頁也能用 TickerMode.valuesOf 知道自己被切回來（總覽回來時重讀，試用報告 2026-12-02）。
        // 看不到的分頁也關掉 Hero：每個分頁的浮動按鈕都是同一個預設 tag，看過兩個有浮動按鈕的分頁之後，
        // 每次開另外的頁面、按返回都會撞在一起出錯（兩份實測 12/9：返回時跳「Uncaught main.dart.js」、盤點完回來沒更新）
        for (var i = 0; i < widget.children.length; i++)
          _seen.contains(widget.ids[i])
              ? HeroMode(
                  enabled: i == widget.index,
                  child: TickerMode(enabled: i == widget.index, child: widget.children[i]))
              : const SizedBox.shrink(),
      ],
    );
  }
}
