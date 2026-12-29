import 'dart:async';

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../data/subscription.dart';
import '../services/attendance_csv.dart';
import '../services/clock.dart';
import '../services/open_external.dart';
import '../services/pl_export.dart' as pl;
import '../widgets/copy_button.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'add_branch_screen.dart';
import 'export_center_screen.dart';
import 'store_owner_screen.dart';

/// 方案與付款（公版，ops 0188；只有老闆）：目前的狀態、費用怎麼算、條款。
/// 線上綁卡（綠界信用卡定期定額）開放前（[selfPayOpen]），付款一律寫「寫信給我們開通」。
class PlanScreen extends StatefulWidget {
  const PlanScreen({super.key, required this.membership});
  final Membership membership;
  @override
  State<PlanScreen> createState() => _PlanScreenState();
}

class _PlanScreenState extends State<PlanScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      AppScope.of(context).loadSubscription(); // 進來時重讀一次（試用天數會變）
      AppScope.of(context).loadAllOrderModes(); // 有分店：到期、刪除會停掉什麼，要看每一家
    });
  }

  /// 回主畫面的條款那一頁（條款改版時選了「先照原本的用」的人）
  void _openTerms(AppState state) {
    Navigator.of(context).popUntil((r) => r.isFirst);
    state.reviewTerms();
  }

  /// 續付之後照新版的條款：先請他看過，再回來寫信
  Future<void> _termsFirst(AppState state) async {
    final go = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('先看一下新版的條款'),
        content: const Text('續付之後照新版的條款。看過、按同意之後，再回來按「聯絡開通」。', style: TextStyle(height: 1.6)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('先不要')),
          FilledButton(key: const Key('terms-first-go'), onPressed: () => Navigator.pop(c, true), child: const Text('看條款')),
        ],
      ),
    );
    if (go == true && mounted) _openTerms(state);
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context), s = state.sub;
    // 條款改版選了「先照原本的用」：續付之前要先看過新版（條款第 14 條）
    final newTerms = state.termsPending.isNotEmpty;
    // 只能看的時候，付款方式（和怎麼找我們）放在最上面：從標題列「付款繼續使用」點進來不用捲到最下面（第五份報告 U22）
    // 扣款失敗也一樣（標題列那條寫「付款繼續使用」，點進來付款要在最上面；程式審查 2026-12-08）
    final locked = s.managed && !s.closing && (s.readOnly || s.access == 'suspended' || s.status == 'past_due');
    final payment = Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('付款方式', style: TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading)),
          const SizedBox(height: 8),
          Text(
              selfPayOpen
                  ? '信用卡每月自動扣款（綠界代收），每次扣款後開立電子發票。試用期間不用付款，試用結束前可以在這裡綁定信用卡。'
                  : payByContactText(s),
              key: const Key('plan-pay-how'),
              style: TextStyle(color: AppColors.muted, height: 1.5)),
          // 已經只能看的店：只有一個要做的事（ZG-01：標題列寫什麼，這裡就是那一顆）
          // 試用中也要按得到：上面那句叫他按「聯絡開通」（Codex P2，#413 補審）
          if (!selfPayOpen && s.managed && !s.closing) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const Key('plan-contact'),
              // 許願單拿掉了（老闆 2026-12-15）：打開寫信，主旨帶店名
              onPressed: () => newTerms ? _termsFirst(state) : openExternal(supportMailto(widget.membership.storeName, body: planMailBody(s))),
              icon: const Icon(Icons.support_agent_outlined),
              label: const Text('聯絡開通'),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
            ),
            // 試用中也寫出信箱（GPT63E：只有只能看的店才看得到信箱；手機沒設好寄信也能複製）
            const SizedBox(height: 6),
            Row(key: const Key('plan-support-email'), children: [
              Expanded(
                  child: Text('客服信箱 $supportEmail',
                      style: TextStyle(color: AppColors.muted, fontSize: AppType.small))),
              CopyButton(text: supportEmail, label: '複製'),
            ]),
          ],
        ]),
      ),
    );
    return Scaffold(
      appBar: AppBar(title: Text(pageTitle('方案與付款', widget.membership.storeName))),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
        _StatusCard(s: s),
        const SizedBox(height: 16),
        if (newTerms) ...[
          Card(
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              key: const Key('plan-terms'),
              leading: const Icon(Icons.description_outlined),
              title: const Text('條款有新版，還沒同意'),
              subtitle: Text('現在照原本的條款；要續付，先看過新版', style: TextStyle(fontSize: AppType.small, color: AppColors.muted)),
              trailing: const Icon(Icons.chevron_right),
              minTileHeight: 60,
              onTap: () => _openTerms(state),
            ),
          ),
          const SizedBox(height: 16),
        ],
        if (locked) ...[payment, const SizedBox(height: 16)],
        _PriceCard(s: s, membership: widget.membership),
        const SizedBox(height: 16),
        // 訂閱管理（交辦任務 BILLING-01，2026-12-04）：第一次扣款、之後每月多少、怎麼取消、到期後能做什麼、匯出
        _ManageCard(s: s, membership: widget.membership),
        const SizedBox(height: 16),
        _AiQuotaCard(storeId: widget.membership.storeId),
        const SizedBox(height: 16),
        if (!locked) ...[payment, const SizedBox(height: 16)],
        // 老闆與移交（ops 0372，測試報告 F-11）：合夥、頂讓不用刪店重開
        if (s.managed && !s.closing) ...[
          Card(
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              key: const Key('plan-owner'),
              leading: const Icon(Icons.manage_accounts_outlined),
              title: const Text('老闆與移交'),
              subtitle: Text('加一位老闆（合夥、夫妻），或把店交給別人（頂讓）', style: TextStyle(fontSize: AppType.small, color: AppColors.muted)),
              trailing: const Icon(Icons.chevron_right),
              minTileHeight: 60,
              onTap: () => Navigator.of(context)
                  .push(MaterialPageRoute<void>(builder: (_) => StoreOwnerScreen(membership: widget.membership))),
            ),
          ),
          const SizedBox(height: 16),
        ],
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(children: [
            for (final (title, url) in termsLinks)
              ListTile(
                title: Text(title),
                trailing: const Icon(Icons.open_in_new, size: 20),
                minTileHeight: 52,
                onTap: () => openExternal(termsUrl(url)),
              ),
          ]),
        ),
        // 刪除店家（ops 0190，#13）：放在最下面；申請了之後這裡變成「恢復」
        // 只關這一家分店（ops 0240，正式版第二輪實測 #5）：還有別家開著才出現；關了之後變成「重新打開」
        if (s.managed && !s.closing && (s.branchClosed || (s.openStores ?? s.storeCount) > 1)) ...[
          const SizedBox(height: 24),
          _BranchCard(s: s, membership: widget.membership),
        ],
        if (s.managed) ...[
          const SizedBox(height: 24),
          _CloseCard(s: s, membership: widget.membership),
        ],
      ]),
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.s});
  final SubscriptionStatus s;

  @override
  Widget build(BuildContext context) {
    final paid = paidStatusText(s); // ops 0284：平台後台手動開通的店（匯款），寫付到哪天
    var (String title, String body, Color color) = paid != null
        ? (paid.title, paid.body, s.status == 'active' ? AppColors.good : (s.readOnly ? AppColors.bad : AppColors.warn))
        : s.closing
        ? (
            '已經申請刪除',
            '${s.deleteAfter == null ? '保留期限到了以後' : '${dateText(s.deleteAfter!)}以後'}會刪除這個帳號底下所有店的資料（含分店），'
                '刪了就救不回來。在那之前只能看、可以匯出。能不能恢復請看最下面的說明。',
            AppColors.bad
          )
        : switch ((s.status, s.access)) {
      (_, 'suspended') => ('帳號已停用', '資料都還在，只能看、不能新增或修改。$resumeText。', AppColors.bad),
      ('trial', 'readonly') => ('試用已經結束', '資料都還在，現在只能看、不能新增或修改。$resumeText。', AppColors.warn),
      ('trial', _) => (
          '免費試用中',
          '${(s.daysLeft ?? 0) <= 0 ? '今天是最後一天' : '還剩 ${s.daysLeft} 天'}'
              '${s.trialEndsAt == null ? '' : '（到 ${dateText(s.trialEndsAt!)}）'}。試用期間所有功能都能用。',
          AppColors.primary
        ),
      ('active', _) => ('使用中', selfPayOpen ? '每月自動扣款。' : '', AppColors.good),
      ('past_due', 'readonly') => ('扣款沒有成功', '超過 7 天沒付款，現在只能看。更新付款方式後馬上恢復。', AppColors.bad),
      ('past_due', _) => ('扣款沒有成功', '請在 7 天內更新付款方式，之後會變成只能看。', AppColors.warn),
      ('cancelled', _) => ('方案已取消', '資料還在，只能看。重新付款就恢復。', AppColors.muted),
      _ => ('照常使用', '', AppColors.good),
    };
    final booking = _accountModes(context).booking ? bookingPauseText(s) : null;
    if (booking != null) body = body.isEmpty ? booking : '$body$booking';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(width: 10, height: 10, margin: const EdgeInsets.only(top: 8, right: 12),
              decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontSize: AppType.heading, fontWeight: AppFont.heading)),
              if (body.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(body, style: TextStyle(color: AppColors.muted, height: 1.5)),
              ],
            ]),
          ),
        ]),
      ),
    );
  }
}

class _PriceCard extends StatelessWidget {
  const _PriceCard({required this.s, required this.membership});
  final SubscriptionStatus s;
  final Membership membership;

  @override
  Widget build(BuildContext context) {
    final extra = s.priceExtra ?? planExtraMonthly;
    final notOwned = [for (final m in AppScope.of(context).memberships) if (m.role != Role.owner) m];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('費用', style: TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading)),
          const SizedBox(height: 4),
          // 店名選單也列了你不是老闆的店（例：在別人的店當正職）：那幾家不算錢，寫出來才對得起來（第四份報告 Q31）
          // 後來加的老闆不一定每一家都是（ops 0372）：寫這個帳號的店
          Text('${s.canAddBranch ? '你是老闆的店' : '這個帳號的店'}：${s.storeCount} 家。付多久自己選',
              style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
          if (notOwned.isNotEmpty)
            Text('${notOwned.map((m) => '「${m.storeName}」').join('')}你不是老闆，不算在這裡',
                key: const Key('plan-not-owned'),
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
          const SizedBox(height: 8),
          for (final c in planChoices(s)) _row(c.label, ntd(c.total), save: c.save),
          const Divider(height: 24),
          Text(
              s.storeCount > 1
                  ? '第一家店 ${[for (final e in planFirst.entries) ntd(e.key == 1 ? s.priceFirst ?? e.value : e.value)].join('／')}，分店每家每月 ${ntd(extra)}。'
                  : '每多一家分店，每月多 ${ntd(extra)}。',
              style: const TextStyle(height: 1.5)),
          const SizedBox(height: 4),
          Text('都已含營業稅；所有功能都包含在內。自己接的 AI、LINE 官方帳號，費用直接付給那家公司。',
              style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
          // 新增分店（ops 0189，#48）：只能看的時候不能加
          if (s.access == 'full' && !s.canAddBranch)
            Text('要新增分店，請開這個帳號的老闆來加（費用算在他的方案裡）。',
                key: const Key('plan-branch-holder'), style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5))
          else if (s.access == 'full') ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () => Navigator.of(context)
                  .push(MaterialPageRoute(builder: (_) => AddBranchScreen(membership: membership))),
              icon: const Icon(Icons.add_business_outlined, size: 18),
              label: Text('新增分店（每月 +${ntd(extra)}）'),
            ),
          ],
        ]),
      ),
    );
  }

  Widget _row(String k, String v, {required int save}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
          SizedBox(width: 64, child: Text(k)),
          Expanded(
              child: Text(save > 0 ? '省 ${ntd(save)}' : '',
                  style: TextStyle(fontSize: AppType.small, color: AppColors.primary, fontWeight: AppFont.label))),
          Text(v, style: const TextStyle(fontWeight: AppFont.heading, fontSize: AppType.title)),
        ]),
      );
}

/// 一列「名稱：內容」（訂閱管理、AI 次數）
class _KV extends StatelessWidget {
  const _KV(this.k, this.v);
  final String k, v;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 96, child: Text(k, style: TextStyle(color: AppColors.muted))),
          Expanded(child: Text(v, style: const TextStyle(height: 1.45))),
        ]),
      );
}

/// 時間線的一步：左邊圓點和直線、右邊什麼時候和會怎樣
class _Step extends StatelessWidget {
  const _Step({super.key, required this.when, required this.what, required this.last});
  final String when, what;
  final bool last;

  @override
  Widget build(BuildContext context) => IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(
            width: 18,
            child: Column(children: [
              const SizedBox(height: 7),
              Container(width: 8, height: 8, decoration: BoxDecoration(color: AppColors.primary, shape: BoxShape.circle)),
              if (!last) Expanded(child: Container(width: 1.5, margin: const EdgeInsets.only(top: 2), color: AppColors.line)),
            ]),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: last ? 0 : 10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(when, style: const TextStyle(fontWeight: FontWeight.w600, height: 1.45)),
                Text(what, style: TextStyle(color: AppColors.muted, height: 1.45)),
              ]),
            ),
          ),
        ]),
      );
}

class _ManageCard extends StatelessWidget {
  const _ManageCard({required this.s, required this.membership});
  final SubscriptionStatus s;
  final Membership membership;

  @override
  Widget build(BuildContext context) {
    final monthly = planChoices(s).first.total;
    final modes = _accountModes(context);
    final first = switch (s.status) {
      'trial' when s.trialEndsAt != null => '${dateText(s.trialEndsAt!)}（試用結束那天）。綁好信用卡才會扣，沒綁不會扣',
      'active' when s.paidThrough != null => '${paidThroughText(s.paidThrough!)}（匯款開通）', // ops 0284
      'active' => '已經開始，每月自動扣款',
      _ => '綁好信用卡那天',
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('訂閱管理', style: TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading)),
          const SizedBox(height: 8),
          // 線上綁卡還沒開放：不寫「綁好信用卡才會扣」這種這一頁做不到的事（操作驗收 2026-12-22）
          if (selfPayOpen) ...[
            _KV('第一次扣款', first),
            _KV('之後每月', '${ntd(monthly)}（含稅），每次扣款後開電子發票'),
            _KV('取消', s.status == 'trial' ? '試用期間不用取消，沒綁信用卡就不會扣款' : '綁卡之後在這一頁隨時取消；已付的那個月用到月底'),
          ] else ...[
            _KV('什麼時候付', payWhenText(s)),
            const _KV('怎麼付', '一次付一個月、三個月或一年，付款後開電子發票'),
            const _KV('不想用了', '不會自動扣款，不續付就停。已付的不退，可以用到付到的那天；資料照樣可以匯出'),
            const _KV('停業、頂讓', '一次付三個月或一年的，可以寫信申請暫停一次，最長 90 天，付到的日期往後延；店頂讓時，剩下的天數跟著店走'),
          ],
          // 試用到期後照日子排一條（第五份報告 U23：原本「到期沒付款」「訂位頁暫停」寫在兩個地方、說法不一樣）
          if (trialTimeline(s, pos: modes.pos, booking: modes.booking) case final steps when steps.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text('試用到期以後', style: TextStyle(color: AppColors.muted, fontSize: AppType.small, fontWeight: AppFont.label)),
            const SizedBox(height: 4),
            for (final (i, (day, what)) in steps.indexed)
              _Step(key: Key('trial-step-$i'), when: day, what: what, last: i == steps.length - 1),
          ] else
            _KV('到期沒付款', '資料都留著；只能看、不能新增或修改，照樣可以匯出。$resumeText'),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => ExportCenterScreen(membership: membership))),
            icon: const Icon(Icons.download_outlined),
            label: const Text('匯出資料'),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
          ),
        ]),
      ),
    );
  }
}

/// 內建 AI 的次數（試用報告 2026-12-04：方案頁要講清楚有上限）。
/// ops 0194（三份報告 #89，老闆 12/4）：改成每家店每月共用 600 次，所有 AI 功能一起算；接自己的 AI 不算
class _AiQuotaCard extends StatefulWidget {
  const _AiQuotaCard({required this.storeId});
  final String storeId;
  @override
  State<_AiQuotaCard> createState() => _AiQuotaCardState();
}

class _AiQuotaCardState extends State<_AiQuotaCard> {
  AiMonthUsage? _u;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      AppScope.of(context).repo.aiMonthUsage(widget.storeId).then((u) {
        if (mounted) setState(() => _u = u);
      }).catchError((_) {});
    });
  }

  @override
  Widget build(BuildContext context) {
    final u = _u;
    final limit = u?.limit ?? aiMonthLimitDefault;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('內建 AI 的次數', style: TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading)),
          const SizedBox(height: 4),
          Text('包含在費用裡：每家店每月 $limit 次，所有 AI 功能一起算',
              style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          const SizedBox(height: 4),
          Text('AI 助理、拍單據辨識、文件庫讀重點與問答、班表照片、用講的改設定，用一次算一次。',
              style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
          if (u != null) ...[
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.sm),
              child: LinearProgressIndicator(
                value: u.limit == 0 ? 1 : (u.used / u.limit).clamp(0, 1).toDouble(),
                minHeight: 6,
                color: u.left == 0 ? AppColors.bad : AppColors.primary,
                backgroundColor: AppColors.line,
              ),
            ),
            const SizedBox(height: 6),
            Text(
                u.left == 0
                    ? '這個月用完了，${u.resetsOn.month} 月 ${u.resetsOn.day} 日重算'
                    : '這個月用了 ${u.used} 次、還剩 ${u.left} 次，${u.resetsOn.month} 月 ${u.resetsOn.day} 日重算',
                style: TextStyle(
                    fontSize: AppType.small,
                    fontWeight: AppFont.label,
                    color: u.left == 0 ? AppColors.bad : null)),
          ],
          const SizedBox(height: 8),
          Text('在「右上角 ⋯ → AI 營運長」把你自己的 Claude 或 ChatGPT 接上這家店，在那邊問就不算這裡的次數。',
              style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
        ]),
      ),
    );
  }
}

/// 關閉這家分店／重新打開（ops 0240）
class _BranchCard extends StatefulWidget {
  const _BranchCard({required this.s, required this.membership});
  final SubscriptionStatus s;
  final Membership membership;
  @override
  State<_BranchCard> createState() => _BranchCardState();
}

class _BranchCardState extends State<_BranchCard> {
  bool _busy = false;

  Future<void> _reopen() async {
    final state = AppScope.of(context);
    setState(() => _busy = true);
    try {
      await state.repo.reopenBranch(widget.membership.storeId);
      await state.loadSubscription();
      if (mounted) showMessage(context, '已經重新打開，之後付款照算這一家。');
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _close() async {
    final state = AppScope.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => _CloseDialog(membership: widget.membership, storeCount: 1, branch: true),
    );
    await state.loadSubscription();
    if (ok == true && mounted) showMessage(context, '這家分店已經關閉，之後付款不算這一家。');
  }

  @override
  Widget build(BuildContext context) {
    final closed = widget.s.branchClosed;
    final name = widget.membership.storeName;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(closed ? '重新打開這家分店' : '關閉這家分店',
              style: const TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading)),
          const SizedBox(height: 8),
          Text(
              closed
                  ? '「$name」已經關閉，現在只能看、匯出，付款不算這一家。重新打開之後照常使用，每月多 \$${widget.s.priceExtra ?? planExtraMonthly}。'
                  : '只關「$name」，其他店照常。關了之後這家只能看、匯出，${posStoreOf(context) ? '點單、掃碼點餐' : '線上訂位'}停止，之後付款每月少 \$${widget.s.priceExtra ?? planExtraMonthly}；資料留著，之後可以重新打開。',
              style: TextStyle(color: AppColors.muted, height: 1.5)),
          const SizedBox(height: 12),
          if (closed)
            FilledButton(
              key: const Key('branch-reopen'),
              onPressed: _busy ? null : _reopen,
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              child: _busy
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('重新打開'),
            )
          else
            OutlinedButton(
              key: const Key('branch-close'),
              onPressed: _busy ? null : _close,
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              child: const Text('關閉這家分店…'),
            ),
        ]),
      ),
    );
  }
}

/// 刪除店家／恢復（ops 0190，#13；只有老闆進得來這一頁）
class _CloseCard extends StatefulWidget {
  const _CloseCard({required this.s, required this.membership});
  final SubscriptionStatus s;
  final Membership membership;
  @override
  State<_CloseCard> createState() => _CloseCardState();
}

class _CloseCardState extends State<_CloseCard> {
  bool _busy = false;
  bool _downloading = false;

  Timer? _deadline;

  @override
  void initState() {
    super.initState();
    _scheduleDeadline();
  }

  @override
  void didUpdateWidget(_CloseCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.s.deleteAfter != oldWidget.s.deleteAfter || widget.s.closing != oldWidget.s.closing) {
      _scheduleDeadline();
    }
  }

  @override
  void dispose() {
    _deadline?.cancel();
    super.dispose();
  }

  // 0316：停在畫面上也要在保留到期時更新。Web 的單次計時不可超過 2^31 毫秒。
  void _scheduleDeadline() {
    _deadline?.cancel();
    final until = widget.s.deleteAfter;
    if (!widget.s.closing || until == null) return;
    final remaining = until.difference(DateTime.now());
    if (remaining <= Duration.zero) return;
    const week = Duration(days: 7);
    _deadline = Timer(remaining > week ? week : remaining, () {
      if (!mounted) return;
      if (DateTime.now().isBefore(until)) {
        _scheduleDeadline();
        return;
      }
      setState(() {});
      unawaited(AppScope.of(context).loadSubscription());
    });
  }

  /// 刪除前下載全部出勤紀錄（ops 0293，收費前第 4 批 A4：打卡紀錄依勞基法要保存 5 年，刪了平台就沒有了）
  Future<void> _downloadAttendance() async {
    final m = widget.membership;
    setState(() => _downloading = true);
    try {
      final now = taipeiNow(), from = DateTime(2000), to = DateTime(now.year, now.month, now.day);
      final rows = await AppScope.of(context).repo.attendanceExport(m.storeId, from, to);
      final first = rows.isEmpty ? to : rows.first.businessDate;
      final name = attendanceCsvName(m.storeName, first, to);
      final r = await pl.saveFile(attendanceCsvBytes(rows), name, csvMime);
      if (mounted && r == 'downloaded') {
        showMessage(context, rows.isEmpty ? '已下載 $name（這家店沒有打卡紀錄）' : '已下載 $name，共 ${rows.length} 筆打卡');
      }
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  Future<void> _undo() async {
    final state = AppScope.of(context);
    setState(() => _busy = true);
    try {
      final storeId = widget.membership.storeId;
      final latest = await state.repo.subscriptionStatus(storeId);
      if (!mounted || widget.membership.storeId != storeId) return;
      if (!latest.canRestore()) {
        await state.loadSubscription();
        return;
      }
      await state.repo.undoCloseOrg(storeId);
      await state.loadSubscription();
      if (mounted) showMessage(context, '已經恢復，照原本的方式繼續用。');
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _close() async {
    final state = AppScope.of(context);
    final until = await showDialog<DateTime>(
      context: context,
      builder: (_) => _CloseDialog(membership: widget.membership, storeCount: widget.s.storeCount),
    );
    // 不管對話框怎麼關的都重讀一次狀態（送出中不能關，但重讀不吃虧；Codex P2）
    await state.loadSubscription();
    if (until != null && mounted) showMessage(context, '已經申請刪除。${dateText(until)}以前都可以回來這裡恢復。');
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.s;
    final modes = _accountModes(context);
    final canRestore = s.canRestore();
    final title = canRestore ? '恢復這家店' : '刪除店家';
    final body = s.closing && !canRestore
        ? null
        : s.closing
        ? '${s.deleteAfter == null ? '保留期限到以前' : '${dateText(s.deleteAfter!)}以前'}都可以恢復，'
            '恢復後回到申請前的狀態（試用照原本的到期日算）。刪除前 14 天、3 天會寄信提醒老闆。'
        // 跟確認視窗同一個說法（第四份報告 Q29：這裡寫「帳號底下的店」、視窗寫「示範酒吧會一起刪除」，對不起來）
        : '刪除${s.storeCount > 1 ? '這個帳號底下全部 ${s.storeCount} 家店（含分店）' : '「${widget.membership.storeName}」'}和所有資料（營收、進貨、班表、薪資、${[if (modes.booking) '訂位', if (modes.pos) '點單'].join('、')}…）。'
            '按下去之後馬上變成只能看、${[if (modes.booking) '線上訂位', if (modes.pos) '點單、掃碼點餐'].join('、')}停止；資料保留 90 天，這段期間可以匯出、也可以恢復，之後就刪掉、救不回來。';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title, style: const TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading)),
          const SizedBox(height: 8),
          if (body != null) ...[
            Text(body, style: TextStyle(color: AppColors.muted, height: 1.5)),
            const SizedBox(height: 12),
          ],
          if (s.closing) ...[
            if (canRestore)
              FilledButton(
                key: const Key('close-restore'),
                onPressed: _busy ? null : _undo,
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                child: _busy
                    ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Text('恢復，繼續使用'),
              )
            else
              // 不能恢復（CR-AI-38）：過了保留期限，或有分店他不是老闆；不給一定會失敗的按鈕
              Text(
                  s.deleteAfter != null && !DateTime.now().isBefore(s.deleteAfter!)
                      ? '保留期限已經結束，不能恢復了。'
                      : '有分店你不是老闆，要每一家店都是老闆的人才能恢復。',
                  key: const Key('close-restore-none'),
                  style: TextStyle(color: AppColors.warn, height: 1.5)),
            const SizedBox(height: 20),
            const Divider(height: 1),
            const SizedBox(height: 16),
            const Text('刪除前先把資料帶走', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Text(
                '打卡紀錄依勞基法要保存 5 年，刪除之後掌燈這邊就沒有了，請先下載存好。'
                '${s.storeCount > 1 ? '有分店的話，切到每一家店各下載一次。' : ''}其他資料在右上角 ⋯ →「匯出資料」。',
                style: TextStyle(color: AppColors.muted, height: 1.5, fontSize: AppType.small)),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              key: const Key('close-download-attendance'),
              onPressed: _downloading ? null : _downloadAttendance,
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              icon: _downloading
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.download, size: 20),
              label: Text('下載全部出勤紀錄（${widget.membership.storeName}）'),
            ),
          ] else
            OutlinedButton(
              onPressed: _busy ? null : _close,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
                foregroundColor: AppColors.bad,
                side: BorderSide(color: AppColors.bad.withValues(alpha: 0.6)),
              ),
              child: const Text('刪除店家…'),
            ),
        ]),
      ),
    );
  }
}

/// 整個帳號（老闆的每一家店，含分店）：有沒有用點單的、有沒有在收線上訂位的。到期、刪除店家是整個帳號一起的，
/// 早餐店和餐酒館在同一個帳號時兩種都要寫出來
({bool pos, bool booking}) _accountModes(BuildContext context) {
  final state = AppScope.of(context);
  return state.orderModesOf(state.memberships.where((m) => m.role == Role.owner));
}

/// 關店、刪除之後客人那邊會停什麼：點單的店（早餐店、飲料店）是掃碼點餐，其他是線上訂位；[branch] 只看這一家
String _stopText(BuildContext context, {required bool branch}) {
  final here = posStoreOf(context);
  final m = branch ? (pos: here, booking: !here) : _accountModes(context);
  if (!m.booking) return '馬上變成只能看，點單和客人掃碼點餐都停止';
  return '馬上變成只能看，${m.pos ? '線上訂位、點單和客人掃碼點餐都停止' : '線上訂位停止'}（已經訂好的不會自動取消）';
}

/// 確認刪除：一定要打完整的店名（打錯、沒打都按不下去），錯誤寫在對話框裡（提示條會被遮罩蓋住）
class _CloseDialog extends StatefulWidget {
  const _CloseDialog({required this.membership, required this.storeCount, this.branch = false});
  final Membership membership;
  final int storeCount;

  /// true＝只關閉這家分店（ops 0240），成功回 true
  final bool branch;
  @override
  State<_CloseDialog> createState() => _CloseDialogState();
}

class _CloseDialogState extends State<_CloseDialog> {
  final _name = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  bool get _match => _name.text.trim() == widget.membership.storeName;

  Future<void> _submit() async {
    if (!_match || _busy) return;
    final nav = Navigator.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final repo = AppScope.of(context).repo;
      if (widget.branch) {
        await repo.closeBranch(widget.membership.storeId, _name.text.trim());
        if (mounted) nav.pop(true);
        return;
      }
      final until = await repo.closeOrg(widget.membership.storeId, _name.text.trim());
      // 只關這個對話框：它已經不在了就不要 pop（會把下面那一頁關掉）
      if (mounted) nav.pop(until);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = friendlyError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final name = widget.membership.storeName;
    final paid = (paidDaysLeft(AppScope.of(context).sub) ?? -1) >= 0; // 付到的那天還沒到（條款第 4、6 條）
    // 送出中不能按旁邊、返回關掉（關掉了就不知道刪成功沒有；Codex P2）
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
      title: Text(widget.branch ? '關閉這家分店' : '刪除店家'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(widget.branch
                  ? '只關閉「$name」，其他店照常：'
                  : widget.storeCount > 1 ? '這個帳號底下全部 ${widget.storeCount} 家店（含分店）會一起刪除：' : '「$name」會刪除：',
              style: const TextStyle(height: 1.6)),
          const SizedBox(height: 4),
          for (final t in widget.branch
              ? [
                  _stopText(context, branch: true),
                  paid ? '之後付款不算這一家；已經付的不退，付到的那天以前重新打開，不用再付' : '之後付款不算這一家',
                  '資料留著，之後可以在這裡重新打開',
                ]
              : [
                  _stopText(context, branch: false),
                  if (paid) '已付的費用不退',
                  '資料保留 90 天，可以匯出、也可以回來恢復',
                  '刪除前 14 天、3 天會寄信提醒；記得先下載出勤紀錄（依法要保存 5 年）',
                  '90 天後全部刪掉，救不回來',
                ])
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('・', style: TextStyle(height: 1.6)),
                Expanded(child: Text(t, style: const TextStyle(height: 1.6))),
              ]),
            ),
          const SizedBox(height: 16),
          TextField(
            controller: _name,
            enabled: !_busy,
            onChanged: (_) => setState(() => _error = null),
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(
              labelText: '輸入店名「$name」確認',
              errorText: _error,
              errorMaxLines: 4,
            ),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: Text(widget.branch ? '不關了' : '不刪了')),
        FilledButton(
          onPressed: _match && !_busy ? _submit : null,
          style: FilledButton.styleFrom(backgroundColor: AppColors.bad),
          child: _busy
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : Text(widget.branch ? '關閉' : '刪除'),
        ),
      ],
      ),
    );
  }
}
