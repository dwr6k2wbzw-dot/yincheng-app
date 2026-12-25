// 收費前第 3 批「打卡配對碼」（ops 0290）的畫面：平板輸入配對碼、退出打卡模式、老闆設退出密碼。
// AppState 會載入網頁專用的程式，所以只能在瀏覽器跑：
//   flutter test --platform chrome test/kiosk_pair_screen_test.dart
@TestOn('browser')
library;

import 'package:yincheng_ops/zg_now.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/app_state.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/kiosk_pair.dart';
import 'package:yincheng_ops/screens/kiosk_pair_screen.dart';
import 'package:yincheng_ops/screens/kiosk_setup_sheet.dart';
import 'package:yincheng_ops/theme.dart';

Widget _app(DemoRepository repo, Widget home) =>
    AppScope(state: AppState(repo), child: MaterialApp(theme: buildTheme(StorePalette.gold), home: home));

/// 開一個視窗、記下關掉時回的值
class _Opener extends StatefulWidget {
  const _Opener(this.builder);
  final Widget Function(BuildContext) builder;
  @override
  State<_Opener> createState() => _OpenerState();
}

class _OpenerState extends State<_Opener> {
  Object? result = 'open';
  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: TextButton(
            key: const Key('open'),
            onPressed: () async {
              final r = await showDialog<bool>(context: context, builder: widget.builder);
              setState(() => result = r);
            },
            child: Text('result:$result'),
          ),
        ),
      );
}

/// 作廢配對碼要等一下；等的時候平板剛好配好（Codex P2）
class _SlowCancelRepo extends DemoRepository {
  final cancel = Completer<void>();
  final stateCall = Completer<String>();
  @override
  Future<String> kioskPairState(String pairingId) => stateCall.future;
  @override
  Future<void> kioskPairCancel(String pairingId) => cancel.future;
}

/// 記下作廢了哪一組配對碼
class _CancelSpyRepo extends DemoRepository {
  final cancelled = <String>[];
  @override
  Future<String> kioskPairState(String pairingId) async => 'waiting';
  @override
  Future<void> kioskPairCancel(String pairingId) async => cancelled.add(pairingId);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('平板輸入不對的配對碼：講原因、沒有登入', (tester) async {
    final repo = DemoRepository();
    await tester.pumpWidget(_app(repo, const KioskPairScreen()));
    await tester.enterText(find.byKey(const Key('kiosk-pair-input')), 'abc');
    await tester.tap(find.byKey(const Key('kiosk-pair-submit')));
    await tester.pumpAndSettle();
    expect(find.textContaining('8 個英文字母和數字'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('kiosk-pair-input')), 'ABCD-EFGH');
    await tester.tap(find.byKey(const Key('kiosk-pair-submit')));
    await tester.pumpAndSettle();
    expect(find.textContaining('配對碼不對'), findsOneWidget);
    expect(repo.isSignedIn, isFalse);
  });

  testWidgets('平板輸入範例碼：登入成配對的打卡平板', (tester) async {
    final repo = DemoRepository();
    await tester.pumpWidget(_app(repo, const KioskPairScreen(prefill: 'K7PM-3QXD')));
    await tester.tap(find.byKey(const Key('kiosk-pair-submit')));
    await tester.pumpAndSettle();
    expect(repo.isSignedIn, isTrue);
    expect((await tester.runAsync(repo.kioskPairMe))!.paired, isTrue);
  });

  testWidgets('退出打卡模式：打錯講還能試幾次；打對才退出', (tester) async {
    final repo = DemoRepository();
    await tester.runAsync(() => repo.kioskPairClaim(DemoRepository.demoPairCode));
    await tester.pumpWidget(_app(repo, _Opener((_) => const KioskExitDialog())));
    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('kiosk-exit-pin')), '1111');
    await tester.tap(find.byKey(const Key('kiosk-exit-submit')));
    await tester.pumpAndSettle();
    expect(find.textContaining('再錯 4 次'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('kiosk-exit-pin')), '2580');
    await tester.tap(find.byKey(const Key('kiosk-exit-submit')));
    await tester.pumpAndSettle();
    expect(find.text('result:true'), findsOneWidget);
    expect((await tester.runAsync(repo.kioskPairMe))!.unbound, isTrue);
  });

  testWidgets('老闆設退出密碼：太好猜、兩次不一樣都擋；設好回 true', (tester) async {
    final repo = DemoRepository();
    await tester.runAsync(() => repo.signIn('owner@demo', 'x'));
    await tester.pumpWidget(_app(repo, _Opener((_) => const KioskExitPinDialog(storeId: 'yc', first: true))));
    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('kiosk-exit-pin-a')), '1234');
    await tester.enterText(find.byKey(const Key('kiosk-exit-pin-b')), '1234');
    await tester.tap(find.byKey(const Key('kiosk-exit-pin-save')));
    await tester.pumpAndSettle();
    expect(find.textContaining('太好猜'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('kiosk-exit-pin-a')), '4826');
    await tester.enterText(find.byKey(const Key('kiosk-exit-pin-b')), '4827');
    await tester.tap(find.byKey(const Key('kiosk-exit-pin-save')));
    await tester.pumpAndSettle();
    expect(find.text('兩次輸入的不一樣'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('kiosk-exit-pin-b')), '4826');
    await tester.tap(find.byKey(const Key('kiosk-exit-pin-save')));
    await tester.pumpAndSettle();
    expect(find.text('result:true'), findsOneWidget);
    expect(await tester.runAsync(() => repo.kioskExitPinStatus('yc')), isTrue);
  });

  testWidgets('按關閉的時候平板剛好配好：只關配對視窗，底下那頁還在；連按關閉也只關一次', (tester) async {
    final repo = _SlowCancelRepo();
    final code = KioskPairCode(pairingId: 'p1', code: 'K7PM-3QXD', expiresAt: zgNow().add(const Duration(minutes: 10)));
    await tester.pumpWidget(_app(
        repo,
        _Opener((_) => KioskPairDialog(first: code, storeId: 'yc', poll: const Duration(milliseconds: 100)))));
    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
    // 第一次查詢已經送出去（還沒回來）
    await tester.pump(const Duration(milliseconds: 150));
    await tester.tap(find.text('關閉'));
    await tester.pump();
    await tester.tap(find.text('關閉'), warnIfMissed: false);
    await tester.pump();
    // 關的時候不能再開「改退出密碼」（不然作廢好了這個視窗就關不掉）
    expect(tester.widget<TextButton>(find.byKey(const Key('kiosk-exit-pin-change'))).onPressed, isNull);
    // 作廢還在等，這時查詢回來說配好了
    repo.stateCall.complete('done');
    await tester.pump();
    repo.cancel.complete();
    await tester.pumpAndSettle();
    expect(find.byType(KioskPairDialog), findsNothing);
    expect(find.byKey(const Key('open')), findsOneWidget);
    expect(find.text('result:false'), findsOneWidget);
  });

  testWidgets('按手機的返回鍵關掉配對視窗：配對碼一樣作廢', (tester) async {
    final repo = _CancelSpyRepo();
    final code = KioskPairCode(pairingId: 'p2', code: 'K7PM-3QXD', expiresAt: zgNow().add(const Duration(minutes: 10)));
    await tester.pumpWidget(_app(repo, _Opener((_) => KioskPairDialog(first: code, storeId: 'yc'))));
    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(repo.cancelled, ['p2']);
    expect(find.byType(KioskPairDialog), findsNothing);
    expect(find.text('result:false'), findsOneWidget);
  });
}
