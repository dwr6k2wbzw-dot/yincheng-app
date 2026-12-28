// 店裡平板的配對碼（ops 0290 只打卡、0384 店裡共用）：配對碼、退出密碼的規則，示範版整個流程走一遍
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/repository.dart';

void main() {
  group('配對碼格式', () {
    test('大小寫、空白、橫線都可以；整理成 8 碼，不帶「-」（跟邀請碼一樣，老闆 2026-12-28）', () {
      expect(normalizePairCode(' k7pm 3qxd '), 'K7PM3QXD');
      expect(normalizePairCode('K7PM-3QXD'), 'K7PM3QXD');
    });
    test('資料庫給的碼中間有「-」：畫面上、網址上都不帶', () {
      final c = KioskPairCode.fromRow({'pairing_id': 'p1', 'code': 'K7PM-3QXD', 'expires_at': '2026-12-28T12:00:00Z'});
      expect(c.code, 'K7PM3QXD');
    });
    test('不是 8 碼、有 0/O/1/I/L 的不算', () {
      expect(normalizePairCode('K7PM-3QX'), isNull);
      expect(normalizePairCode('K7PM-3QXD1'), isNull);
      expect(normalizePairCode('K0PM-3QXD'), isNull);
      expect(normalizePairCode('KOPM-3QXD'), isNull);
      expect(normalizePairCode('KIPM-3QXD'), isNull);
      expect(normalizePairCode(null), isNull);
    });
    test('平板要打開的網址＝這份 App＋?pair=', () {
      expect(pairLinkFor('K7PM3QXD', Uri.parse('https://x.github.io/app/saas/?auto=1')),
          'https://x.github.io/app/saas/?pair=K7PM3QXD');
    });
  });

  test('清單上的最後連線：10 分鐘內＝使用中；今天、之前的寫時間（台北）', () {
    final now = DateTime.utc(2026, 12, 28, 12, 0); // 台北 20:00
    String t(DateTime? d) => tabletSeenText(d, now: now);
    expect(t(null), '還沒連線');
    expect(t(now.subtract(const Duration(minutes: 9))), '使用中');
    expect(t(now.subtract(const Duration(minutes: 10))), '最後連線 今天 19:50');
    expect(t(DateTime.utc(2026, 12, 27, 15, 5)), '最後連線 12/27 23:05');
    expect(t(DateTime.utc(2026, 12, 27, 16, 5)), '最後連線 今天 00:05'); // 台北已經是 28 號
  });

  group('退出密碼規則（跟資料庫同一條）', () {
    test('4 位數字', () {
      expect(exitPinProblem('482'), isNotNull);
      expect(exitPinProblem('48a6'), isNotNull);
      expect(exitPinProblem('48261'), isNotNull);
      expect(exitPinProblem('4826'), isNull);
    });
    test('四個一樣、連號太好猜', () {
      for (final p in ['7777', '0123', '3456', '9876', '6543']) {
        expect(exitPinProblem(p), contains('太好猜'), reason: p);
      }
    });
    test('資料庫回的結果', () {
      final r = KioskExitResult.fromRow({'result': 'wrong', 'remaining': 3, 'locked_until': null, 'message': 'x'});
      expect(r.ok, isFalse);
      expect(r.remaining, 3);
      expect(KioskExitResult.fromRow({'result': 'ok'}).ok, isTrue);
      expect(KioskPairMe.fromJson({'paired': true, 'active': false}).unbound, isTrue);
      expect(KioskPairMe.fromJson({'paired': false, 'active': false}).unbound, isFalse);
      expect(KioskPairMe.fromJson(null).paired, isFalse);
    });
    test('平板問自己（ops 0384）：做什麼用、叫什麼、店裡有沒有開打卡', () {
      final m = KioskPairMe.fromJson({'paired': true, 'active': true, 'mode': 'shared', 'name': '櫃檯', 'attendance': true});
      expect((m.shared, m.name, m.attendance), (true, '櫃檯', true));
      // 資料庫還沒更新（沒有用途）、看不懂的：當只打卡，不會顯示不該有的分頁
      expect(KioskPairMe.fromJson({'paired': true, 'active': true}).shared, isFalse);
      expect(KioskPairMe.fromJson({'paired': true, 'active': true, 'mode': 'x'}).shared, isFalse);
    });
  });

  group('示範版：老闆產生 → 平板輸入 → 只有打卡 → 退出', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('整個流程', () async {
      final repo = DemoRepository();
      await repo.signIn('owner@demo', 'x');
      // 還沒設退出密碼：不能產生
      await expectLater(repo.kioskPairCreate('yc'), throwsA(predicate((e) => '$e'.contains('KIOSK_EXIT_PIN_NEEDED'))));
      expect(await repo.kioskExitPinStatus('yc'), isFalse);
      await expectLater(repo.kioskExitPinSet('yc', '1234'), throwsA(anything)); // 連號
      await repo.kioskExitPinSet('yc', '4826');
      expect(await repo.kioskExitPinStatus('yc'), isTrue);
      final code = await repo.kioskPairCreate('yc');
      expect(normalizePairCode(code.code), code.code);
      expect(code.expiresAt.isAfter(DateTime.now().add(const Duration(minutes: 9))), isTrue);
      await repo.signOut();

      // 平板：打錯
      await expectLater(repo.kioskPairClaim('ABCD-EFGH'), throwsA(isA<KioskPairError>()));
      expect(repo.isSignedIn, isFalse);
      // 平板：老闆的碼
      expect(await repo.kioskPairClaim(code.code.toLowerCase()), isNotNull);
      expect(repo.isSignedIn, isTrue);
      expect((await repo.kioskPairMe()).paired, isTrue);
      expect((await repo.kioskPairMe()).active, isTrue);
      expect(await repo.kioskMine(), isNotNull);
      // 用過的碼不能再用
      await repo.signOut();
      await expectLater(repo.kioskPairClaim(code.code), throwsA(isA<KioskPairError>()));
      // 範例碼可以直接配對（預覽用）
      await repo.kioskPairClaim(DemoRepository.demoPairCode);

      // 退出：打錯 4 次還能試，第 5 次鎖住，鎖住時打對也不行
      for (var i = 4; i >= 1; i--) {
        final r = await repo.kioskPairExit('1111');
        expect(r.result, 'wrong');
        expect(r.remaining, i);
      }
      expect((await repo.kioskPairExit('1111')).result, 'locked');
      expect((await repo.kioskPairExit('4826')).result, 'locked');
    });

    test('退出密碼對了：這台解除', () async {
      final repo = DemoRepository();
      await repo.kioskPairClaim(DemoRepository.demoPairCode);
      expect((await repo.kioskPairExit('2580')).ok, isTrue); // 示範版沒設過是 2580
      expect((await repo.kioskPairMe()).unbound, isTrue);
      await expectLater(repo.kioskPairExit('2580'), throwsA(anything));
    });

    test('一收到「登入了」就問 kioskPairMe：已經是配對的平板（App 才會直接進打卡畫面）', () async {
      final repo = DemoRepository();
      final seen = <bool>[];
      final sub = repo.signedInChanges.listen((s) async {
        if (s) seen.add((await repo.kioskPairMe()).paired);
      });
      await repo.kioskPairClaim(DemoRepository.demoPairCode);
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();
      expect(seen, [true]);
    });

    test('isPairedKioskAccount：不用連線就知道這是配對的平板（連不上時 App 先停在「連線中」）', () async {
      final repo = DemoRepository();
      await repo.signIn('owner@demo', 'x');
      expect(repo.isPairedKioskAccount, isFalse);
      await repo.kioskPairClaim(DemoRepository.demoPairCode);
      expect(repo.isPairedKioskAccount, isTrue);
      await repo.signOut();
      expect(repo.isPairedKioskAccount, isFalse);
    });

    test('店裡共用（ops 0384）：老闆選用途、取名 → 平板登入成這家店的公用帳號，老闆的清單看得到、改得了名字', () async {
      final repo = DemoRepository();
      await repo.signIn('owner@demo', 'x');
      await repo.kioskExitPinSet('yc', '4826');
      final code = await repo.kioskPairCreate('yc', use: TabletUse.shared, name: ' 櫃檯 ');
      await repo.signOut();
      await repo.kioskPairClaim(code.code);
      final me = await repo.kioskPairMe();
      expect((me.paired, me.active, me.shared, me.name, me.attendance), (true, true, true, '櫃檯', true));
      expect((repo.isPairedKioskAccount, repo.isSharedTablet), (true, true));
      final m = (await repo.myMemberships()).single;
      expect((m.role, m.displayName), (Role.parttime, '櫃檯'));
      expect((await repo.kioskMine())!.kioskName, '櫃檯');
      await repo.signOut();

      // 老闆這一邊：清單上標得出用途，改名字、解除
      await repo.signIn('owner@demo', 'x');
      final k = (await repo.kiosks('yc')).singleWhere((x) => x.active);
      expect(k.accountName, '櫃檯');
      expect(await repo.kioskPairedUses('yc'), {k.id: TabletUse.shared});
      await repo.renameKiosk(k.id, '吧台', seen: '櫃檯');
      await expectLater(repo.renameKiosk(k.id, '門口', seen: '櫃檯'), throwsA(isA<StaleWrite>())); // 別支手機剛改過
      expect((await repo.kiosks('yc')).single.accountName, '吧台');
      await expectLater(repo.renameKiosk(k.id, '  ', seen: '吧台'), throwsA(anything));
      await repo.disableKiosk(k.id);
      expect((await repo.kiosks('yc')).single.active, isFalse);
    });

    test('只打卡：照舊只有打卡（不是店裡共用）', () async {
      final repo = DemoRepository();
      await repo.kioskPairClaim(DemoRepository.demoPunchCode);
      expect((repo.isPairedKioskAccount, repo.isSharedTablet), (true, false));
      expect((await repo.kioskPairMe()).shared, isFalse);
    });

    test('老闆解除了：平板問自己就知道不能用', () async {
      final repo = DemoRepository();
      await repo.kioskPairClaim(DemoRepository.demoPairCode);
      final id = (await repo.kioskMine())!.kioskId;
      await repo.disableKiosk(id);
      expect((await repo.kioskPairMe()).unbound, isTrue);
    });

    test('「就用這台」：先記著配對碼，登出後的登入頁接著用；用過就清掉', () {
      expect(pairLinkCode, isNull);
      usePairCodeHere('k7pm3qxd');
      expect((pairLinkCode, pairCodeAuto), ('K7PM3QXD', true));
      consumePairLinkCode();
      expect((pairLinkCode, pairCodeAuto), (null, false));
    });

    test('只有老闆能設退出密碼、產生配對碼、改名字', () async {
      final repo = DemoRepository();
      await repo.signIn('manager@demo', 'x');
      await expectLater(repo.kioskExitPinSet('yc', '4826'), throwsA(anything));
      await expectLater(repo.kioskPairCreate('yc'), throwsA(anything));
      await expectLater(repo.renameKiosk('x', '櫃檯', seen: '吧台'), throwsA(anything));
    });
  });
}
