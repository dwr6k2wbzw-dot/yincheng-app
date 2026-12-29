// 停在「連不上」的畫面，網路回來自己重讀，不用按重試（斷網超過半分鐘，網路回來營收、班表還停著；GPT 驗收 SP29，2026-12-29）
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/repository.dart';
import 'package:yincheng_ops/services/net_back.dart';
import 'package:yincheng_ops/widgets/lazy_indexed_stack.dart';
import 'package:yincheng_ops/widgets/retry_online.dart';

void main() {
  var online = false, asked = 0;
  setUp(() {
    online = false;
    asked = 0;
    NetBack.reset(probe: () async {
      asked++;
      return online;
    });
  });

  Widget app(Future<String> Function() read) => MaterialApp(home: Scaffold(body: _Page(read)));
  final failed = Exception('ClientException: Load failed, uri=https://x');
  Future<void> sec(WidgetTester t, int n) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(seconds: 1));
    }
  }

  testWidgets('還沒有網路只問、不重讀；網路回來 15 秒內自己重讀', (t) async {
    var reads = 0;
    await t.pumpWidget(app(() async => ++reads == 1 || !online ? throw failed : '10 月營收'));
    await t.pump();
    expect(find.text(noNetworkText), findsOneWidget);
    await sec(t, 120);
    expect(reads, 1, reason: '還沒有網路就重讀的話，畫面會一直轉圈又跳回來');
    expect(asked, inInclusiveRange(6, 12), reason: '越問越久，最久 15 秒一次');
    online = true;
    await sec(t, 16);
    expect(find.text('10 月營收'), findsOneWidget);
    expect(reads, 2);
    final n = asked;
    await sec(t, 60);
    expect(asked, n, reason: '讀到了就不再問');
  });

  testWidgets('網路是通的、重讀又失敗：越隔越久，最久一分鐘一次', (t) async {
    online = true;
    var reads = 0;
    await t.pumpWidget(app(() async {
      reads++;
      await Future<void>.delayed(const Duration(milliseconds: 200));
      throw failed;
    }));
    await sec(t, 5);
    expect(reads, 2, reason: '剛醒來那種一下子的，馬上就好');
    await sec(t, 300);
    expect(reads, inInclusiveRange(5, 9));
  });

  testWidgets('資料庫壞了三個小時：一直都是一分鐘一次，不會越問越快', (t) async {
    // 瀏覽器的位移超過 31 位會變成 0（一般的測試是超過 62 位變負的）：不擋的話，等越久反而一直重讀
    NetBack.reset(probe: () => ++asked > 400 ? Completer<bool>().future : Future.value(true));
    await t.pumpWidget(app(() async {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      throw failed;
    }));
    await sec(t, 3 * 3600);
    expect(asked, inInclusiveRange(150, 190));
  });

  testWidgets('切回 App、瀏覽器說網路回來了：馬上問，不用等', (t) async {
    await t.pumpWidget(app(() async => online ? '班表' : throw failed));
    await sec(t, 60);
    online = true;
    NetBack.one.now();
    for (var i = 0; i < 3; i++) {
      await t.pump();
    }
    expect(find.text('班表'), findsOneWidget);
  });

  testWidgets('問到一半又切回來：只重讀一次', (t) async {
    var reads = 0;
    NetBack.reset(probe: () => Future.delayed(const Duration(seconds: 2), () => true));
    await t.pumpWidget(app(() async => ++reads == 1 ? throw failed : '班表'));
    await sec(t, 4);
    NetBack.one.now();
    await t.pump(const Duration(milliseconds: 500));
    NetBack.one.now();
    await sec(t, 4);
    expect(find.text('班表'), findsOneWidget);
    expect(reads, 2);
  });

  testWidgets('讀好之後過很久又斷線：從頭算，幾秒就重讀', (t) async {
    var now = DateTime(2026, 12, 29, 20);
    NetBack.reset(probe: () async => true, clock: () => now);
    for (final wait in [0, 5]) {
      now = now.add(Duration(minutes: wait));
      var reads = 0;
      await t.pumpWidget(app(() async => ++reads == 1 ? throw failed : '班表'));
      await sec(t, 5);
      expect(find.text('班表'), findsOneWidget);
    }
  });

  testWidgets('App 在背景不問；切回來才問', (t) async {
    await t.pumpWidget(app(() async => online ? '班表' : throw failed));
    await t.pump();
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      t.binding.handleAppLifecycleStateChanged(s);
    }
    await sec(t, 1);
    final n = asked;
    await sec(t, 60);
    expect(asked, n);
    online = true;
    for (final s in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      t.binding.handleAppLifecycleStateChanged(s);
    }
    await sec(t, 2);
    expect(find.text('班表'), findsOneWidget);
  });

  testWidgets('離開那一頁了，不再問、不重讀', (t) async {
    online = true;
    await t.pumpWidget(app(() async => throw failed));
    await t.pump();
    await t.pumpWidget(const SizedBox());
    await sec(t, 30);
    expect(asked, 0);
  });

  testWidgets('在別的分頁、被別頁蓋住的不重讀；切回來那一下馬上讀（GPT 複驗 SP30）', (t) async {
    final reads = [0, 0];
    Future<String> read(int i) async {
      reads[i]++;
      return online ? '第 $i 頁好了' : throw failed;
    }

    final nav = GlobalKey<NavigatorState>();
    final pages = [for (var i = 0; i < 2; i++) _Page(() => read(i))];
    Future<void> tab(int i) => t.pumpWidget(MaterialApp(
        navigatorKey: nav,
        home: Material(child: LazyIndexedStack(index: i, ids: const ['交接', '班表'], scope: '店', children: pages))));
    await tab(0);
    await t.pump();
    await tab(1);
    await t.pump();
    expect(reads, [1, 1]);
    online = true;
    await sec(t, 30);
    expect(reads, [1, 2], reason: '只重讀正在看的那一頁：交接一讀就算看過，沒看到的不能變成已讀');

    online = false;
    unawaited(nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('別頁')))));
    await sec(t, 2);
    await tab(0); // 被蓋住的時候換分頁，也還是看不到
    online = true;
    await sec(t, 30);
    expect(reads, [1, 2]);
    nav.currentState!.pop();
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    await t.pump();
    expect(reads, [2, 2], reason: '回來看到了，不用再等');
    expect(find.text('第 0 頁好了'), findsOneWidget);
  });

  testWidgets('上一次重讀還沒回來，不再送第二次；真的回不來，一分鐘後再試（GPT 複驗 SP30）', (t) async {
    online = true;
    final sent = <Completer<void>>[];
    Future<void> load() {
      sent.add(Completer());
      return sent.last.future;
    }

    await t.pumpWidget(MaterialApp(home: RetryOnline(onRetry: load, child: const SizedBox())));
    await sec(t, 45);
    expect(sent, hasLength(1), reason: '兩次一起跑，先送的晚回來會蓋掉後來讀到的');
    await sec(t, 60);
    expect(sent, hasLength(2));
    sent.last.completeError(failed);
    await sec(t, 60);
    expect(sent, hasLength(3), reason: '回來了（又失敗）就照平常的間隔再試');
    await t.pumpWidget(const SizedBox());
    await sec(t, 60);
  });

  testWidgets('一次好幾頁都停著：一起重讀，只問一次', (t) async {
    var reads = 0;
    Future<String> read() async {
      reads++;
      return online ? '好了' : throw failed;
    }

    await t.pumpWidget(MaterialApp(home: Column(children: [for (var i = 0; i < 3; i++) Expanded(child: _Page(read))])));
    await t.pump();
    online = true;
    await sec(t, 4);
    expect(find.text('好了'), findsNWidgets(3));
    expect((reads, asked), (6, 1));
  });
}

class _Page extends StatefulWidget {
  _Page(this.read) : super(key: UniqueKey());
  final Future<String> Function() read;
  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  late Future<String> _future = widget.read();
  @override
  Widget build(BuildContext context) => FutureBuilder(
      future: _future,
      builder: (_, snap) => snap.connectionState != ConnectionState.done
          ? const Center(child: CircularProgressIndicator())
          : snap.hasError
              ? RetryOnline(
                  onRetry: () => setState(() {
                        _future = widget.read();
                      }),
                  child: Text(friendlyError(snap.error!)))
              : Text(snap.data!));
}
