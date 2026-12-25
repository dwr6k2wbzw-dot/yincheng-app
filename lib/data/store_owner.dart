// 老闆與移交、改店型（ops 0372，只有公版）：資料和畫面上的話都在這裡，好測試。
import 'cloud_links.dart' show cloudMenuTitle;
import 'revenue_lines.dart' show storeKindLabel;

DateTime? _time(Object? v) => v is String ? DateTime.tryParse(v)?.toLocal() : null;

/// 送出去、還沒回覆的那一個（一家店一次一個，7 天內有效）
class OwnerOffer {
  const OwnerOffer({required this.id, required this.transfer, required this.toUserId, required this.toName, required this.fromName, this.expiresAt});
  final String id, toUserId, toName, fromName;

  /// true＝把店交給他（頂讓）；false＝加他當老闆（合夥、夫妻）
  final bool transfer;
  final DateTime? expiresAt;

  static OwnerOffer? fromRpc(Object? j) => j is! Map
      ? null
      : OwnerOffer(
          id: '${j['id']}',
          transfer: j['kind'] == 'transfer',
          toUserId: '${j['to_user']}',
          toName: '${j['to_name'] ?? ''}',
          fromName: '${j['from_name'] ?? ''}',
          expiresAt: _time(j['expires_at']));
}

/// 「老闆與移交」那一頁要的（public.owner_state）
class OwnerState {
  const OwnerState({this.holderId, this.meHolder = false, this.owners = 1, this.stores = 1, this.linked = const [], this.offer});

  /// 開這個帳號的老闆：方案、付款、刪店看他；移交、改另一位老闆的身分也只有他能按
  final String? holderId;
  final bool meHolder;

  /// 這家店有幾位老闆、這個帳號有幾家店
  final int owners, stores;

  /// 還接著原本老闆自己帳號的東西：cloud、ai、line、openapi
  final List<String> linked;
  final OwnerOffer? offer;

  static OwnerState fromRpc(Object? j) {
    final m = j is Map ? j : const {};
    return OwnerState(
        holderId: m['holder'] as String?,
        meHolder: m['me_holder'] == true,
        owners: (m['owners'] as num?)?.toInt() ?? 1,
        stores: (m['stores'] as num?)?.toInt() ?? 1,
        linked: [for (final x in m['linked'] is List ? m['linked'] as List : const []) '$x'],
        offer: OwnerOffer.fromRpc(m['offer']));
  }
}

/// 有人想加我當老闆、把店交給我（public.owner_offer_mine）
class OwnerInvite {
  const OwnerInvite({required this.id, required this.storeId, required this.storeName, required this.transfer, required this.fromName, this.expiresAt});
  final String id, storeId, storeName, fromName;
  final bool transfer;
  final DateTime? expiresAt;

  static List<OwnerInvite> listFrom(Object? j) => [
        if (j is List)
          for (final x in j)
            if (x is Map)
              OwnerInvite(
                  id: '${x['id']}',
                  storeId: '${x['store_id']}',
                  storeName: '${x['store'] ?? ''}',
                  transfer: x['kind'] == 'transfer',
                  fromName: '${x['from_name'] ?? ''}',
                  expiresAt: _time(x['expires_at'])),
      ];

  String get title => transfer ? '$fromName 想把「$storeName」交給你' : '$fromName 想加你當「$storeName」的老闆';

  /// 接受之後會怎樣
  List<String> get after => transfer
      ? ['你變成老闆，$fromName 改成店長。', '資料、員工、方案和到期日都照舊，之後由你付款。', '不認識這個人或這家店，請按「不要」。']
      : [
          '你跟 $fromName 一樣，看得到、改得到全部：營收、薪資、員工的權限、方案與付款。',
          '之後不想當了，到「方案與付款 → 老闆與移交」按「不當老闆了」。',
          '不認識這個人或這家店，請按「不要」。'
        ];
}

/// 還接著原本老闆自己帳號的東西：換人之後要到哪裡換成自己的（[leaving]＝講給要離開的人聽）
List<String> ownerLinkedLines(List<String> linked) => [
      for (final x in linked)
        if ({
              'cloud': '備份用的 Google／Dropbox 帳號（⋯ → $cloudMenuTitle）',
              'ai': '店裡存的 AI 金鑰（用的是原本老闆的額度）',
              'line': '店裡的 LINE 官方帳號（⋯ → 設定 → LINE）',
              'openapi': '開放平台的金鑰：你不是老闆之後就失效，要重新產生',
            }[x]
            case final s?)
          s,
    ];

/// 改成另一種店會怎樣（public.store_kind_plan）。[raw] 原樣留著：按下去時帶回去，中間有人記了帳就要重看
class StoreKindPlan {
  const StoreKindPlan({required this.to, this.from, this.mode, this.blocked, this.swap = const [], this.keep = const {}, this.cutoff, this.raw = const {}});
  final String to;
  final String? from;

  /// 下面那一格換成 pos（點單）／booking（訂位）；null＝不變
  final String? mode;

  /// 現在不能改的原因（還有訂位、還有單沒做完）
  final String? blocked;

  /// 換成新店型的起手設定；[keep]＝照舊的（used 用過、edited 你改過）
  final List<String> swap;
  final Map<String, String> keep;

  /// 營業日改成幾點換日
  final String? cutoff;
  final Map<String, dynamic> raw;

  static StoreKindPlan fromRpc(Map<String, dynamic> j) => StoreKindPlan(
        to: '${j['to']}',
        from: j['from'] as String?,
        mode: j['mode'] as String?,
        blocked: j['blocked'] as String?,
        swap: [for (final x in j['swap'] as List? ?? const []) '$x'],
        keep: {for (final x in j['keep'] as List? ?? const []) '${(x as Map)['what']}': '${x['why']}'},
        cutoff: j['cutoff'] as String?,
        raw: j,
      );

  static const names = {'categories': '進貨類別', 'lines': '收款方式與營收分類', 'accounts': '會計科目', 'shifts': '班別', 'cutoff': '營業日換日時間'};
  static String _join(Iterable<String> xs) => xs.map((x) => names[x] ?? x).join('、');

  /// 按下去之前看到的：會換的、照舊的，一行一件
  List<String> get lines {
    final used = [for (final e in keep.entries) if (e.value == 'used') e.key], edited = [for (final e in keep.entries) if (e.value == 'edited') e.key];
    final hour = int.tryParse((cutoff ?? '').split(':').first);
    return [
      if (mode == 'pos') '「訂位」那一格換成「點單」。線上訂位會關掉；訂位的設定和紀錄都留著，改回來還在。',
      if (mode == 'booking') '「點單」那一格換成「訂位」，客人掃碼點餐也停掉；菜單和點單紀錄都留著，改回來還在。',
      if (swap.isNotEmpty) '${_join(swap)}換成「${storeKindLabel(to)}」的（還沒用過，直接換）。',
      if (used.isNotEmpty) '${_join(used)}照舊：已經有紀錄在用，要改到各自的設定頁改。',
      if (edited.isNotEmpty) '${_join(edited)}照舊：你改過了。',
      if (hour != null) '營業日改成凌晨 $hour 點換日。',
      if (mode == null && swap.isEmpty && keep.isEmpty && cutoff == null) '只換店型，其他都不變。',
      '營收、進貨、員工、班表都不會動。',
    ];
  }
}

/// 新增分店照原店的設定（ops 0372 store_add_branch 的 p_copy）：代號、按鈕上的字
const branchCopyChoices = [('categories', '進貨類別'), ('lines', '收款與營收分類'), ('accounts', '會計科目'), ('shifts', '班別')];
