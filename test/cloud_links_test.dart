import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/cloud_links.dart';
import 'package:yincheng_ops/data/demo_repository.dart';

// 信箱與雲端（ops 0225，老闆 2026-12-08）
void main() {
  const sid = '11111111-2222-3333-4444-555555555555';

  test('資料庫回的一列讀得進來；Google 有沒有給雲端硬碟、Gmail', () {
    final l = CloudLink.fromRow({
      'provider': 'google',
      'account_email': 'shop@gmail.com',
      'scopes': [gmailScope, driveScope],
      'linked_at': '2031-05-01T04:07:00Z',
      'last_backup_at': null,
      'last_backup_file': null,
      'last_error': null,
      'fail_streak': 0,
      'backup_requested_at': null,
    });
    expect(l.email, 'shop@gmail.com');
    expect(l.canStore, isTrue);
    expect(l.canMail, isTrue);
    expect(const CloudLink(provider: 'google', scopes: [gmailScope]).canStore,
        isFalse);
    expect(const CloudLink(provider: 'dropbox').canStore, isTrue);
    expect(const CloudLink(provider: 'dropbox').canMail, isFalse);
  });

  test('這個環境設好了哪些：讀不到就當成都還沒開', () {
    final p = CloudProviders.fromJson({'google': true, 'dropbox': false});
    expect(p.google, isTrue);
    expect(p.dropbox, isFalse);
    expect(CloudProviders.fromJson(null).google, isFalse);
    expect(CloudProviders.fromJson('oops').dropbox, isFalse);
  });

  test('公版 Google 只連雲端硬碟（ops 0293）：google_mail=false 才關；沒回這個欄位＝照舊連 Gmail', () {
    expect(CloudProviders.fromJson({'google': true, 'google_mail': false}).googleMail,
        isFalse);
    expect(CloudProviders.fromJson({'google': true, 'google_mail': true}).googleMail,
        isTrue);
    expect(CloudProviders.fromJson({'google': true}).googleMail, isTrue);
    // 兩家店的建置（不是公版）：選單名稱不變
    expect(cloudMenuTitle, '信箱與雲端');
  });

  test('轉回 App 的網址：目前網址不帶參數＋店的 id（資料庫只收 App 自己的網址）', () {
    final u =
        Uri.parse('https://dwr6k2wbzw-dot.github.io/yincheng-app/?auto=1#/x');
    expect(cloudReturnTo(u, sid),
        'https://dwr6k2wbzw-dot.github.io/yincheng-app/?cs=$sid');
    expect(
        RegExp(r'^https://dwr6k2wbzw-dot\.github\.io/yincheng-app/[A-Za-z0-9._~/?&=%-]*$')
            .hasMatch(cloudReturnTo(u, sid)),
        isTrue);
  });

  test('連結回來：讀結果、提示文字；格式不對就不理', () {
    final ok = cloudReturnOf(
        Uri.parse('https://x/?cs=$sid&cloud=linked&provider=google'))!;
    expect(ok.ok, isTrue);
    expect(ok.storeId, sid);
    expect(ok.message, '已經連好 Google 了');
    expect(
        cloudReturnOf(
                Uri.parse('https://x/?cs=$sid&cloud=cancel&provider=dropbox'))!
            .message,
        '沒有連結（你在 Dropbox 按了取消）');
    expect(
        cloudReturnOf(Uri.parse(
                'https://x/?cs=$sid&cloud=error&provider=google&msg=invalid_grant'))!
            .message,
        '連結 Google 沒有成功：invalid_grant');
    expect(
        cloudReturnOf(
            Uri.parse('https://x/?cs=$sid&cloud=hack&provider=google')),
        isNull);
    expect(
        cloudReturnOf(
            Uri.parse('https://x/?cs=../x&cloud=linked&provider=google')),
        isNull);
    expect(
        cloudReturnOf(
            Uri.parse('https://x/?cs=$sid&cloud=linked&provider=onedrive')),
        isNull);
    expect(cloudReturnOf(Uri.parse('https://x/?auto=1')), isNull);
  });

  test('最近備份那一行', () {
    final now = DateTime(2031, 5, 2, 10);
    expect(
        cloudBackupLine(
            const CloudLink(provider: 'google', scopes: [driveScope]),
            now: now),
        '還沒備份過，每天凌晨 4 點自動備份');
    expect(
        cloudBackupLine(
            CloudLink(
                provider: 'google',
                scopes: const [driveScope],
                lastBackupAt: DateTime(2031, 5, 2, 4, 7),
                lastBackupFile: '隱城_2031-05-02.xlsx'),
            now: now),
        '最近備份：今天 04:07（隱城_2031-05-02.xlsx）');
    expect(
        cloudBackupLine(
            CloudLink(
                provider: 'dropbox', lastBackupAt: DateTime(2031, 5, 1, 4, 7)),
            now: now),
        '最近備份：昨天 04:07');
    expect(
        cloudBackupLine(
            CloudLink(
                provider: 'dropbox', lastBackupAt: DateTime(2031, 4, 28, 4, 7)),
            now: now),
        '最近備份：4 月 28 日 04:07');
    expect(
        cloudBackupLine(CloudLink(provider: 'dropbox', backupRequestedAt: now),
            now: now),
        '正在備份…');
    expect(
        cloudBackupLine(
            const CloudLink(provider: 'google', scopes: [gmailScope]),
            now: now),
        '沒有給雲端硬碟的權限，不會備份；要備份請重新連結並勾選雲端硬碟');
  });

  group('示範版', () {
    Future<(DemoRepository, String)> owner() async {
      final repo = DemoRepository();
      await repo.signIn('owner@demo', 'x');
      final m = (await repo.myMemberships()).first;
      return (repo, m.storeId);
    }

    test('老闆連結 → 立即備份 → 解除', () async {
      final (repo, store) = await owner();
      expect(await repo.cloudLinks(store), isEmpty);
      expect((await repo.cloudProviders()).google, isTrue);
      expect(await repo.cloudLinkStartUrl(store, 'google', 'https://x/'), '');
      final l = (await repo.cloudLinks(store)).single;
      expect(l.canMail && l.canStore, isTrue);
      await repo.cloudBackupNow(store, 'google');
      expect((await repo.cloudLinks(store)).single.lastBackupFile,
          endsWith('.xlsx'));
      await repo.cloudUnlink(store, 'google');
      expect(await repo.cloudLinks(store), isEmpty);
    });

    test('只能看的時候也能備份（備份＝匯出）', () async {
      final (repo, store) = await owner();
      DemoRepository.debugReadOnly = true;
      addTearDown(() => DemoRepository.debugReadOnly = null);
      await repo.cloudLinkStartUrl(store, 'dropbox', 'https://x/');
      await repo.cloudBackupNow(store, 'dropbox');
      expect((await repo.cloudLinks(store)).single.lastBackupAt, isNotNull);
    });

    test('店長碰不到', () async {
      final repo = DemoRepository();
      await repo.signIn('manager@demo', 'x');
      final store = (await repo.myMemberships()).first.storeId;
      expect(() => repo.cloudLinks(store), throwsA(anything));
      expect(() => repo.cloudLinkStartUrl(store, 'google', 'https://x/'),
          throwsA(anything));
    });
  });
}
