// 掌櫃設定簡化（老闆 2026-12-15）：設定頁標題下面寫在哪裡、中文簡稱改在店家資料
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/booking_profile.dart';
import 'package:yincheng_ops/widgets/settings_path.dart';

void main() {
  test('設定頁的位置跟「設定」頁的分組一樣', () {
    expect(settingsPathOf('員工'), '設定 → 班表與人事 → 員工');
    expect(settingsPathOf('桌位'), '設定 → 訂位 → 桌位');
    expect(settingsPathOf('收款方式與營收分類'), '設定 → 帳務 → 收款方式與營收分類');
    expect(settingsPathOf('LINE'), '設定 → 通知 → LINE');
    expect(settingsPathOf('不在設定裡的頁'), isNull);
  });

  test('只換中文簡稱，其他欄位照舊', () {
    const p = BookingProfile(
        langs: ['zh', 'en'],
        title: {'en': 'Demo Bar'},
        shortName: {'zh': '舊簡稱', 'en': 'Demo'},
        minSpend: 500,
        sisterStoreId: 's2',
        theme: 'light');
    final q = p.withZhShortName(' 新簡稱 ');
    expect(q.shortName, {'zh': '新簡稱', 'en': 'Demo'});
    expect(q.title, p.title);
    expect(q.langs, p.langs);
    expect(q.minSpend, 500);
    expect(q.sisterStoreId, 's2');
    expect(q.theme, 'light');
    expect(p.withZhShortName('  ').shortName, {'en': 'Demo'}, reason: '空白＝拿掉，姊妹店卡片用店名');
  });
}
