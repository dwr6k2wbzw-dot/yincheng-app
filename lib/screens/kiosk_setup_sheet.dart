import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/copy_button.dart';

/// 設定店裡的打卡平板（老闆 2026-12-12「打卡平板只留一種設法」）：打卡「開始使用」、出勤管理「打卡機」共用這一個。
/// 兩條路放在同一個地方選：平板還沒有帳號 → 產生平板用的邀請碼；店裡已經有共用帳號 → 選它。
/// 只有老闆能做（資料庫也擋）。回傳 true＝有改到（呼叫的畫面重讀）。
Future<bool> showKioskSetup(BuildContext context, Membership m) async {
  final choice = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    backgroundColor: AppColors.card,
    builder: (c) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 4),
          child: Text('設定店裡的打卡平板', style: TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text('店裡放一台平板，用一個店裡共用的帳號登入，第一頁就是打卡鍵盤；員工輸入自己的 4 位數密碼打卡。',
              style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
        ),
        ListTile(
          key: const Key('kiosk-setup-invite'),
          leading: const Icon(Icons.tablet_mac_outlined),
          title: const Text('平板還沒有帳號：產生平板用的邀請碼'),
          subtitle: const Text('在平板上用邀請碼建立一個店裡共用的帳號（建議）', style: TextStyle(fontSize: AppType.small)),
          onTap: () => Navigator.pop(c, 'invite'),
        ),
        ListTile(
          key: const Key('kiosk-setup-account'),
          leading: const Icon(Icons.person_pin_outlined),
          title: const Text('店裡已經有共用的帳號：選它'),
          subtitle: const Text('原本的功能不變，登入後第一頁多一個打卡', style: TextStyle(fontSize: AppType.small)),
          onTap: () => Navigator.pop(c, 'account'),
        ),
        const SizedBox(height: 8),
      ]),
    ),
  );
  if (!context.mounted) return false;
  if (choice == 'invite') return _invite(context, m);
  if (choice == 'account') return _pickAccount(context, m);
  return false;
}

Future<bool> _invite(BuildContext context, Membership m) async {
  final String code;
  try {
    code = await AppScope.of(context).repo.attendanceKioskInvite(m.storeId);
  } catch (e) {
    if (context.mounted) showMessage(context, friendlyError(e), error: true);
    return false;
  }
  if (!context.mounted) return true;
  await showDialog<void>(context: context, builder: (c) => KioskInviteDialog(code: code));
  return true;
}

/// 選一個店裡共用的帳號設成打卡用帳號（ops 0112）。權限照舊，登入後第一頁多一個密碼打卡
Future<bool> _pickAccount(BuildContext context, Membership m) async {
  final repo = AppScope.of(context).repo;
  final List<KioskAccountCandidate> list;
  try {
    list = await repo.kioskAccountCandidates(m.storeId);
  } catch (e) {
    if (context.mounted) showMessage(context, friendlyError(e), error: true);
    return false;
  }
  if (!context.mounted) return false;
  final pick = await showDialog<KioskAccountCandidate>(
    context: context,
    builder: (d) => AlertDialog(
      title: const Text('選店裡共用的帳號'),
      content: SizedBox(
        width: 400,
        child: ListView(shrinkWrap: true, children: [
          const Text('原本能用的功能都不變，登入後第一頁多一個「打卡」，員工輸入自己的 4 位數密碼打卡。這個帳號不能連到員工資料，也不能幫自己打卡。'),
          const SizedBox(height: 8),
          if (list.isEmpty)
            Text('這家店沒有可以選的帳號（老闆、店長不能設）。可以改用「產生平板用的邀請碼」。',
                style: TextStyle(color: AppColors.muted)),
          for (final c in list)
            ListTile(
              contentPadding: EdgeInsets.zero,
              enabled: c.blocked == null,
              title: Text(c.displayName),
              subtitle: Text(c.blocked ?? roleLabel(roleFrom(c.role))),
              onTap: c.blocked == null ? () => Navigator.pop(d, c) : null,
            ),
        ]),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('取消'))],
    ),
  );
  if (pick == null || !context.mounted) return false;
  try {
    await repo.setKioskAccount(m.storeId, pick.userId);
    if (context.mounted) showMessage(context, '已把「${pick.displayName}」設成打卡用帳號');
    return true;
  } catch (e) {
    if (context.mounted) showMessage(context, friendlyError(e), error: true);
    return false;
  }
}

/// 平板用的邀請碼：只顯示這一次，附上在平板上要做的步驟
class KioskInviteDialog extends StatelessWidget {
  const KioskInviteDialog({required this.code});
  final String code;

  @override
  Widget build(BuildContext context) {
    const steps = [
      '在店裡的平板打開這個 App 的網址（建議加到主畫面）。',
      '登入頁選「我有邀請碼」，用一個新的 Email 建立帳號（例如店裡共用的信箱，不要用員工自己的）。',
      '輸入下面這組邀請碼。完成後平板的第一頁就是打卡鍵盤。',
    ];
    return AlertDialog(
      title: const Text('平板用的邀請碼'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < steps.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  '${i + 1}. ${steps[i]}',
                  style: const TextStyle(fontSize: AppType.small, height: 1.5),
                ),
              ),
            const SizedBox(height: 4),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 14),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: AppColors.cardHigh,
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: SelectableText(
                code,
                style: const TextStyle(
                  fontSize: AppType.display,
                  fontWeight: AppFont.figure,
                  letterSpacing: 2,
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              '14 天內有效、只能用一次；這組代碼現在才看得到，關掉後忘了就重新產生。這個帳號只有兼職的權限，不能連到員工資料。',
              style: TextStyle(
                color: AppColors.muted,
                fontSize: AppType.small,
                height: 1.5,
              ),
            ),
          ],
        ),
      ),
      actions: [
        CopyButton(text: code, label: '複製'),
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('好了'),
        ),
      ],
    );
  }
}
