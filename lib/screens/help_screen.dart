import 'package:flutter/material.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/assistant.dart';
import '../data/help_topics.dart';
import '../data/subscription.dart' show supportEmail, supportMailto, termsLinks, termsUrl;
import '../services/app_update.dart' show runningBuild;
import '../services/open_external.dart';
import '../data/models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'start_actions.dart';
import 'store_doc_ask_screen.dart';

/// 說明（公版，試用報告 2026-12-02：找不到說明）：最上面搜尋；常做的事各一段三步驟（修改清單 #41），
/// 下面是常見問題。搜尋不到就帶著原本的字去問小掌櫃（操作驗收 2026-12-22）。
class HelpScreen extends StatefulWidget {
  const HelpScreen({super.key, required this.membership});
  final Membership membership;

  @override
  State<HelpScreen> createState() => _HelpScreenState();
}

class _HelpScreenState extends State<HelpScreen> {
  final _q = TextEditingController();

  bool get _canWish =>
      widget.membership.role == Role.owner ||
      widget.membership.role == Role.manager;

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = _q.text.trim();
    // 早餐店、飲料店看點單的說明，不列訂位的；訂位的店反過來（老闆 2026-12-22）
    final pos = AppScope.of(context).isPosMode(widget.membership.storeId);
    final community = AppScope.of(context).community.available; // 看得到商圈的人才列商圈的說明
    final guides = searchGuides(q, pos: pos, community: community);
    final faq = searchFaq(q, pos: pos, community: community);
    final guideList = <Widget>[
      if (guides.isNotEmpty) ...[
        const _Heading('跟著做'),
        for (final g in guides) _GuideCard(guide: g, open: q.isNotEmpty, membership: widget.membership),
        const SizedBox(height: 12),
      ],
    ];
    final faqList = <Widget>[
      if (faq.isNotEmpty) ...[
        const _Heading('常見問題'),
        for (final (question, answer) in faq) _FaqCard(question: question, answer: answer, open: q.isNotEmpty),
        const SizedBox(height: 12),
      ],
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('說明')),
      body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            TextField(
              controller: _q,
              onChanged: (_) => setState(() {}),
              textInputAction: TextInputAction.search,
              textAlignVertical: TextAlignVertical.center,
              decoration: InputDecoration(
                hintText: pos ? '搜尋：點單、折扣、進貨、薪資…' : '搜尋：訂位、進貨、排班、薪資…',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: q.isEmpty
                    ? null
                    : IconButton(
                        tooltip: '清除',
                        icon: const Icon(Icons.close),
                        onPressed: () => setState(_q.clear),
                      ),
              ),
            ),
            const SizedBox(height: 16),
            ...helpFaqFirst(q, pos: pos, community: community) ? [...faqList, ...guideList] : [...guideList, ...faqList],
            if (guides.isEmpty && faq.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(
                      canUseAssistant(widget.membership)
                          ? '說明裡找不到「$q」。換個說法，或直接問小燈。'
                          : '找不到「$q」。換個說法試試，或寫信問我們（$supportEmail）。',
                      style: TextStyle(
                          color: AppColors.muted,
                          fontSize: AppType.body,
                          height: 1.5)),
                  if (canUseAssistant(widget.membership)) ...[
                    const SizedBox(height: 12),
                    FilledButton.tonalIcon(
                      key: const Key('help-ask'),
                      onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => StoreDocAskScreen(
                              membership: widget.membership, assistant: true, screen: '說明', draft: q))),
                      icon: const Icon(Icons.forum_outlined),
                      label: const Text('問小燈'),
                    ),
                  ],
                ]),
              ),
            const SizedBox(height: 16),
            SectionCard(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text('還有問題、想要新功能',
                        style: TextStyle(
                            fontSize: AppType.title,
                            fontWeight: FontWeight.w600)),
                    const SizedBox(height: 6),
                    Text(
                      _canWish
                          ? '寫信到 $supportEmail，我們看到會回覆你。'
                          : '請跟老闆或店長說，他們可以寫信告訴我們。',
                      style: TextStyle(
                          color: AppColors.muted,
                          fontSize: AppType.body,
                          height: 1.5),
                    ),
                    if (_canWish) ...[
                      const SizedBox(height: 12),
                      FilledButton.tonalIcon(
                        // 許願單拿掉了（老闆 2026-12-15）：改成寫信
                        onPressed: () => openExternal(supportMailto(widget.membership.storeName, topic: '問題、想要的功能')),
                        icon: const Icon(Icons.mail_outline),
                        label: const Text('寫信給我們'),
                      ),
                    ],
                    // 服務條款、隱私權政策（實測 1210 #27：員工看不到方案頁，App 裡找不到條款）
                    if (AppConfig.selfSignup) ...[
                      const SizedBox(height: 12),
                      Wrap(alignment: WrapAlignment.center, spacing: 4, children: [
                        for (final (title, url) in termsLinks)
                          TextButton(
                              key: Key('help-terms-$url'),
                              onPressed: () => openExternal(termsUrl(url)),
                              child: Text(title)),
                      ]),
                    ],
                  ]),
            ),
            // 現在跑的是哪一版（驗收報告 GPT63C 04：版本檔寫的是最新版，手機實際開的可能還是上一版）
            if (runningBuild() case final v?)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  v == 'stale' ? '目前開的是上一版，新版已經下載好，下次打開就會換' : '目前版本 $v',
                  key: const Key('help-build'),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.muted, fontSize: AppType.caption),
                ),
              ),
          ]),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(text,
            style: TextStyle(
                color: AppColors.muted,
                fontSize: AppType.small,
                fontWeight: FontWeight.w600)),
      );
}

/// 可以點開的卡片（ExpansionTile 畫在自己的 Material 上，點按效果才不會被卡片的底色蓋掉）
class _Expandable extends StatelessWidget {
  const _Expandable(
      {required this.title,
      this.subtitle,
      required this.open,
      required this.children});
  final String title;
  final String? subtitle;
  final bool open;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: SectionCard(
          padding: EdgeInsets.zero,
          child: Material(
            type: MaterialType.transparency,
            child: Theme(
              data:
                  Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                // 搜尋時找到的直接打開；換了搜尋字重新建，才會照新的開合
                key: ValueKey('$title|$open'),
                initiallyExpanded: open,
                tilePadding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
                childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                expandedCrossAxisAlignment: CrossAxisAlignment.start,
                title: Text(title,
                    style: const TextStyle(
                        fontSize: AppType.body, fontWeight: FontWeight.w600)),
                subtitle: subtitle == null
                    ? null
                    : Text(subtitle!,
                        style: TextStyle(
                            color: AppColors.muted,
                            fontSize: AppType.small,
                            height: 1.4)),
                children: children,
              ),
            ),
          ),
        ),
      );
}

/// 三步驟：圓圈數字一路往下連，每一步一句標題、一段怎麼做
/// 說明卡片下面直接過去的按鈕（GPT63U #08）：照身分，看不到的分頁不給按鈕
/// 點單的店（[pos]）沒有訂位分頁，不給「開訂位」
List<StartAction> helpGuideActions(HelpGuide g, Membership m, {bool pos = false}) => [
      for (final id in g.actions)
        if (id == 'booking' && !pos)
          const StartAction('booking', Icons.event_seat_outlined, '開訂位', '', tab: '訂位')
        else if (id == 'pos' && pos)
          const StartAction('pos', Icons.receipt_long_outlined, '開點單', '', tab: '點單')
        else if (id == 'revenue' && m.canSeeRevenue)
          const StartAction('revenue', Icons.point_of_sale_outlined, '開營收', '', tab: '營收')
        else if (id == 'purchases' && !m.isPartTime)
          const StartAction('purchases', Icons.receipt_long_outlined, '開進貨與庫存', '', tab: '進貨')
        else if (id == 'stock')
          const StartAction('stock', Icons.inventory_2_outlined, '開庫存', '', tab: '庫存'),
    ];

class _GuideCard extends StatelessWidget {
  const _GuideCard({required this.guide, required this.open, required this.membership});
  final HelpGuide guide;
  final bool open;
  final Membership membership;
  @override
  Widget build(BuildContext context) {
    final acts = helpGuideActions(guide, membership, pos: AppScope.of(context).isPosMode(membership.storeId));
    return _Expandable(
        title: guide.title,
        subtitle: guide.summary,
        open: open,
        children: [
          for (final (i, (title, body)) in guide.steps.indexed)
            IntrinsicHeight(
              child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      width: 32,
                      child: Column(children: [
                        Container(
                          width: 28,
                          height: 28,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                              color: AppColors.primary.withValues(alpha: 0.16),
                              shape: BoxShape.circle),
                          child: Text('${i + 1}',
                              style: TextStyle(
                                  color: AppColors.primary,
                                  fontWeight: FontWeight.w700,
                                  fontSize: AppType.small)),
                        ),
                        if (i < guide.steps.length - 1)
                          Expanded(
                              child: Container(
                                  width: 2,
                                  margin:
                                      const EdgeInsets.symmetric(vertical: 4),
                                  color: AppColors.line)),
                      ]),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(
                            top: 3,
                            bottom: i < guide.steps.length - 1 ? 16 : 0),
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(title,
                                  style: const TextStyle(
                                      fontSize: AppType.body,
                                      fontWeight: FontWeight.w600)),
                              const SizedBox(height: 4),
                              Text(body,
                                  style: TextStyle(
                                      color: AppColors.muted,
                                      fontSize: AppType.body,
                                      height: 1.6)),
                            ]),
                      ),
                    ),
                  ]),
            ),
          if (acts.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 12, left: 44),
              child: Wrap(spacing: 8, runSpacing: 8, children: [
                for (final a in acts)
                  OutlinedButton.icon(
                      key: Key('help-open-${a.id}'),
                      onPressed: () => openStartAction(context, membership, a),
                      icon: Icon(a.icon, size: 18),
                      label: Text(a.title)),
              ]),
            ),
        ],
      );
  }
}

class _FaqCard extends StatelessWidget {
  const _FaqCard(
      {required this.question, required this.answer, required this.open});
  final String question;
  final String answer;
  final bool open;
  @override
  Widget build(BuildContext context) => _Expandable(
        title: question,
        open: open,
        children: [
          Text(answer,
              style: TextStyle(
                  color: AppColors.muted, fontSize: AppType.body, height: 1.6))
        ],
      );
}
