import 'package:flutter/material.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/line_notify_events.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../data/store_line.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/line_bind_dialog.dart';
import '../widgets/read_only.dart';
import 'line_notify_events_screen.dart';
import 'store_line_screen.dart';
import '../widgets/settings_path.dart';

/// LINE（老闆 2026-12-12「LINE 設定改成一頁照步驟走」）：原本分在 ⋯ → LINE 官方帳號、交接頁的 LINE 卡、
/// 設定 → LINE 群組通知三個地方，名字也重複。這一頁照順序：
///   公版：1 接上自己的 LINE 官方帳號 → 2 綁定店裡的群組 → 3 發到群組（開關）→ 4 要發哪些通知；
///   兩家店：1 綁定群組 → 2 發到群組（重要交接）。最下面是自己的私訊助理（老闆、店長）。
/// 程式從交接頁搬過來（handover_screen.dart 原本的 _lineSwitch／_lineBody），行為不變。
class LineHubScreen extends StatefulWidget {
  const LineHubScreen({super.key, required this.membership});
  final Membership membership;
  @override
  State<LineHubScreen> createState() => _LineHubScreenState();
}

class _LineHubScreenState extends State<LineHubScreen> {
  Repository get _repo => AppScope.of(context).repo;
  String get _store => widget.membership.storeId;

  /// 交接頁那邊回來時自己會重讀；這一頁不用
  void _refreshHandoverLine() {}

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_lineOn == null && !_lineLoading) {
      _lineLoading = true;
      _repo.lineOwnerLinks().then((v) {
        if (mounted) setState(() => _lineLinks = v);
      }).catchError((_) {});
      if (_isOwner) {
        _repo.lineGroupBound(_store).then((v) {
          if (mounted) setState(() => _lineGroupBound = v);
          _refreshHandoverLine();
        }).catchError((_) {});
        _repo.lineNotifyEnabled(_store).then((v) {
          if (mounted) setState(() => _lineOn = v);
        }).catchError((_) {
          if (mounted) setState(() => _lineOn = true);
        });
        if (AppConfig.selfSignup) {
          _repo.lineNotifyEvents(_store).then((v) {
            if (mounted) setState(() => _lineEvents = v);
          }).catchError((_) {});
          _loadGroupMoney();
          _loadLineStatus();
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: settingsTitle('LINE')),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
          InfoLine(
            icon: Icons.info_outline,
            text: _isOwner ? 'LINE 群組通知' : '綁定之後可以私訊機器人問店裡的事',
            detail: AppConfig.selfSignup
                ? '通知由店家官方帳號發送。免費額度有限，訊息按群組人數計算。'
                : '只有勾「重要」的交接會發到群組。',
          ),
          const SizedBox(height: 8),
          SectionCard(child: Material(type: MaterialType.transparency, child: _lineBody())),
        ]),
      );

  // 0079：老闆可以關掉這家店的 LINE 群組通知（只有老闆看得到這個開關）
  bool get _isOwner => widget.membership.role == Role.owner;
  bool? _lineOn;
  bool _lineLoading = false;
  int? _lineLinks; // 0081：我綁了 LINE 私訊沒
  bool? _lineGroupBound; // 0156：這家店綁了 LINE 群組沒（只有老闆）
  Set<String>? _lineEvents; // 0162：哪些通知發到 LINE 群組（公版、只有老闆）
  LineGroupMoney? _groupMoney; // ops 0383：群組裡問不問得到營業額、進貨（公版、只有老闆；還沒讀到是 null）
  bool _groupMoneySaving = false; // 存好之前再按不算：連按兩下，後面那次先存到的話會跟畫面相反
  int _groupMoneySeq = 0; // 存之前、存的時候開始的讀取，慢回來就不算
  StoreLineStatus? _lineStatus; // 0160：公版的店接上自己的 LINE 官方帳號沒（只有老闆）

  /// 公版的群組要透過店家自己的官方帳號綁（平台沒有公用的機器人）；隱城／小城外用店裡的機器人
  bool get _lineNeedsOwnAccount => AppConfig.selfSignup && _lineStatus?.connected != true;

  void _loadLineStatus() {
    if (!AppConfig.selfSignup || !_isOwner) return;
    _repo.storeLineStatus(_store).then((v) {
      if (mounted) setState(() => _lineStatus = v);
    }).catchError((_) {});
  }

  /// 讀不到就不顯示開關，也不寫營業額問不問得到（不能看起來是關著的）
  Future<void> _loadGroupMoney() async {
    final seq = ++_groupMoneySeq;
    LineGroupMoney? now;
    try {
      now = await _repo.lineGroupMoney(_store);
    } catch (_) {}
    if (mounted && seq == _groupMoneySeq) setState(() => _groupMoney = now);
  }

  Future<void> _saveGroupMoney(bool on) async {
    if (_groupMoneySaving) return;
    _groupMoneySaving = true;
    _groupMoneySeq++;
    final version = _groupMoney!.version;
    setState(() => _groupMoney = (on: on, version: version));
    try {
      final saved = await _repo.saveLineGroupMoney(_store, on, version: version);
      if (!mounted) return;
      _groupMoneySeq++;
      setState(() => _groupMoney = saved);
      showMessage(context, on ? '已打開，群組裡問得到營業額、進貨' : '已關掉，營業額、進貨只回答私訊');
    } catch (e) {
      // 沒存成（別台剛改過），或存好了、只是沒收到回應：畫面照資料庫現在的樣子
      await _loadGroupMoney();
      if (mounted) showMessage(context, e is StaleWrite ? '${e.message}，請再按一次' : friendlyError(e), error: true);
    } finally {
      _groupMoneySaving = false;
    }
  }

  /// LINE 卡片的一列：名稱（右邊放按鈕）＋一整行說明（第四批驗收 2026-12-03：說明被按鈕擠成三行）
  Widget _lineItem(String title, String desc, Widget? action) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w600))),
            if (action != null) action,
          ]),
          Text(desc, style: TextStyle(fontSize: AppType.small, color: AppColors.muted, height: 1.5)),
        ]),
      );

  // 0156：產生群組綁定代碼（只有老闆）。群組裡要打「綁定 店名 代碼」才綁得上
  Future<void> _lineBindCode() async {
    LineBindCode? first;
    try {
      first = await _repo.createLineGroupBindCode(_store);
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
      return;
    }
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (c) => LineBindDialog(
        storeName: widget.membership.storeName,
        first: first!,
        regenerate: () => _repo.createLineGroupBindCode(_store),
        botLabel: AppConfig.selfSignup
            ? '你的 LINE 官方帳號${_lineStatus?.botName == null ? '' : '「${_lineStatus!.botName}」'}'
            : null,
      ),
    );
    _repo.lineGroupBound(_store).then((v) {
      if (mounted) setState(() => _lineGroupBound = v);
      _refreshHandoverLine();
    }).catchError((_) {});
  }

  Future<void> _linkLine() async {
    final ctrl = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('綁定我的 LINE 私訊'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('1. 在 LINE 私訊店裡的機器人，打「綁定」\n2. 把它回的 6 位數代碼填在這裡（10 分鐘內）',
              style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.6)),
          const SizedBox(height: 12),
          TextField(
            controller: ctrl,
            autofocus: true,
            keyboardType: TextInputType.number,
            maxLength: 6,
            decoration: const InputDecoration(labelText: '代碼', counterText: '', border: OutlineInputBorder()),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(c, ctrl.text), child: const Text('綁定')),
        ],
      ),
    );
    if (code == null || code.trim().isEmpty) return;
    try {
      await _repo.linkLineOwner(code);
      if (mounted) {
        setState(() => _lineLinks = 1);
        showMessage(context, '綁定好了！之後私訊機器人不用 @ 就能問');
      }
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  Future<void> _unlinkLine() async {
    try {
      await _repo.unlinkLineOwner();
      if (mounted) {
        setState(() => _lineLinks = 0);
        showMessage(context, '已解除，私訊機器人不會再回答');
      }
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    }
  }

  Widget _lineBody() {
    // 還沒綁群組：什麼都不會發，開關不亮、不能切（公版試用報告 2026-12-02 B：開關亮著卻沒有群組）。
    // 開關原本的設定不動，綁好群組就照原本的
    final unbound = _lineGroupBound == false;
    final on = !unbound && (_lineOn ?? true);
    return Column(mainAxisSize: MainAxisSize.min, children: [
          if (_isOwner) ...[
            // 順序照設定的順序：官方帳號（公版）→ 群組 → 通知開關（第四批驗收 2026-12-03：寫「先接官方帳號」卻排在最下面）
            if (AppConfig.selfSignup)
              _lineItem(
                '1. 接上你的 LINE 官方帳號',
                _lineStatus == null
                    ? '讀取中…'
                    : _lineStatus!.connected
                        ? '已接上「${_lineStatus!.botName ?? _lineStatus!.basicId ?? 'LINE 官方帳號'}」，通知從這個帳號發出'
                        : '尚未連接。群組通知按人數扣除訊息額度。',
                TextButton(
                  onPressed: () async {
                    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => StoreLineScreen(membership: widget.membership)));
                    _loadLineStatus();
                    _repo.lineGroupBound(_store).then((v) {
                      if (mounted) setState(() => _lineGroupBound = v);
                      _refreshHandoverLine();
                    }).catchError((_) {});
                  },
                  child: Text(_lineStatus?.connected == true ? '查看' : '設定'),
                ),
              ),
            // 0156：群組要用老闆產生的代碼才綁得上；公版要先接上官方帳號（群組裡才有機器人）
            _lineItem(
              '${AppConfig.selfSignup ? 2 : 1}. 綁定店裡的 LINE 群組',
              _lineGroupBound == null
                  ? '讀取中…'
                  : _lineGroupBound!
                      ? '已綁定。要換群組，先在原群組打「解除綁定」，再產生代碼'
                      : _lineNeedsOwnAccount
                          ? '先接上 LINE 官方帳號，才能綁群組'
                          : '還沒綁定。把${AppConfig.selfSignup ? '官方帳號' : '店裡的 LINE 機器人'}拉進群組，再產生代碼',
              TextButton(
                onPressed: _lineNeedsOwnAccount ? null : _lineBindCode,
                child: const Text('產生代碼'),
              ),
            ),
            // ops 0350：群組裡問得到什麼先講清楚（LINE 群組裡有誰 App 管不到）。兩家店照老闆的決定，全部可問
            if (AppConfig.selfSignup) ...[
              Padding(
                key: const Key('line-group-scope'),
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(lineGroupScopeText(money: _groupMoney?.on, pos: AppScope.of(context).isPosMode(_store)),
                    style: TextStyle(fontSize: AppType.small, color: AppColors.muted, height: 1.5)),
              ),
              // ops 0383（老闆 2026-12-28）：自己一個開關，不跟著正職看不看得到營收
              if (_groupMoney case final money?)
                ReadOnlyGate(
                  label: '群組裡可以問營業額、進貨',
                  child: SwitchListTile(
                    key: const Key('line-group-money'),
                    contentPadding: EdgeInsets.zero,
                    value: money.on,
                    onChanged: _saveGroupMoney,
                    title: const Text('群組裡可以問營業額、進貨', style: TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text(money.on ? '群組裡每個人都問得到，不分身分' : '關著。跟正職看不看得到營收無關',
                        style: TextStyle(fontSize: AppType.small, color: AppColors.muted)),
                  ),
                ),
            ],
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: on,
              onChanged: _lineOn == null || unbound
                  ? null
                  : (v) async {
                      setState(() => _lineOn = v);
                      try {
                        await _repo.saveLineNotifyEnabled(_store, v);
                        _refreshHandoverLine();
                        if (AppConfig.selfSignup) _loadGroupMoney(); // 同一列設定，版本跟著換
                        if (mounted) {
                          showMessage(
                              context,
                              AppConfig.selfSignup
                                  ? (v ? '已打開：勾選的通知會發到 LINE 群組' : '已關掉：通知只在 App 裡看')
                                  : (v ? '已打開：重要交接會發到 LINE 群組' : '已關掉：交接只在 App 裡看'));
                        }
                      } catch (e) {
                        if (mounted) {
                          setState(() => _lineOn = !v);
                          showMessage(context, friendlyError(e), error: true);
                        }
                      }
                    },
              title: Text('${AppConfig.selfSignup ? 3 : 2}. 發到 LINE 群組', style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(
                  unbound
                      ? '綁好上面的 LINE 群組才會發'
                      : on
                          ? (AppConfig.selfSignup ? '只發送已勾選的通知' : '勾「重要」的交接會發到這家店的 LINE 群組')
                          : (AppConfig.selfSignup ? '已關掉，通知只在 App 裡看' : '已關掉，交接只在 App 裡看'),
                  style: TextStyle(fontSize: AppType.small, color: AppColors.muted)),
            ),
            // 0162：公版的店自己選哪些通知發到群組（只有老闆；隱城／小城外這一份不顯示）
            if (AppConfig.selfSignup)
              _lineItem(
                '4. 要發哪些通知',
                _lineEvents == null ? '讀取中…' : lineNotifySummary(_lineEvents!),
                TextButton(
                  onPressed: () async {
                    await Navigator.of(context)
                        .push(MaterialPageRoute(builder: (_) => LineNotifyEventsScreen(membership: widget.membership)));
                    _repo.lineNotifyEvents(_store).then((v) {
                      if (mounted) setState(() => _lineEvents = v);
                    }).catchError((_) {});
                    _refreshHandoverLine(); // 重要交接有沒有勾，交接的說法跟著變（Codex P2）
                    _loadGroupMoney(); // 同一列設定，版本跟著換
                  },
                  child: const Text('選擇'),
                ),
              ),
            const Divider(height: 1),
          ],
          // 0081／0084：老闆、店長私訊 AI 助理（也能許願改 App）；公版沒有許願改 App（0161）
          _lineItem(
            '我的 LINE 私訊助理',
            AppConfig.selfSignup
                ? ((_lineLinks ?? 0) > 0 ? '已綁定，私訊機器人不用 @ 就能問店裡的事' : '綁定後可以私訊機器人問店裡的事')
                : ((_lineLinks ?? 0) > 0 ? '已綁定，私訊機器人不用 @ 就能問店裡的事、許願改 App' : '綁定後可以私訊機器人問店裡的事、在 LINE 許願改 App'),
            (_lineLinks ?? 0) > 0
                ? TextButton(onPressed: _unlinkLine, child: const Text('解除'))
                : TextButton(onPressed: _linkLine, child: const Text('綁定')),
          ),
        ]);
  }

}
