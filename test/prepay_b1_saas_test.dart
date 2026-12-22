// 收費前第 1 批（ops 0286）：公版示範版照資料庫的規則走。要用公版的建置參數跑（沒加就整組略過）：
//   flutter test --dart-define=SELF_SIGNUP=true test/prepay_b1_saas_test.dart
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:yincheng_ops/config.dart';
import 'package:yincheng_ops/data/assistant.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/help_topics.dart';
import 'package:yincheng_ops/data/onboarding.dart';
import 'package:yincheng_ops/data/store_docs.dart';

Future<DemoRepository> _signIn(String email) async {
  SharedPreferences.setMockInitialValues({});
  final repo = DemoRepository();
  await repo.signIn(email, 'x');
  return repo;
}

Future<String> _err(Future<Object?> f) async {
  try {
    await f;
  } catch (e) {
    return e.toString();
  }
  return 'OK';
}

void main() {
  group('公版示範版', () {
    test('營業時間每天不同：訂位頁那一列一行一組；每天一樣就照舊；重疊、沒填講是哪一天（ops 0339）', () async {
      final repo = await _signIn('owner@demo');
      Future<String> row() async =>
          (await repo.bookingProfile('yc'))!.infoRows.firstWhere((r) => r.label['zh'] == '營業時間').text['zh']!;
      const night = [('18:00', '02:00')], day = [('11:30', '14:30'), ('17:30', '22:00')];
      final h = await repo.setStoreHours('yc', closed: [1], days: {2: day, 3: day, 4: day, 5: night, 6: night, 7: night});
      expect((h.open, h.close, h.varies), ('11:30', '02:00', true));
      expect(await row(), '週二至週四 11:30～14:30、17:30～22:00\n週五至週日 18:00～02:00\n每週一公休');
      expect(await _err(repo.setStoreHours('yc', closed: [], days: {2: day})), contains('週一還沒填'));
      expect(
          await _err(repo.setStoreHours('yc', closed: [2, 3, 4, 5, 6, 7], days: {1: [('11:00', '15:00'), ('14:00', '20:00')]})),
          contains('週一的兩段時間重疊'));
      final same = await repo.setStoreHours('yc', closed: [1], days: {for (var d = 2; d <= 7; d++) d: night});
      expect((same.open, same.close, same.varies), ('18:00', '02:00', false));
      expect(await row(), '18:00～02:00（每週一公休）');
    });

    test('正職問小掌櫃：照說明回答；附圖不行', () async {
      final repo = await _signIn('staff@demo');
      final a = await repo.askAssistant('yc', '怎麼換班', const [], help: helpForAi());
      expect(a.answer, isNotEmpty);
      expect(a.proposal, isNull);
      expect(a.ticket, isNull);
      final e = await _err(repo.askAssistant('yc', '這是什麼', const [],
          images: const [
            {'media_type': 'image/png', 'data': 'x'}
          ]));
      expect(e, contains('附照片、截圖只有老闆、店長能用'));
      // 說要回報、想要功能：正職不寫需求單（後台也擋）
      final t = await repo.askAssistant('yc', '我想要集點功能，跟你們說', const [], tickets: true, help: helpForAi());
      expect(t.ticket, isNull);
    });

    test('老闆在自己是正職的那家店（範例咖啡館）也是只問操作題', () async {
      final repo = await _signIn('owner@demo');
      final e = await _err(repo.askAssistant('xc', '看這張', const [],
          images: const [
            {'media_type': 'image/png', 'data': 'x'}
          ]));
      expect(e, contains('附照片、截圖只有老闆、店長能用'));
      final ok = await repo.askAssistant('yc', '看這張', const [],
          images: const [
            {'media_type': 'image/png', 'data': 'x'}
          ]);
      expect(ok, isA<DocAnswer>());
    });

    test('訂位網址：老闆改一次，再改不行；有人用的、格式不對、一樣的都擋', () async {
      final repo = await _signIn('owner@demo');
      var info = await repo.bookingSlugInfo('yc');
      expect(info.canChange, isTrue);
      final before = info.slug!;
      expect(await _err(repo.changeBookingSlug('yc', 'lane-bar')), contains('ONBOARD_SLUG_TAKEN'));
      expect(await _err(repo.changeBookingSlug('yc', 'A_B')), contains('ONBOARD_SLUG_FORMAT'));
      // 範例店的代號（demo）是保留字，改回去也擋（一樣的代號由資料庫測試 186 測）
      expect(await _err(repo.changeBookingSlug('yc', before)), contains('ONBOARD_SLUG_RESERVED'));
      expect(await repo.changeBookingSlug('yc', ' My-Bar '), 'my-bar');
      expect((await repo.reservationSettings('yc'))!.slug, 'my-bar');
      info = await repo.bookingSlugInfo('yc');
      expect((info.slug, info.canChange, info.oldSlug), ('my-bar', false, before));
      expect(await _err(repo.changeBookingSlug('yc', 'another-one')), contains('SLUG_ONCE'));
      // 自己是正職的那家店：不是老闆
      expect(await _err(repo.changeBookingSlug('xc', 'cafe-two')), contains('SLUG_OWNER'));
      expect(await _err(repo.bookingSlugInfo('xc')), contains('SLUG_OWNER'));
    });

    test('示範訂位頁跟著換：舊代號的頁拿掉，記下舊 → 新（打開舊網址轉到新的）', () async {
      final repo = await _signIn('owner@demo');
      final before = (await repo.reservationSettings('yc'))!.slug; // 會把訂位頁寫進這個瀏覽器
      final prefs = await SharedPreferences.getInstance();
      expect((jsonDecode(prefs.getString('zg_demo_booking')!) as Map).containsKey(before), isTrue);
      await repo.changeBookingSlug('yc', 'my-bar');
      final pages = jsonDecode(prefs.getString('zg_demo_booking')!) as Map;
      expect(pages.containsKey(before), isFalse);
      expect(pages.containsKey('my-bar'), isTrue);
      expect(jsonDecode(prefs.getString('zg_demo_booking_moved')!), {before: 'my-bar'});
    });

    test('改網址前訂位頁剛寫進瀏覽器的訂位不會被蓋掉（App 的快取還是舊的）', () async {
      final repo = await _signIn('owner@demo');
      await repo.reservationSettings('yc');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('zg_demo_booked'), isNull);
      // 訂位頁直接寫瀏覽器，不經過 App 的快取
      await SharedPreferencesStorePlatform.instance.setValue(
          'String', 'flutter.zg_demo_booked', jsonEncode([
        {'token': 't1', 'slug': 'someone-else', 'session': 'x', 'status': 'confirmed'}
      ]));
      await repo.changeBookingSlug('yc', 'my-bar');
      await prefs.reload();
      final list = jsonDecode(prefs.getString('zg_demo_booked')!) as List;
      expect(list.map((b) => b['token']), ['t1']);
    });

    test('店長、正職不能改訂位網址', () async {
      for (final who in ['manager@demo', 'staff@demo']) {
        final repo = await _signIn(who);
        expect(await _err(repo.changeBookingSlug('yc', 'my-bar')), contains('SLUG_OWNER'), reason: who);
      }
    });

    test('範例店不是新店；錯誤訊息對得上', () async {
      final repo = await _signIn('owner@demo');
      expect(isNewStore(await repo.storeCreatedAt('yc')), isFalse);
      expect(bookingSlugChangeError(await _err(repo.changeBookingSlug('yc', 'lane-bar'))), contains('有人用了'));
    });
  }, skip: !AppConfig.selfSignup);
}
