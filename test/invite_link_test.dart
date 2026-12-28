import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/invite_link.dart';

void main() {
  group('邀請碼格式', () {
    test('整理成 10 碼，不帶「-」（老闆 2026-12-28）；以前發的、帶「-」的照樣認得', () {
      expect(normalizeInviteCode('abcde-12345'), 'ABCDE12345');
      expect(normalizeInviteCode(' ABCDE 12345 '), 'ABCDE12345');
      expect(normalizeInviteCode('ABCDE12345'), 'ABCDE12345');
    });
    test('不是 10 碼英數字就不算', () {
      expect(normalizeInviteCode(null), isNull);
      expect(normalizeInviteCode(''), isNull);
      expect(normalizeInviteCode('ABCD-1234'), isNull);
      expect(normalizeInviteCode('ABCDE-123456'), isNull);
    });
  });

  test('邀請連結只帶這份 App 的網址和邀請碼（原本網址上的其他參數不帶）；LINE 改用手機瀏覽器打開', () {
    final base = Uri.parse('https://example.com/app/saas/?invite=OLD&x=1');
    expect(inviteLinkFor('ABCDE-12345', base),
        'https://example.com/app/saas/?invite=ABCDE12345&openExternalBrowser=1');
  });

  group('邀請訊息', () {
    final base = Uri.parse('https://example.com/app/?x=1');
    // 資料庫給的碼中間有「-」：訊息、連結都要拿掉
    String msg({required bool saas}) => inviteMessage(
        name: '小明', storeNames: '甲店', role: '正職', code: 'ABCDE-12345', base: base, saas: saas);

    test('隱城／小城外這一份：網址多 openExternalBrowser=1（從 LINE 點開改用手機瀏覽器，才加得到桌面），其他照舊', () {
      expect(
          msg(saas: false),
          '小明 你好，邀請你使用甲店的營運管理 App（正職）：\n'
          '1. 用手機打開 https://example.com/app/?openExternalBrowser=1\n'
          '2. 按「第一次使用？用邀請碼建立帳號」\n'
          '3. 輸入你的 Email、設定密碼，邀請碼填 ABCDE12345\n'
          '邀請碼 14 天內有效，只能用一次。\n'
          '$inviteInstallSteps');
    });

    test('公版：連結帶邀請碼、按鈕名稱跟登入頁一樣', () {
      final m = msg(saas: true);
      expect(m, contains('https://example.com/app/?invite=ABCDE12345&openExternalBrowser=1'));
      expect(m, contains('邀請碼 ABCDE12345，'));
      expect(m, contains('「建立帳號並加入」'));
      expect(m, contains('邀請你用「掌燈」App 加入「甲店」，身分是正職'));
      expect(m, contains('14 天內有效、只能用一次'));
      expect(m, isNot(contains('第一次使用')));
      expect(m, endsWith(inviteInstallSteps));
    });

    test('兩份邀請訊息都教他把 App 放到手機桌面（iPhone、Android 各一行，按鈕名字照手機上的）', () {
      for (final saas in [true, false]) {
        final m = msg(saas: saas);
        expect(m, contains('把 App 放到手機桌面'));
        expect(m, contains('・iPhone：用 Safari 打開連結'));
        expect(m, contains('「加入主畫面」→「加入」'));
        expect(m, contains('・Android：用 Chrome 打開連結'));
        expect(m, contains('「安裝應用程式」或「加到主畫面」→「安裝」'));
      }
    });
  });
}
