// 由瀏覽器測試入口註冊。使用虛構單據與可控的相機事件，不要求實體相機。
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/vendor_check.dart';
import 'package:yincheng_ops/screens/vendor_camera_screen.dart';
import 'package:yincheng_ops/services/vendor_camera.dart';
import 'package:yincheng_ops/theme.dart';

final _month = DateTime(2026, 11);

class _Camera implements VendorCamera {
  late bool Function(VendorCameraEvent) emit;
  int frame = 0;
  bool stopped = false;

  @override
  Widget preview() => const SizedBox(key: Key('fake-camera'));

  @override
  void start(bool Function(VendorCameraEvent) onEvent) => emit = onEvent;

  @override
  void stop() => stopped = true;

  // 故意允許過期相機回呼，驗證移到背景、停止、離頁後都不能儲存。
  void leave() => emit(const VendorCameraEvent(VendorCameraKind.pageLeft));

  bool read(int i, {bool number = true, String store = '測試店'}) => emit(VendorCameraEvent(
    VendorCameraKind.sample,
    frameId: ++frame,
    confidence: 95,
    text: [
      '店名：$store', '廠商：測試行', '日期：2026/11/0${i + 2}',
      if (number) '單號：A-000$i',
      '總計：${i}23.45',
    ].join('\n'),
  ));
}

class _Fixture {
  VendorCheck current = VendorCheck(
    vendor: '測試行', snapshot: 's', month: _month, enabled: true,
    rows: [
      for (var i = 1; i <= 3; i++)
        VendorCheckRow(
          id: 'p$i', stamp: 'v$i', vendor: '測試行', day: DateTime(2026, 11, i + 2),
          slip: 'A-000$i', cents: i * 10000 + 2345,
        ),
    ],
  );
  final sessions = <_Camera>[];
  int calls = 0;
  bool allowed = true;
  bool stale = false;
  bool offline = false;
  Completer<void>? wait;

  Future<VendorCheck> save(VendorCheck before, String id, String status, String note) async {
    calls++;
    if (offline) throw TimeoutException('連線逾時');
    if (!identical(current, before)) throw StateError('舊版本');
    if (wait != null) await wait!.future;
    final next = applyVendorCheckDemo(before, 'mark', {'id': id, 'status': status, 'note': note});
    current = next;
    return stale ? VendorCheck.fromJson({...next.toJson(), 'revision': next.revision + 1}, month: _month) : next;
  }
}

Finder _button(String name) => find.byKey(Key('vendor-camera-$name'));

Future<void> _tap(WidgetTester tester, String key) async {
  final finder = _button(key);
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Future<_Fixture> _open(WidgetTester tester, {double width = 360, double height = 640}) async {
  tester.view.devicePixelRatio = 3;
  tester.view.physicalSize = Size(width * 3, height * 3);
  addTearDown(tester.view.reset);
  final f = _Fixture();
  await tester.pumpWidget(MaterialApp(
    theme: buildTheme(StorePalette.gold),
    home: Scaffold(body: Builder(builder: (context) => TextButton(
      key: const Key('vendor-camera-open'),
      onPressed: () => showVendorCamera(
        context, storeName: '測試店', month: _month, current: f.current, save: f.save,
        canContinue: () => f.allowed,
        createCamera: () {
          final camera = _Camera();
          f.sessions.add(camera);
          return camera;
        },
      ),
      child: const Text('相機'),
    ))),
  ));
  await _tap(tester, 'open');
  expect(f.sessions, isEmpty);
  expect(find.textContaining('不上傳'), findsOneWidget);
  await _tap(tester, 'start');
  expect(find.byKey(const Key('fake-camera')), findsOneWidget);
  return f;
}

Future<void> _first(WidgetTester tester, _Fixture f, {bool trust = true}) async {
  final camera = f.sessions.last;
  expect(camera.read(1), isFalse);
  await tester.pump();
  expect(_button('confirm'), findsNothing);
  expect(camera.read(1), isTrue);
  await tester.pump();
  expect(find.textContaining('A-0001'), findsOneWidget);
  expect(f.calls, 0);
  if (trust) await _tap(tester, 'trust');
  await _tap(tester, 'confirm');
  expect(f.calls, 1);
}

void registerVendorCameraBrowserTests() {
  group('手機相機翻單', () {
    testWidgets('先確認第一張和本次版型，前張離開才能繼續，重讀不重存，撤回只清最後一張', (tester) async {
      final f = await _open(tester);
      final camera = f.sessions.single;
      await _first(tester, f);
      expect(f.current.marks['p1']?.note, contains('人工'));
      camera..read(2)..read(2);
      expect(f.calls, 1);
      camera..leave()..read(1)..read(1);
      await tester.pumpAndSettle();
      expect(find.textContaining('這張已核對'), findsOneWidget);
      expect(f.calls, 1);
      camera..leave()..read(2);
      expect(f.calls, 1);
      camera..read(2)..read(2);
      await tester.pumpAndSettle();
      expect(f.calls, 2);
      expect(f.current.marks['p2']?.note, contains('自動'));
      expect(f.current.done, isFalse);
      await _tap(tester, 'undo');
      expect(camera.stopped, isTrue);
      expect(f.current.marks.keys, ['p1']);
      await _tap(tester, 'back');
      expect(_button('open'), findsOneWidget);
    });

    testWidgets('320×568 未勾選不會自動，移動取消候選，缺號只有人工核對', (tester) async {
      final f = await _open(tester, width: 320, height: 568);
      final camera = f.sessions.single;
      await _first(tester, f, trust: false);
      camera..leave()..read(2)..read(2);
      await tester.pumpAndSettle();
      expect(_button('confirm'), findsOneWidget);
      expect(f.calls, 1);
      camera.emit(const VendorCameraEvent(VendorCameraKind.interrupt));
      await tester.pump();
      expect(_button('confirm'), findsNothing);
      camera..leave()..read(2, number: false)..read(2, number: false);
      await tester.pump();
      expect(_button('trust'), findsNothing);
      await _tap(tester, 'confirm');
      expect(f.current.marks['p2']?.note, contains('人工'));
      await _tap(tester, 'back');
      expect(camera.stopped, isTrue);
    });

    testWidgets('儲存中切背景立即關閉，遲到的結果不重啟相機或授權', (tester) async {
      final f = await _open(tester);
      final camera = f.sessions.single;
      f.wait = Completer<void>();
      await _first(tester, f);
      camera..leave()..read(2)..read(2);
      expect(f.calls, 1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(camera.stopped, isTrue);
      f.wait!.complete();
      await tester.pumpAndSettle();
      expect(f.current.marks.length, 1);
      expect(f.sessions.length, 1);
      await _tap(tester, 'start');
      camera..leave()..read(2)..read(2);
      f.sessions.last..read(2)..read(2);
      await tester.pumpAndSettle();
      expect(_button('confirm'), findsOneWidget);
      expect(f.calls, 1);
      await _tap(tester, 'pause');
      expect(f.sessions.last.stopped, isTrue);
      await _tap(tester, 'back');
    });

    testWidgets('權限拒絕、錯店及操作權限異動都不寫入，能回紙本核對', (tester) async {
      final f = await _open(tester);
      f.sessions.single.emit(const VendorCameraEvent(VendorCameraKind.closed, reason: '未允許相機'));
      await tester.pumpAndSettle();
      expect(find.text('未允許相機'), findsOneWidget);
      expect(f.sessions.single.stopped, isTrue);
      await _tap(tester, 'start');
      f.sessions.last.read(1, store: '另一家店');
      await tester.pumpAndSettle();
      expect(f.sessions.last.stopped, isTrue);
      await _tap(tester, 'start');
      f.sessions.last..read(1)..read(1);
      await tester.pumpAndSettle();
      f.allowed = false;
      await _tap(tester, 'confirm');
      expect(f.sessions.last.stopped, isTrue);
      expect(_button('start'), findsNothing);
      await _tap(tester, 'back');
      expect(f.calls, 0);
    });

    testWidgets('權限提示短暫失焦可繼續，對話框遮住畫面就停', (tester) async {
      final f = await _open(tester);
      final camera = f.sessions.single;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      camera.emit(const VendorCameraEvent(VendorCameraKind.ready));
      await tester.pump();
      expect(camera.stopped, isFalse);
      final context = tester.element(find.byKey(const Key('fake-camera')));
      final dialog = showDialog<void>(
        context: context,
        builder: (dialog) => AlertDialog(actions: [
          TextButton(onPressed: () => Navigator.of(dialog).pop(), child: const Text('返回')),
        ]),
      );
      await tester.pumpAndSettle();
      expect(camera.stopped, isTrue);
      await tester.tap(find.text('返回'));
      await tester.pumpAndSettle();
      await dialog;
      camera..read(1)..read(1);
      expect(f.calls, 0);
      await _tap(tester, 'back');
    });

    testWidgets('慢速存檔時翻單不重送，儲存失敗也不自動續核', (tester) async {
      final f = await _open(tester);
      final camera = f.sessions.single;
      f.wait = Completer<void>();
      await _first(tester, f);
      camera..leave()..read(2);
      f.wait!.complete();
      await tester.pumpAndSettle();
      expect(f.calls, 1);
      camera.read(2);
      expect(f.calls, 1);
      f.offline = true;
      camera.read(2);
      await tester.pumpAndSettle();
      expect(f.calls, 2);
      expect(camera.stopped, isTrue);
      expect(f.current.marks.keys, ['p1']);
      expect(_button('start'), findsNothing);
      await _tap(tester, 'back');
    });

    testWidgets('伺服器另有更新就停止，不再沿用舊進度或重送', (tester) async {
      final f = await _open(tester);
      f.stale = true;
      await _first(tester, f);
      final camera = f.sessions.single;
      expect(camera.stopped, isTrue);
      expect(_button('start'), findsNothing);
      expect(_button('undo'), findsNothing);
      camera..leave()..read(2)..read(2);
      expect(f.calls, 1);
      await _tap(tester, 'back');
    });
  });
}
