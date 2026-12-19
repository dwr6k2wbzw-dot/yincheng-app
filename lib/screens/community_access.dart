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

Future<bool> communityMaySend(BuildContext context, CommunityApi api, String storeId) async {
  final reason = await communityRestriction(api, storeId);
  if (!context.mounted) return false;
  if (reason == null) return true;
  if (reason == communityAccessDenied) notifyCommunityChanged(storeId, CommunityChange.visibility);
  showMessage(context, reason, error: true);
  return false;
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
