import 'package:flutter/material.dart';

import '../data/models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'platform_wishes_screen.dart';

/// 說明（公版，試用報告 2026-12-02：找不到說明）：常見問題，一題點開一個答案。
/// 客服管道還沒定（老闆 2026-12-03：方案、條款、客服之後再說），遇到問題先寫許願單。
class HelpScreen extends StatelessWidget {
  const HelpScreen({super.key, required this.membership});
  final Membership membership;

  bool get _canWish =>
      membership.role == Role.owner || membership.role == Role.manager;

  static const _faq = <(String, String)>[
    (
      '怎麼邀請同事？',
      '「⋯ → 成員管理 → 邀請成員」，填名字、選身分，按「產生邀請碼」，再按「複製邀請訊息」用 LINE 傳給他。'
          '他點訊息裡的連結、建立帳號就會加入。邀請碼 14 天內有效、只能用一次；忘了或過期，在「等待加入」的清單按「重發」。',
    ),
    (
      '成員、班表人員、員工資料的差別',
      '成員＝能登入這家店 App 的帳號（「⋯ → 成員管理」）。\n'
          '班表人員＝排班、打卡、薪資用的名單（「班表 → 班表人員」），不用 App 的兼職也可以放進來。'
          '店裡的平板用密碼打卡，不用帳號；要讓他用自己的手機看出勤、收薪資單，點他「連結手機帳號」。\n'
          '員工資料＝班表人員的電話、薪資、身分資料（班表分頁的「員工資料」按鈕），名單跟班表人員是同一份。',
    ),
    (
      '同事忘記密碼怎麼辦？',
      '老闆在「成員管理」點那個人 →「重設登入密碼」，把臨時密碼給他，他登入後會被要求設新密碼。'
          '自己忘記：在登入頁按「忘記密碼？」，用 Email 重設。',
    ),
    (
      '客人怎麼線上訂位？',
      '在「開店設定」建好訂位網址（「⋯ → 開店設定」），把網址放上 IG、Google 商家、LINE。'
          '客人訂好會出現在總覽的「今日訂位」，點進去看全部；自己新增的訂位、現場客也記在那裡。'
          '只想自己記訂位、不開放客人上網訂，一樣先設好，再到訂位設定暫停線上訂位就好。',
    ),
    (
      '營收、進貨記錯了怎麼辦？',
      '點那一天（那一筆）就能修改；營收也可以在修改畫面最下面刪除。刪掉就不能自己復原，刪之前會再問一次。',
    ),
    (
      '資料誰看得到？',
      '每家店的資料只有這家店的成員看得到，看得到哪些照身分：\n'
          '老闆：全部。\n'
          '店長：營收、進貨、成本率都看得到，可以標已付款、核准盤點、排班、邀請同事；看不到租金、人事和損益。\n'
          '正職：看得到營收和進貨成本率，可以登記營收、進貨、盤點；看不到租金、人事和損益。\n'
          '兼職：只看得到訂位、庫存、班表和交接。',
    ),
  ];

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('說明')),
        body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              for (final (q, a) in _faq)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: SectionCard(
                    padding: EdgeInsets.zero,
                    // ExpansionTile 畫在自己的 Material 上，點按效果才不會被卡片的底色蓋掉
                    child: Material(
                      type: MaterialType.transparency,
                      child: Theme(
                        data: Theme.of(context)
                            .copyWith(dividerColor: Colors.transparent),
                        child: ExpansionTile(
                          tilePadding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 2),
                          childrenPadding:
                              const EdgeInsets.fromLTRB(16, 0, 16, 16),
                          expandedCrossAxisAlignment: CrossAxisAlignment.start,
                          title: Text(q,
                              style: const TextStyle(
                                  fontSize: AppType.body,
                                  fontWeight: FontWeight.w600)),
                          children: [
                            Text(a,
                                style: TextStyle(
                                    color: AppColors.muted,
                                    fontSize: AppType.body,
                                    height: 1.6)),
                          ],
                        ),
                      ),
                    ),
                  ),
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
                            ? '寫在「許願單」，我們看到會回覆你；回覆會出現在許願單和小鈴鐺。'
                            : '請跟老闆或店長說，他們可以寫在「許願單」告訴我們。',
                        style: TextStyle(
                            color: AppColors.muted,
                            fontSize: AppType.body,
                            height: 1.5),
                      ),
                      if (_canWish) ...[
                        const SizedBox(height: 12),
                        FilledButton.tonalIcon(
                          onPressed: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                  builder: (_) => PlatformWishesScreen(
                                      membership: membership))),
                          icon: const Icon(Icons.lightbulb_outline),
                          label: const Text('寫許願單'),
                        ),
                      ],
                    ]),
              ),
            ]),
      );
}
