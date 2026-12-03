/// 公版的試用與帳號狀態、條款（ops 0188，老闆 2026-12-03：每月 990 含稅、分店每家 690、先不開年繳、金流綠界）。
/// 兩家店沒有訂閱紀錄（managed=false），畫面上什麼都不顯示。
library;

class SubscriptionStatus {
  const SubscriptionStatus({
    required this.managed,
    this.status,
    this.access = 'full',
    this.trialEndsAt,
    this.daysLeft,
    this.pastDueSince,
    this.storeCount = 1,
    this.priceFirst,
    this.priceExtra,
    this.monthlyTotal,
  });

  /// 有沒有訂閱紀錄（兩家店、還沒更新的資料庫＝false）
  final bool managed;

  /// trial 試用中、active 正常、past_due 扣款失敗、suspended 停用、cancelled 已取消
  final String? status;

  /// full 照常、readonly 只能看、suspended 停用（也只能看）
  final String access;
  final DateTime? trialEndsAt;
  final int? daysLeft;
  final DateTime? pastDueSince;
  final int storeCount;

  /// 價格只有老闆拿得到（其他人是 null）
  final int? priceFirst, priceExtra, monthlyTotal;

  static const none = SubscriptionStatus(managed: false);

  bool get readOnly => managed && access != 'full';
  bool get trial => status == 'trial';

  factory SubscriptionStatus.fromJson(Map<String, dynamic> j) {
    DateTime? d(Object? v) => v == null ? null : DateTime.tryParse(v.toString())?.toLocal();
    int? i(Object? v) => v == null ? null : (v is num ? v.toInt() : int.tryParse(v.toString()));
    return SubscriptionStatus(
      managed: j['managed'] == true,
      status: j['status'] as String?,
      access: (j['access'] as String?) ?? 'full',
      trialEndsAt: d(j['trial_ends_at']),
      daysLeft: i(j['days_left']),
      pastDueSince: d(j['past_due_since']),
      storeCount: i(j['store_count']) ?? 1,
      priceFirst: i(j['price_first']),
      priceExtra: i(j['price_extra']),
      monthlyTotal: i(j['monthly_total']),
    );
  }
}

/// 標題列下面那一條：要不要顯示、寫什麼、是不是警告色。不用顯示回 null
({String text, bool warn})? subscriptionBanner(SubscriptionStatus s, {required bool owner}) {
  if (!s.managed) return null;
  if (s.access == 'suspended') {
    return (text: owner ? '帳號已停用，資料只能看。付款後馬上恢復。' : '這家店的帳號已停用，資料只能看。', warn: true);
  }
  if (s.readOnly) {
    final why = switch (s.status) {
      'trial' => '試用已經結束',
      'past_due' => '扣款沒有成功',
      'cancelled' => '方案已取消',
      _ => '還沒付款',
    };
    return (text: owner ? '$why，現在只能看、不能新增或修改。付款後馬上恢復。' : '$why，現在只能看、不能新增或修改。請找老闆處理。', warn: true);
  }
  if (s.status == 'past_due') {
    return (text: owner ? '這個月扣款沒有成功，請更新付款方式，以免變成只能看。' : '這家店這個月扣款沒有成功，請提醒老闆。', warn: true);
  }
  // 試用最後 7 天才提醒；老闆才看得到（員工不用煩惱付款）
  if (s.trial && owner && (s.daysLeft ?? 99) <= 7) {
    final n = s.daysLeft ?? 0;
    return (text: n <= 0 ? '今天是試用最後一天。' : '試用還剩 $n 天。', warn: false);
  }
  return null;
}

/// 每月費用的算式（只有老闆看得到價格）：「990 ＋ 690 × 1 ＝ 1,680」
String? subscriptionFormula(SubscriptionStatus s) {
  final f = s.priceFirst, e = s.priceExtra, t = s.monthlyTotal;
  if (f == null || e == null || t == null) return null;
  final extra = s.storeCount - 1;
  String n(int v) => v.toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},');
  return extra <= 0 ? '\$${n(f)}' : '\$${n(f)} ＋ \$${n(e)} × $extra ＝ \$${n(t)}';
}

/// 條款（服務條款、隱私權政策、資料處理約定）的一個版本
class TermsDoc {
  const TermsDoc({required this.doc, required this.version, required this.title, required this.url});
  final String doc, version, title, url;

  factory TermsDoc.fromJson(Map<String, dynamic> j) => TermsDoc(
      doc: j['doc'] as String, version: j['version'] as String, title: j['title'] as String, url: j['url'] as String);

  Map<String, String> toAccept() => {'doc': doc, 'version': version};
}

/// 公版條款頁（App 旁邊的 legal/，跟資料庫裡的網址同一份；資料庫還沒設定版本時用）
const termsLinks = [('服務條款', 'legal/terms.html'), ('隱私權政策', 'legal/privacy.html'), ('資料處理約定', 'legal/dpa.html')];

/// 相對網址換成這一份 App 底下的網址
String termsUrl(String path) => path.startsWith('http') ? path : Uri.base.resolve(path).toString();
