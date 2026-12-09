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
