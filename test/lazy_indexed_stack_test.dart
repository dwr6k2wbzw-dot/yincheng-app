// 2026-11-30 健檢：下方分頁第一次點到才建立、載入（原本一打開 App 五個分頁同時載入，資料庫要排隊）。
// 這裡測：沒看過的不建立、看過的留著不重建、換店家重新算、前面多插一頁時原本的頁不會被重建。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/widgets/lazy_indexed_stack.dart';

/// 記下自己被建立（＝開始載入資料）幾次、被丟掉幾次
class _Page extends StatefulWidget {
  const _Page(this.name, this.log, {super.key});
  final String name;
  final List<String> log;
  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  int taps = 0;
  @override
  void initState() {
    super.initState();
    widget.log.add('init ${widget.name}');
  }

  @override
  void dispose() {
    widget.log.add('dispose ${widget.name}');
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      TextButton(onPressed: () => setState(() => taps++), child: Text('${widget.name} 按了 $taps 次'));
}

void main() {
  Widget host(List<String> log, {required int index, required List<String> ids, String scope = 'yc'}) => MaterialApp(
        home: Scaffold(
          body: LazyIndexedStack(
            index: index,
            ids: ids,
            scope: scope,
            children: [for (final id in ids) _Page(id, log, key: ValueKey('$id-$scope'))],
          ),
        ),
      );

  const five = ['總覽', '營收', '進貨', '庫存', '班表'];

  testWidgets('一打開只建立目前這一頁，其他四頁不建立（不載入）', (t) async {
    final log = <String>[];
    await t.pumpWidget(host(log, index: 0, ids: five));
    expect(log, ['init 總覽']);
    expect(find.text('總覽 按了 0 次'), findsOneWidget);
    expect(find.textContaining('營收'), findsNothing);
    expect(find.textContaining('班表'), findsNothing);
  });

  testWidgets('點到才建立；看過的留著，切回去不重建、狀態還在', (t) async {
    final log = <String>[];
    await t.pumpWidget(host(log, index: 0, ids: five));
    await t.tap(find.text('總覽 按了 0 次'));
    await t.pump();
    expect(find.text('總覽 按了 1 次'), findsOneWidget);

    await t.pumpWidget(host(log, index: 2, ids: five)); // 點「進貨」
    expect(log, ['init 總覽', 'init 進貨']);
    expect(find.text('進貨 按了 0 次'), findsOneWidget);

    await t.pumpWidget(host(log, index: 0, ids: five)); // 回「總覽」
    expect(log, ['init 總覽', 'init 進貨'], reason: '回到看過的分頁不能重新載入');
    expect(find.text('總覽 按了 1 次'), findsOneWidget, reason: '狀態要留著');

    await t.pumpWidget(host(log, index: 4, ids: five)); // 點「班表」
    expect(log, ['init 總覽', 'init 進貨', 'init 班表']);
    expect(log.where((e) => e.startsWith('dispose')), isEmpty);
  });

  testWidgets('重畫很多次也不會把沒看過的分頁建立出來', (t) async {
    final log = <String>[];
    for (var i = 0; i < 5; i++) {
      await t.pumpWidget(host(log, index: 1, ids: five));
    }
    expect(log, ['init 營收']);
  });

  testWidgets('換店家：全部重新算，只建立目前這一頁', (t) async {
    final log = <String>[];
    await t.pumpWidget(host(log, index: 0, ids: five));
    await t.pumpWidget(host(log, index: 3, ids: five));
    expect(log, ['init 總覽', 'init 庫存']);
    log.clear();

    await t.pumpWidget(host(log, index: 3, ids: five, scope: 'xc'));
    expect(log.where((e) => e.startsWith('init')), ['init 庫存'], reason: '新店家只載入目前這一頁');
    expect(log.where((e) => e.startsWith('dispose')).toSet(), {'dispose 總覽', 'dispose 庫存'}, reason: '舊店家看過的頁要丟掉');
    expect(find.text('庫存 按了 0 次'), findsOneWidget);
  });

  testWidgets('前面多插一頁（打卡頁是背景讀到才插在最前面）：原本看過的頁還在，不用再點一次才載入', (t) async {
    final log = <String>[];
    await t.pumpWidget(host(log, index: 0, ids: const ['交接', '庫存', '班表']));
    expect(log, ['init 交接']);

    // 打卡頁插到最前面、還沒選過分頁 → 顯示第一頁（打卡）
    await t.pumpWidget(host(log, index: 0, ids: const ['打卡', '交接', '庫存', '班表']));
    expect(find.text('打卡 按了 0 次'), findsOneWidget);
    expect(log.where((e) => e == 'init 打卡').length, 1);
    // 交接是看過的：位置往後移了一格，但還留在畫面樹裡（跟原本的 IndexedStack 一樣，位置變了會重建一次）
    expect(find.text('交接 按了 0 次', skipOffstage: false), findsOneWidget);
    // 沒看過的還是不建立
    expect(log.where((e) => e.contains('庫存') || e.contains('班表')), isEmpty);

    // 切到交接：已經在了，不會再多建立一次
    final before = log.length;
    await t.pumpWidget(host(log, index: 1, ids: const ['打卡', '交接', '庫存', '班表']));
    expect(log.length, before);
    expect(find.text('交接 按了 0 次'), findsOneWidget);
  });

  testWidgets('分頁少了（例如權限變了）也不會出錯', (t) async {
    final log = <String>[];
    await t.pumpWidget(host(log, index: 4, ids: five));
    await t.pumpWidget(host(log, index: 1, ids: const ['交接', '庫存']));
    expect(find.text('庫存 按了 0 次'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  // 試用報告 2026-12-02：總覽靠 TickerMode.valuesOf 知道自己被切回來，回來時才補讀剛登記的營收、進貨
  testWidgets('只有目前這一頁的 TickerMode 是開的；切回來會通知那一頁', (t) async {
    final seen = <String, List<bool>>{};
    Widget probe(String id) => Builder(builder: (c) {
          (seen[id] ??= []).add(TickerMode.valuesOf(c).enabled);
          return Text(id);
        });
    Widget at(int i) => MaterialApp(
          home: LazyIndexedStack(index: i, ids: const ['總覽', '營收'], scope: 'yc', children: [probe('總覽'), probe('營收')]),
        );
    await t.pumpWidget(at(0));
    expect(seen['總覽']!.last, isTrue);
    await t.pumpWidget(at(1));
    expect(seen['總覽']!.last, isFalse);
    expect(seen['營收']!.last, isTrue);
    await t.pumpWidget(at(0));
    expect(seen['總覽']!.last, isTrue);
    expect(seen['營收']!.last, isFalse);
  });
}
