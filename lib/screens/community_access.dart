import 'dart:async';
import 'package:flutter/material.dart';
import '../data/community.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// 只廣播需要重新查詢的店號，不把店家、照片或貼文放入共享快取。
enum CommunityChange { visibility, posts, inbox }

final _changes = StreamController<(String, CommunityChange)>.broadcast(sync: true);

void notifyCommunityChanged(String store, CommunityChange kind) => _changes.add((store, kind));

const communityAccessDenied = '本店目前沒有商圈使用權限。';

Future<void> changeCommunityBlock(CommunityApi api, String store, String cid, bool on) async {
  await api.block(store, cid, on);
  notifyCommunityChanged(store, CommunityChange.visibility);
}

mixin CommunityVisibility<T extends StatefulWidget> on State<T> {
  StreamSubscription<(String, CommunityChange)>? _subscription;

  /// 封鎖或存取權限變更時所有相關畫面重讀。其他寫入只通知指定的列表，不重開正在操作的貼文或對話。
  void watchCommunity(String store, VoidCallback reset, {CommunityChange? list}) {
    _subscription?.cancel();
    _subscription = _changes.stream.listen((event) {
      final (id, kind) = event;
      if (mounted && store == id && (kind == CommunityChange.visibility || kind == list)) reset();
    });
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }
}

/// 頁面打開後同意版本或處分狀態仍可能改變。資料庫是最後的權限判斷。
Future<String?> communityRestriction(CommunityApi api, String storeId) async {
  try {
    final status = await api.status(storeId);
    if (!status.available || !status.joined) return communityAccessDenied;
    if (status.suspendedUntil != null) return '平台已暫停本店發言，目前只能閱讀。';
    if (!status.rulesOk) return status.isOwner ? '請回商圈首頁同意新版規範後再發言。' : '請等老闆同意新版規範後再發言。';
    return null;
  } catch (_) {
    return '暫時無法確認發言權限，請稍後再試。';
  }
}

/// 按送出時再確認一次：可以就回 null，不行回原因
Future<String?> communitySendProblem(CommunityApi api, String storeId) async {
  final reason = await communityRestriction(api, storeId);
  if (reason == communityAccessDenied) notifyCommunityChanged(storeId, CommunityChange.visibility);
  return reason;
}

/// 整頁的輸入列用（原因放提示條）；從下面滑上來的面板用 [communitySendProblem]＋[CommunityProblem]
Future<bool> communityMaySend(BuildContext context, CommunityApi api, String storeId) async {
  final reason = await communitySendProblem(api, storeId);
  if (!context.mounted) return false;
  if (reason == null) return true;
  showMessage(context, reason, error: true);
  return false;
}

/// 面板裡送不出去的原因，放在按鈕正上方（老闆 2026-12-23：原本用提示條，被面板蓋住，按了像沒反應）
class CommunityProblem extends StatelessWidget {
  const CommunityProblem(this.text, {super.key});
  final String? text;
  @override
  Widget build(BuildContext context) => text == null
      ? const SizedBox.shrink()
      : Semantics(
          liveRegion: true,
          child: Container(
            key: const Key('community-problem'),
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            decoration: BoxDecoration(
              color: AppColors.bad.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(AppRadius.md),
              border: Border.all(color: AppColors.bad.withValues(alpha: 0.5)),
            ),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(padding: const EdgeInsets.only(top: 1), child: Icon(Icons.error_outline, size: 18, color: AppColors.bad)),
              const SizedBox(width: 8),
              Expanded(child: Text(text!, style: const TextStyle(fontSize: AppType.small, height: 1.5, fontWeight: FontWeight.w500))),
            ]),
          ),
        );
}

/// 私訊別家店的按鈕（貼文頁、名片頁共用）：照「我跟這家店聊到哪」寫字（老闆 2026-12-23）。
/// 已邀請、已在對話就不會再叫你寫一次邀請；婉拒過的寫哪天之後可以再邀
class CommunityTalkButton extends StatelessWidget {
  const CommunityTalkButton({super.key, required this.pair, this.interested = false, required this.onPressed, required this.buttonKey});
  final CommunityPair? pair;

  /// 徵求、合作還在找：叫「我有興趣」
  final bool interested;
  final VoidCallback onPressed;
  final Key buttonKey;

  @override
  Widget build(BuildContext context) {
    final talk = communityTalk(pair, interested: interested);
    final label = Text(talk.label);
    if (pair?.state == 'invited_out') {
      return OutlinedButton.icon(key: buttonKey, onPressed: onPressed, icon: const Icon(Icons.schedule_send_outlined), label: label);
    }
    // 等你處理的、還在找的：主色；其他是一般的私訊
    if (pair?.state == 'invited_in' || (!talk.open && interested && talk.wait == null)) {
      return FilledButton.icon(
          key: buttonKey,
          onPressed: onPressed,
          icon: Icon(talk.open ? Icons.mark_chat_unread_outlined : Icons.waving_hand_outlined),
          label: label);
    }
    final button = FilledButton.tonalIcon(
        key: buttonKey, onPressed: talk.wait == null ? onPressed : null, icon: const Icon(Icons.chat_bubble_outline), label: label);
    if (talk.wait == null) return button;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      button,
      const SizedBox(height: 8),
      Text('上次的邀請沒有成立，${talk.wait!.month}/${talk.wait!.day} 之後可以再邀。',
          textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
    ]);
  }
}

class CommunityReadOnly extends StatelessWidget {
  final String reason;
  const CommunityReadOnly(this.reason, {super.key});
  @override
  Widget build(BuildContext context) => SafeArea(
        top: false,
        child: Container(
          decoration: BoxDecoration(color: AppColors.cardHigh, borderRadius: BorderRadius.circular(14)),
          margin: const EdgeInsets.fromLTRB(16, 6, 16, 12),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          constraints: const BoxConstraints(maxWidth: 640),
          child: Row(children: [
            Icon(Icons.lock_outline, size: 18, color: AppColors.primary),
            const SizedBox(width: 10),
            Expanded(child: Text(reason, style: const TextStyle(height: 1.5, fontSize: 14))),
          ]),
        ),
      );
}
