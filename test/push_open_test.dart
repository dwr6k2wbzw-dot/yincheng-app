// 手機推播（修改清單 #56、ops 0212）：點通知打開的網址、瀏覽器回的狀態、訂閱的格式
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/push_open.dart';

void main() {
  const sid = '0112333d-837b-48eb-98a4-e9201a47a545';

  test('點通知打開：?open=schedule&sid=<店的 id>', () {
    expect(
        pushOpenStore(Uri.parse('https://x.test/saas/?open=schedule&sid=$sid')),
        sid);
    expect(
        pushOpenStore(Uri.parse(
            'https://x.test/saas/?open=schedule&sid=${sid.toUpperCase()}')),
        sid);
    // 雲端程式給的是相對網址，service worker 照 App 的網址補完
    expect(
        pushOpenStore(Uri.parse('https://x.test/saas/')
            .resolve('?open=schedule&sid=$sid')),
        sid);
  });

  test('指定日期的提醒（ops 0228）：?open=reminders 打開那家店的提醒', () {
    final u = Uri.parse('https://x.test/saas/?open=reminders&sid=$sid');
    expect(pushOpenStore(u), sid);
    expect(pushOpenTab(u), '提醒');
    expect(pushOpenTab(Uri.parse('https://x.test/saas/?open=schedule&sid=$sid')), '班表');
    expect(pushOpenTab(Uri.parse('https://x.test/saas/')), '班表');
  });

  test('ops 0292：待匯款、文件、那一天的訂位、方案、總覽', () {
    String tab(String q) => pushOpenTab(Uri.parse('https://x.test/saas/?$q&sid=$sid'));
    for (final o in ['payables', 'docs', 'reservations', 'plan', 'overview']) {
      expect(pushOpenStore(Uri.parse('https://x.test/saas/?open=$o&sid=$sid')), sid, reason: o);
    }
    expect(tab('open=payables'), 'push:payables');
    expect(tab('open=docs'), 'push:docs');
    expect(tab('open=plan'), 'push:plan');
    expect(tab('open=community'), 'push:community', reason: 'ops 0320 商圈通知');
    expect(pushOpenStore(Uri.parse('https://x.test/saas/?open=community&sid=$sid')), sid);
    expect(tab('open=community&view=help'), 'push:community:help', reason: 'ops 0359 同區有店家缺人');
    expect(tab('open=community&view=local'), 'push:community:local', reason: 'ops 0359 週報');
    expect(tab('open=community&view=x'), 'push:community', reason: '認不得的就開商圈');
    expect(tab('open=overview'), '總覽');
    expect(tab('open=reservations&day=2026-12-16'), 'push:reservations:2026-12-16');
    // 日期格式不對：照樣打開訂位（今天）
    expect(tab('open=reservations&day=12/16'), 'push:reservations');
    expect(tab('open=reservations'), 'push:reservations');
  });

  test('ops 0292：設定清單只留認得的種類', () {
    final l = PushPref.listFrom([
      {'kind': 'digest', 'on': true},
      {'kind': 'payables', 'on': false},
      {'kind': 'future_kind', 'on': true},
      {'on': true},
      'x',
    ]);
    expect([for (final p in l) '${p.kind}=${p.on}'], ['digest=true', 'payables=false']);
    // ops 0362 新訂位、取消：有訂位的店才列（點單的店沒有線上訂位）
    expect(PushPref.listFrom([{'kind': 'booking', 'on': true}]).single.kind, 'booking');
    expect(pushInfoFor('booking')!.title, '新訂位、取消');
    expect(pushInfoFor('booking', pos: true), isNull);
    expect(PushPref.listFrom(null), isEmpty);
    for (final k in ['published', 'changed', 'reminder', 'digest', 'noshow', 'payables', 'document', 'trial']) {
      expect(pushKindInfo[k], isNotNull, reason: k);
    }
  });

  test('不是點通知打開的、格式不對：不切', () {
    expect(pushOpenStore(Uri.parse('https://x.test/saas/')), isNull);
    expect(pushOpenStore(Uri.parse('https://x.test/saas/?sid=$sid')), isNull);
    expect(
        pushOpenStore(Uri.parse('https://x.test/saas/?open=revenue&sid=$sid')),
        isNull);
    expect(
        pushOpenStore(Uri.parse('https://x.test/saas/?open=schedule')), isNull);
    expect(
        pushOpenStore(Uri.parse('https://x.test/saas/?open=schedule&sid=abc')),
        isNull);
    expect(
        pushOpenStore(
            Uri.parse("https://x.test/saas/?open=schedule&sid=$sid'")),
        isNull);
  });

  test('瀏覽器回的狀態', () {
    expect(pushStateOf('ok'), PushState.ok);
    expect(pushStateOf('ios-ok'), PushState.iosOk);
    expect(pushStateOf('ios-home'), PushState.iosHome);
    expect(pushStateOf('denied'), PushState.denied);
    expect(pushStateOf('ios-denied'), PushState.iosDenied);
    expect(pushStateOf('unsupported'), PushState.unsupported);
    expect(pushStateOf(null), PushState.unsupported);
    expect(pushStateOf('奇怪的'), PushState.unsupported);
  });

  test('訂閱：PushSubscription.toJSON() 的格式', () {
    final s = PushSub.fromJson({
      'endpoint': 'https://fcm.googleapis.com/fcm/send/abc',
      'expirationTime': null,
      'keys': {'p256dh': 'BAAA', 'auth': 'xyz'},
    })!;
    expect(s.endpoint, 'https://fcm.googleapis.com/fcm/send/abc');
    expect(s.p256dh, 'BAAA');
    expect(s.auth, 'xyz');
    expect(PushSub.fromJson({'endpoint': 'x'}), isNull);
    expect(PushSub.fromJson('x'), isNull);
    expect(PushSub.fromJson(null), isNull);
  });
}
