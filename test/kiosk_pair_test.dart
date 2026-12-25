// 收費前第 3 批「打卡配對碼」（ops 0290）：配對碼、退出密碼的規則，示範版整個流程走一遍
import 'package:yincheng_ops/zg_now.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/repository.dart';

void main() {
  group('配對碼格式', () {
    test('大小寫、空白、橫線都可以；整理成 XXXX-XXXX', () {
      expect(normalizePairCode(' k7pm 3qxd '), 'K7PM-3QXD');
      expect(normalizePairCode('K7PM-3QXD'), 'K7PM-3QXD');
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
      expect(pairLinkFor('K7PM-3QXD', Uri.parse('https://x.github.io/app/saas/?auto=1')),
          'https://x.github.io/app/saas/?pair=K7PM-3QXD');
    });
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
      expect(code.expiresAt.isAfter(zgNow().add(const Duration(minutes: 9))), isTrue);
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

    test('只有老闆能設退出密碼、產生配對碼', () async {
      final repo = DemoRepository();
      await repo.signIn('manager@demo', 'x');
      await expectLater(repo.kioskExitPinSet('yc', '4826'), throwsA(anything));
      await expectLater(repo.kioskPairCreate('yc'), throwsA(anything));
    });
  });
}
