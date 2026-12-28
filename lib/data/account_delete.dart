/// 自己刪除 App 帳號（公版，ops 0190，老闆 2026-12-04）：資料庫 account_delete_check 回來的結果、畫面上的說明。
/// 兩家店那一份（環境沒開放自助註冊）allowed＝false，畫面上也沒有入口。
library;

typedef AccountDeleteBlocker = ({String storeId, String storeName, String reason});

class AccountDeleteCheck {
  const AccountDeleteCheck({required this.allowed, this.blockers = const [], this.closingStores = const []});

  /// 這個環境能不能自己刪（兩家店那一份、資料庫還沒更新＝false）
  final bool allowed;

  /// 擋住的原因：owner＝還在當老闆（店沒申請刪除）、kiosk＝打卡平板的公用帳號
  final List<AccountDeleteBlocker> blockers;

  /// 申請刪除中、自己是老闆的店：帳號刪掉之後就沒有人能恢復
  final List<String> closingStores;

  bool get canDelete => allowed && blockers.isEmpty;

  factory AccountDeleteCheck.fromJson(Map<String, dynamic> j) => AccountDeleteCheck(
        allowed: j['allowed'] == true,
        blockers: [
          for (final b in (j['blockers'] as List? ?? const []))
            if (b is Map) (storeId: '${b['store_id']}', storeName: '${b['store_name']}', reason: '${b['reason']}'),
        ],
        closingStores: [for (final n in (j['closing_stores'] as List? ?? const [])) '$n'],
      );
}

/// 為什麼現在不能刪（null＝可以刪）
String? accountDeleteBlockText(AccountDeleteCheck c) {
  if (!c.allowed) return '這裡不能自己刪除帳號，請找老闆處理。';
  final kiosk = c.blockers.where((b) => b.reason == 'kiosk').toList();
  if (kiosk.isNotEmpty) {
    return '這是「${kiosk.first.storeName}」店裡平板用的帳號。請老闆先在「右上角 ⋯ → 設定 → 店裡的平板」取消，才能刪除。';
  }
  final owner = [
    for (final n in {for (final b in c.blockers) if (b.reason == 'owner') b.storeName}) '「$n」',
  ];
  if (owner.isNotEmpty) {
    return '你是${owner.join('、')}唯一的老闆。店要繼續開：先到「方案與付款 → 老闆與移交」把店交給別人，或加一位老闆。'
        '店不開了：到「方案與付款」刪除店家（整個帳號底下的店一起刪，資料保留 90 天）。';
  }
  return null;
}
