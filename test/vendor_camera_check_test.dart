import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/vendor_camera_check.dart';
import 'package:yincheng_ops/data/vendor_check.dart';

const first = '店名：測試店\n廠商：測試行\n日期：2026/11/03\n單號：A-0001\n總計：123.45';
const second = '店名：測試店\n廠商：測試行\n日期：2026/11/04\n單號：A-0002\n總計：3850.25';
const third = '店名：測試店\n廠商：測試行\n日期：2026/11/05\n單號：A-0003\n總計：918.00';
final month = DateTime(2026, 11);

VendorCheckRow row(String id, String? slip, [int day = 3, int cents = 12345]) => VendorCheckRow(
  id: id, day: DateTime(2026, 11, day), slip: slip, cents: cents, stamp: 'v1', vendor: '測試行',
);

VendorCheck book({
  List<VendorCheckRow>? rows,
  List<VendorCheckExtra> extras = const [],
  List<VendorCheckLine>? lines,
  Map<String, VendorCheckMark> marks = const {},
  Set<int> waits = const {},
  bool locked = false,
  bool done = false,
}) => VendorCheck(
  vendor: '測試行', month: month, snapshot: 'snapshot', locked: locked, done: done,
  rows: rows ?? [row('a', 'A-0001'), row('b', 'A-0002', 4, 385025), row('c', 'A-0003', 5, 91800)],
  marks: marks, extras: extras, waits: waits,
  statement: lines == null ? null : VendorCheckStatement(filename: 'example.csv', fingerprint: 'f', lines: lines),
);

VendorCheck mark(VendorCheck check, String id, [String status = 'ok']) =>
    applyVendorCheckDemo(check, 'mark', {'id': id, 'status': status, 'note': '核對原單'});

VendorCameraCheck start([VendorCheck? check]) => VendorCameraCheck(storeName: '測試店', check: check ?? book());

VendorCameraDecision read(VendorCameraCheck camera, int frame, [String text = first, num confidence = 97]) =>
    camera.sample(frameId: frame, text: text, confidence: confidence);

VendorCameraDecision pair(VendorCameraCheck camera, int frame, [String text = first]) {
  final decision = read(camera, frame, text);
  if (decision.action != VendorCameraAction.hold) return decision;
  return read(camera, frame + 1, text);
}

VendorCameraCheck trained({bool trust = true}) {
  final camera = start();
  final verified = pair(camera, 1);
  expect(verified.action, VendorCameraAction.review);
  expect(verified.canTrust, isTrue);
  expect(camera.saved(verified, mark(book(), 'a'), trust: trust), isTrue);
  camera.pageLeft();
  return camera;
}

void main() {
  test('設了結帳日的廠商：上個月結帳日之後的單子算這一期，拍照核對不能說「日期不在這個帳期」（1 月的帳從 12/26 起，跨年）', () {
    VendorCheck bill({DateTime? from}) => VendorCheck(
      vendor: '測試行', month: DateTime(2027, 1), from: from, snapshot: 'snapshot',
      rows: [VendorCheckRow(id: 'a', day: DateTime(2026, 12, 28), slip: 'A-0001', cents: 12345, stamp: 'v1', vendor: '測試行')],
    );
    const slip = '店名：測試店\n廠商：測試行\n日期：2026/12/28\n單號：A-0001\n總計：123.45';
    final got = pair(start(bill(from: DateTime(2026, 12, 26))), 1, slip);
    expect((got.action, got.row?.id), (VendorCameraAction.review, 'a'), reason: got.message);
    // 結帳日以前的（12/25）是上一期的；沒設結帳日的廠商照舊只收這個月的
    final before = pair(start(bill(from: DateTime(2026, 12, 26))), 1, slip.replaceFirst('12/28', '12/25'));
    expect((before.action, before.message.contains('日期不在這個帳期')), (VendorCameraAction.blocked, true));
    final plain = pair(start(bill()), 1, slip);
    expect((plain.action, plain.message.contains('日期不在這個帳期')), (VendorCameraAction.blocked, true));
  });

  test('首張只供人工確認，同一影格、舊影格和同張重送都不能當作新樣本', () {
    final camera = start();
    for (final id in [2, 2, 1]) {
      expect(read(camera, id).action, VendorCameraAction.hold);
    }
    final offer = read(camera, 3);
    expect(offer.action, VendorCameraAction.review);
    expect(offer.number, 'A-0001');
    expect(offer.row?.id, 'a');
    expect(read(camera, 4).action, VendorCameraAction.hold);
    final latest = mark(book(), 'a');
    expect(camera.saved(offer, latest, trust: true), isTrue);
    expect(camera.saved(offer, latest, trust: true), isFalse);
    camera.interrupt();
    expect(pair(camera, 5, second).action, VendorCameraAction.hold);
    camera.pageLeft();
    expect(pair(camera, 7).action, VendorCameraAction.already);
    expect(pair(camera, 9, second).action, VendorCameraAction.hold);
    camera.pageLeft();
    final next = pair(camera, 11, second);
    expect(next.action, VendorCameraAction.auto);
    expect(next.row?.id, 'b');
    expect(camera.saved(next, mark(latest, 'b')), isTrue);
    camera.pageLeft();
    expect(pair(camera, 13, third).action, VendorCameraAction.auto);
  });

  test('只確認當張、版型不同或新開相機，都不能沿用上次同意', () {
    expect(pair(trained(trust: false), 3, second).action, VendorCameraAction.review);
    expect(pair(start(mark(book(), 'a')), 1, second).action, VendorCameraAction.review);
    for (final text in [
      second.replaceFirst('廠商', '供應商'),
      second.replaceFirst('總計', '含稅總額'),
      second.replaceFirst('2026/11/04', '115年11月04日'),
      second.replaceFirst('3850', r'NT$ 3,850'),
      second.replaceFirst('店名：測試店\n廠商：測試行', '廠商：測試行\n店名：測試店'),
    ]) {
      expect(pair(trained(), 3, text).action, VendorCameraAction.review, reason: text);
    }
  });

  test('晃動、反光、翻頁、前後內容不一樣，清除先前的樣本', () {
    final camera = trained();
    expect(read(camera, 3, second).action, VendorCameraAction.hold);
    camera.interrupt();
    expect(read(camera, 4, second).action, VendorCameraAction.hold);
    camera.pageLeft();
    expect(read(camera, 5, second).action, VendorCameraAction.hold);
    expect(read(camera, 6, third).action, VendorCameraAction.blocked);
    expect(read(camera, 7, third).action, VendorCameraAction.hold);
    expect(read(camera, 8, third, 89).action, VendorCameraAction.blocked);
    for (final score in [89.99, -1, double.nan, double.infinity, 101]) {
      expect(read(trained(), 3, second, score).action, VendorCameraAction.blocked);
    }
    expect(read(camera, 9, third).action, VendorCameraAction.hold);
    expect(read(camera, 10, third).action, VendorCameraAction.review);
  });

  test('背景停止後不再接受影格或延遲儲存結果，換頁也不能恢復', () {
    final camera = trained();
    final auto = pair(camera, 3, second);
    camera.pause();
    camera.pageLeft();
    expect(camera.saved(auto, mark(mark(book(), 'a'), 'b')), isFalse);
    expect(pair(camera, 5, third).action, VendorCameraAction.blocked);
    for (final move in ['interrupt', 'leave']) {
      final active = start();
      final before = pair(active, 1);
      if (move == 'interrupt') {
        active.interrupt();
      } else {
        active.pageLeft();
      }
      expect(active.saved(before, mark(book(), 'a'), trust: true), isFalse);
      expect(pair(active, 3, second).action, VendorCameraAction.review);
    }
  });

  test('只有當前決策、進貨快照與緊接的成功版本可取得自動核對資格', () {
    final latest = mark(book(), 'a');
    final wrong = pair(start(), 1);
    final active = start();
    pair(active, 1);
    expect(active.saved(wrong, latest, trust: true), isFalse);
    for (final response in [
      book(), mark(book(), 'b'), mark(book(), 'a', 'issue'), mark(latest, 'b'),
      VendorCheck.fromJson({...latest.toJson(), 'snapshot': 'changed'}, month: month),
      VendorCheck.fromJson(latest.toJson(), month: DateTime(2026, 12)),
      VendorCheck.fromJson({...latest.toJson(), 'locked': true}, month: month),
    ]) {
      final camera = start();
      expect(camera.saved(pair(camera, 1), response, trust: true), isFalse);
      expect(pair(camera, 3, second).action, VendorCameraAction.blocked);
    }
  });

  test('同名片段、錯店、錯廠商、金額或號碼只差一字，不能自動核', () {
    for (final text in [
      second.replaceFirst('測試店', '測試店一館'),
      second.replaceFirst('測試行', '測試行南區'),
      second.replaceFirst('測試行', '測試'),
      second.replaceFirst('測試店', '測試'),
      second.replaceFirst('A-0002', 'A-002'),
      second.replaceFirst('A-0002', 'A-00O2'),
      second.replaceFirst('A-0002', 'A-00 02'),
      second.replaceFirst('A-0002', 'A-0002\n3'),
      second.replaceFirst('A-0002', 'Ａ-０００２'),
      second.replaceFirst('3850.25', '3850.24'),
      second.replaceFirst('3850.25', '3850.255'),
      second.replaceFirst('3850.25', '-3850.25'),
      second.replaceFirst('3850.25', '3,85,0.25'),
      second.replaceFirst('3850.25', '3850.25其他'),
      second.replaceFirst('2026/11/04', '2026/11/05'),
      second.replaceFirst('2026/11/04', '2026/11/31'),
      second.replaceFirst('2026/11/04', '2026/12/04'),
      second.replaceFirst('2026/11/04', '11/04'),
      second.replaceFirst('2026/11/04', '115年11月04'),
      second.replaceFirst('2026/11/04', '2026.11/04'),
    ]) {
      expect(pair(trained(), 3, text).action, VendorCameraAction.blocked, reason: text);
    }
  });

  test('缺欄、重欄、重印和不完整的單要停止', () {
    for (final text in [
      for (final line in first.split('\n')) if (!line.startsWith('單號')) first.replaceFirst(line, ''),
      for (final line in first.split('\n')) '$first\n$line',
      '$first\n門市：其他店', '$first\n第二家廠商：其他行', '$first\n總計 123',
      '$first\n總價：999元', '$first\n上期餘額：30', '$first\n折讓：30',
      '$first\n作 廢', '$first\n重印', '$first\n手寫更正', '$first\n接下頁',
      first.replaceFirst('總計', '商品單價'),
      '', ' ' * 16001,
    ]) {
      expect(pair(start(), 1, text).action, VendorCameraAction.blocked);
    }
  });

  test('缺號時只能人工確認同日同額唯一一筆，不授權下一張', () {
    final camera = trained();
    final noNumber = second.replaceFirst('單號：A-0002\n', '');
    final offer = pair(camera, 3, noNumber);
    expect(offer.action, VendorCameraAction.review);
    expect(offer.canTrust, isFalse);
    expect(offer.row?.id, 'b');
    expect(camera.saved(offer, mark(mark(book(), 'a'), 'b'), trust: true), isTrue);
    camera.pageLeft();
    expect(pair(camera, 5, third).action, VendorCameraAction.review);
    final missing = pair(start(book(rows: [row('a', null)])), 1);
    expect(missing.action, VendorCameraAction.review);
    expect(missing.canTrust, isFalse);
    final ambiguous = book(rows: [row('a', 'A-0001'), row('b', 'A-0002')]);
    expect(pair(start(ambiguous), 1, first.replaceFirst('A-0001', '')).action, VendorCameraAction.blocked);
  });

  test('民國日期、退貨、小數、前導零及中文間空格', () {
    final camera = start(book(rows: [row('a', '000012', 3, -123456)]));
    const input = '買 受 人 : 測 試 店\n供 應 商 : 測 試 行\n銷貨日期: 民國115 年 11 月 03 日\n'
        '銷貨單號: 000012\n含稅總額: (1,234.56)元';
    final decision = pair(camera, 1, input);
    expect(decision.action, VendorCameraAction.review);
    expect(decision.canTrust, isTrue);
    expect(decision.number, '000012');
    expect(decision.row?.cents, -123456);
  });

  test('已結清、鎖帳、重號、相似單號、多張紙本、爭議及電子差異均不寫入', () {
    final date = DateTime(2026, 11, 3);
    final line = VendorCheckLine(row: 2, date: date, number: 'A-0001', cents: 12345);
    final different = VendorCheckLine(row: 2, date: date, number: 'A-0001', cents: 12346);
    for (final check in [
      book(done: true), book(locked: true),
      book(rows: [row('a', 'A-0001'), row('b', 'a-0001', 4)]),
      book(rows: [row('a', 'A-0001'), row('b', 'A-00O1')]),
      book(rows: [row('a', 'A-0001'), row('b', null)]),
      book(extras: [VendorCheckExtra(id: 'e', date: date, number: '', cents: 12345)]),
      book(extras: [VendorCheckExtra(id: 'e', date: date, number: 'a-0001', cents: 1, waiting: true)]),
      mark(book(), 'a', 'issue'), mark(book(), 'a', 'waiting'),
      book(marks: {'a': const VendorCheckMark(status: 'ok', stamp: 'older')}),
      book(lines: [line], waits: {2}), book(lines: [different]),
    ]) {
      expect(pair(start(check), 1).action, VendorCameraAction.blocked);
    }
    expect(pair(start(book(lines: [line])), 1).action, VendorCameraAction.already);
    expect(pair(start(mark(book(), 'a')), 1).action, VendorCameraAction.already);
  });
}
