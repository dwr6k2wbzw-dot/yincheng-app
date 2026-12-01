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
        for (var i = 0; i < widget.children.length; i++)
          _seen.contains(widget.ids[i]) ? widget.children[i] : const SizedBox.shrink(),
      ],
    );
  }
}
