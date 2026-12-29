import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/data_changes.dart';
import '../config.dart';
import '../data/models.dart';
import '../data/store_features.dart';
import '../data/sales_tax.dart';
import '../data/pl_template.dart';
import '../data/repository.dart';
import '../theme.dart';
import '../services/clock.dart';
import '../widgets/common.dart';
import '../widgets/from_month.dart';
import '../widgets/number_field.dart';
import '../widgets/settings_path.dart';
import '../widgets/stale_dialog.dart';

/// 損益設定（ops 0169，只有公版、只有老闆）：
///   * 還沒有會計科目：選業態套一組常用科目（只放科目，不放金額）
///   * 會計科目：新增、改名、改大項、指定自動帶入、停用（不能刪，0142）
///   * 刷卡手續費率、損益表抬頭
///   * 每月固定支出：新增、改名稱／大項／科目、刪除（改金額到總覽，可以選從哪個月起，0090）
///
/// [fixedCosts]＝「每月固定支出」頁（掌櫃收費前該做：操作便利性 2，只在公版）：房租、勞健保（公司負擔自動算，ops 0287）、
/// 水電網路這些一次列在一頁；新手待辦、總覽「損益還不完整」那行點了到這裡。跟損益設定共用同一套每月固定支出。
class PlSettingsScreen extends StatefulWidget {
  const PlSettingsScreen({super.key, required this.membership, this.fixedCosts = false, this.month});
  final Membership membership;
  /// 只顯示每月固定支出（房租、勞健保、水電網路…）
  final bool fixedCosts;
  /// 房租、勞健保算哪個月（沒給＝這個月）
  final DateTime? month;
  @override
  State<PlSettingsScreen> createState() => _PlSettingsScreenState();
}

class _PlSettingsScreenState extends State<PlSettingsScreen> {
  bool _started = false;
  bool _loaded = false;
  String? _loadError;
  bool _busy = false;

  List<PlAccount> _accounts = const [];
  List<PlTemplate> _templates = const [];
  String? _templateError;
  double _rate = 0.02;
  String? _title;
  List<RecurringExpenseItem> _recurring = const [];
  SalesTaxMode? _tax; // ops 0195
  bool _taxSaving = false;

  // 每月固定支出頁（fixedCosts）
  EmployerInsMonth? _ins;
  bool _insSaving = false;
  double? _rent; // 這個月的房租（這個月沒填就沿用最近填的）
  DateTime? _rentFrom; // 沿用的是哪個月填的（這個月自己填的＝null）
  List<String> _manualIns = const [];

  final _rateCtl = TextEditingController();
  final _titleCtl = TextEditingController();
  String? _basicError;

  Repository get _repo => AppScope.of(context).repo;
  String get _store => widget.membership.storeId;
  DateTime get _month => widget.month ?? bizMonth();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _load();
    }
  }

  /// 底部面板關閉的動畫還在用輸入框，等動畫跑完才釋放（馬上 dispose 會丟「used after being disposed」）
  void _disposeLater(List<TextEditingController> cs) {
    Future<void>.delayed(const Duration(milliseconds: 600), () {
      for (final c in cs) {
        c.dispose();
      }
    });
  }

  @override
  void dispose() {
    _rateCtl.dispose();
    _titleCtl.dispose();
    super.dispose();
  }

  int _loads = 0;

  Future<void> _load() async {
    final load = ++_loads; // 只認最後一次讀的：先送的晚回來，不能蓋掉已經在改的（GPT 複查 SP30）
    try {
      final r = await Future.wait<Object?>([
        _repo.plAccounts(_store),
        _repo.cardFeeRate(_store),
        _repo.plTitle(_store),
        _repo.recurringExpenseItems(_store),
      ]);
      final tax = await _repo.salesTaxMode(_store);
      if (widget.fixedCosts) await _loadFixed(r[3] as List<RecurringExpenseItem>, load);
      final accounts = (r[0] as List<PlAccount>).toList()
        ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
      var templates = _templates;
      String? tErr;
      if (accounts.isEmpty && templates.isEmpty) {
        try {
          templates = await _repo.plTemplates();
        } catch (e) {
          tErr = friendlyError(e);
        }
      }
      if (!mounted || load != _loads) return;
      setState(() {
        _accounts = accounts;
        _rate = r[1] as double;
        _title = r[2] as String?;
        _recurring = r[3] as List<RecurringExpenseItem>;
        _tax = tax;
        _templates = templates;
        _templateError = tErr;
        _rateCtl.text = _pct(_rate);
        _titleCtl.text = _title ?? '';
        _loaded = true;
        _loadError = null;
      });
    } catch (e) {
      if (!mounted || load != _loads) return;
      setState(() => _loadError = friendlyError(e));
    }
  }

  /// 每月固定支出頁另外要讀的：這個月房租、勞健保公司負擔、其他支出裡自己記的勞健保（讀不到就不顯示那一塊，不擋整頁）
  Future<void> _loadFixed(List<RecurringExpenseItem> recurring, int load) async {
    final m = _month;
    final r = await Future.wait<Object?>([
      _repo.fixedCosts(_store, m).then<FixedCosts?>((v) => v, onError: (_) => null),
      _repo.latestRent(_store, m).then<(double, DateTime)?>((v) => v, onError: (_) => null),
      AppConfig.selfSignup
          ? _repo.employerInsMonth(_store, m).then<EmployerInsMonth?>((v) => v, onError: (_) => null)
          : Future<EmployerInsMonth?>.value(null),
      _repo.expenseItems(_store, m).then<List<ExpenseItem>>((v) => v, onError: (_) => const <ExpenseItem>[]),
    ]);
    if (load != _loads) return;
    final fc = r[0] as FixedCosts?;
    final latest = r[1] as (double, DateTime)?;
    _rent = fc?.rent ?? latest?.$1;
    _rentFrom = fc?.rent != null || latest == null ? null : latest.$2;
    _ins = r[2] as EmployerInsMonth?;
    _manualIns = manualInsuranceNames(r[3] as List<ExpenseItem>, recurring, m);
  }

  /// 費率顯示：百分比最多兩位小數、去掉尾端的 0（同總覽）
  static String _pct(double rate) {
    var s = (rate * 100).toStringAsFixed(2);
    if (s.contains('.')) {
      s = s.replaceAll(RegExp(r'0+$'), '').replaceAll(RegExp(r'\.$'), '');
    }
    return s;
  }

  PlAccount? _accountOf(String? id) =>
      id == null ? null : _accounts.where((a) => a.id == id).firstOrNull;

  // ---------------------------------------------------------------- 範本
  Future<void> _previewTemplate(PlTemplate t) async {
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ConstrainedBox(
          constraints:
              BoxConstraints(maxHeight: MediaQuery.of(c).size.height * 0.8),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Icon(t.icon, color: AppColors.primary),
                    const SizedBox(width: 10),
                    Text('${t.label}的科目',
                        style: const TextStyle(
                            fontSize: AppType.title,
                            fontWeight: AppFont.heading)),
                  ]),
                  const SizedBox(height: 4),
                  Text('${t.summary}。只放科目、不放金額，套完都可以改名、停用、再加。',
                      style: TextStyle(
                          color: AppColors.muted,
                          fontSize: AppType.small,
                          height: 1.5)),
                  const SizedBox(height: 12),
                  Flexible(
                    child: ListView(shrinkWrap: true, children: [
                      for (final cat in const ['payroll', 'rent', 'misc']) ...[
                        if (t.accounts.any((a) => a.category == cat)) ...[
                          Padding(
                            padding: const EdgeInsets.only(top: 8, bottom: 4),
                            child: Text(plCategoryLabels[cat]!,
                                style: TextStyle(
                                    color: AppColors.muted,
                                    fontSize: AppType.caption,
                                    fontWeight: AppFont.label)),
                          ),
                          for (final a
                              in t.accounts.where((a) => a.category == cat))
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 5),
                              child: Row(children: [
                                Expanded(
                                    child: Text(a.name,
                                        style: const TextStyle(
                                            fontSize: AppType.body))),
                                if (a.autoKind != null)
                                  _AutoTag(kind: a.autoKind!),
                              ]),
                            ),
                        ],
                      ],
                    ]),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: FilledButton(
                        onPressed: () => Navigator.pop(c, true),
                        child: Text('套用「${t.label}」')),
                  ),
                ]),
          ),
        ),
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final n = await _repo.applyPlTemplate(_store, t.kind);
      if (!mounted) return;
      showMessage(context, '已經建好 $n 個科目');
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    await _load();
  }

  // ---------------------------------------------------------------- 科目
  Future<void> _editAccount(PlAccount? a) async {
    final isNew = a == null;
    final name = TextEditingController(text: a?.name ?? '');
    var category = a?.category ?? 'misc';
    String? auto = a?.autoKind;
    var active = a?.active ?? true;
    String? err;
    // 送出中不能再按（慢網路連按會重複新增）
    var saving = false;
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => StatefulBuilder(
        builder: (c, set) {
          final autoOptions = [
            for (final e in plAutoKinds.entries)
              if (e.value.$2 == category) e.key
          ];
          Future<void> save() async {
            if (saving) return;
            final n = name.text.trim();
            if (n.isEmpty || n.length > 40) {
              set(() => err = '科目名稱要 1～40 個字');
              return;
            }
            final row = PlAccount(
              id: a?.id ?? '',
              name: n,
              category: category,
              autoKind: auto,
              sortOrder: a?.sortOrder ??
                  (_accounts.isEmpty
                      ? 1
                      : _accounts
                              .map((x) => x.sortOrder)
                              .reduce((x, y) => x > y ? x : y) +
                          1),
              active: active,
            );
            set(() => saving = true);
            try {
              await _repo.savePlAccount(_store, row, isNew: isNew);
              // 面板還開著（不是正在被拉下來關掉的動畫中）才關：動畫中 c 還在，
              // 這時再 pop 會把底下的設定畫面關掉（Codex 第三輪）
              if (c.mounted && (ModalRoute.of(c)?.isCurrent ?? false)) {
                Navigator.pop(c, true);
              } else if (mounted) {
                // 面板在儲存中被拉下來關掉了：照樣重新讀，免得以為沒存又新增一次
                await _load();
              }
            } catch (e) {
              if (c.mounted) {
                set(() {
                  saving = false;
                  err = friendlyError(e);
                });
              }
            }
          }

          // 儲存中不能按返回、點外面關掉面板
          return PopScope(
            canPop: !saving,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                  20, 0, 20, 20 + MediaQuery.of(c).viewInsets.bottom),
              child: SingleChildScrollView(
                child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(isNew ? '新增科目' : '修改科目',
                          style: const TextStyle(
                              fontSize: AppType.title,
                              fontWeight: AppFont.heading)),
                      if (err != null) ...[
                        const SizedBox(height: 12),
                        _ErrorLine(text: err!)
                      ],
                      const SizedBox(height: 14),
                      TextField(
                        controller: name,
                        maxLength: 40,
                        decoration:
                            const InputDecoration(labelText: '科目名稱（例：水電瓦斯費）'),
                        onChanged: (_) => set(() => err = null),
                      ),
                      const SizedBox(height: 4),
                      Text('算進損益卡片的哪一大項',
                          style: TextStyle(
                              color: AppColors.muted, fontSize: AppType.small)),
                      const SizedBox(height: 8),
                      SizedBox(
                        width: double.infinity,
                        child: SegmentedButton<String>(
                          showSelectedIcon: false,
                          segments: [
                            for (final e in plCategoryLabels.entries)
                              ButtonSegment(value: e.key, label: Text(e.value))
                          ],
                          selected: {category},
                          onSelectionChanged: (s) => set(() {
                            category = s.first;
                            if (auto != null &&
                                plAutoKinds[auto]!.$2 != category) {
                              auto = null;
                            }
                            err = null;
                          }),
                        ),
                      ),
                      const SizedBox(height: 16),
                      DropdownButtonFormField<String?>(
                        key: ValueKey('auto-$category'),
                        initialValue: autoOptions.contains(auto) ? auto : null,
                        isExpanded: true,
                        decoration: const InputDecoration(
                            labelText: '自動帶入（匯出損益表時歸到這個科目）'),
                        items: [
                          const DropdownMenuItem<String?>(
                              value: null, child: Text('不自動帶入')),
                          for (final k in autoOptions)
                            DropdownMenuItem<String?>(
                                value: k,
                                child: Text(plAutoKinds[k]!.$1,
                                    overflow: TextOverflow.ellipsis)),
                        ],
                        onChanged: (v) => set(() {
                          auto = v;
                          err = null;
                        }),
                      ),
                      if (!isNew) ...[
                        const SizedBox(height: 8),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('使用中'),
                          subtitle: Text('停用後無法新增，舊支出照常計入。',
                              style: TextStyle(
                                  color: AppColors.muted,
                                  fontSize: AppType.caption)),
                          value: active,
                          onChanged: (v) => set(() => active = v),
                        ),
                      ],
                      const SizedBox(height: 16),
                      SizedBox(
                          width: double.infinity,
                          height: 48,
                          child: FilledButton(
                              onPressed: saving ? null : save,
                              child: Text(saving ? '儲存中…' : '儲存'))),
                      // 不想新增了要有地方按（第四份報告 Q29：只能往下滑或點外面才關得掉）
                      const SizedBox(height: 8),
                      SizedBox(
                          width: double.infinity,
                          height: 48,
                          child: TextButton(
                              key: const Key('pl-account-cancel'),
                              onPressed: saving ? null : () => Navigator.pop(c),
                              child: const Text('取消'))),
                    ]),
              ),
            ),
          );
        },
      ),
    );
    _disposeLater([name]);
    if (saved == true) await _load();
  }

  // ---------------------------------------------------------------- 手續費率、抬頭
  Future<void> _saveBasics() async {
    final v = double.tryParse(_rateCtl.text.trim());
    if (v == null || v < 0 || v > 100) {
      setState(() => _basicError = '手續費率請填 0～100 的數字（單位 %，例如 2 或 1.91）');
      return;
    }
    // 費率有改：問從哪個月開始（ops 0288，之前的月份照原本的費率）
    final newRate = (v * 100).round() / 10000;
    FromMonth? from;
    if (newRate != _rate) {
      from = await askFromMonth(context, taipeiNow(), what: '刷卡手續費率 ${_rateCtl.text.trim()}% ');
      if (from == null || !mounted) return;
    }
    setState(() {
      _busy = true;
      _basicError = null;
    });
    try {
      final rate = (v * 100).round() / 10000;
      if (rate != _rate && from != null) await _repo.setCardFeeRateFrom(_store, rate, from.month);
      if (!mounted) return;
      showMessage(context, '已儲存');
    } catch (e) {
      if (mounted) setState(() => _basicError = friendlyError(e));
      return;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    await _load();
  }

  // ---------------------------------------------------------------- 每月固定支出
  /// 這筆要不要提醒還沒選會計科目。公版：沒在用會計科目的店不提醒（每一列都橘字，看起來像出錯；跟總覽同一套，驗收 2026-12-22）
  bool _missingAccount(RecurringExpenseItem it) =>
      _accounts.isNotEmpty &&
      _accountOf(it.accountId) == null &&
      (!AppConfig.selfSignup || _recurring.any((x) => x.accountId != null));

  Future<void> _editRecurring(RecurringExpenseItem? it, {String? presetName, DateTime? fromMonth}) async {
    final isNew = it == null;
    final name = TextEditingController(text: it?.name ?? presetName ?? '');
    // 公版在這裡就能改金額，從這個月起生效（原本要繞到總覽才改得到，選 0 又被擋；GPT CR-AC-15）
    final editFrom = isNew || !AppConfig.selfSignup ? null : (widget.fixedCosts ? _month : bizMonth());
    var wasAmount = it?.amountFor(editFrom ?? DateTime.now());
    final amount = TextEditingController(
        text: it == null ? '' : wasAmount!.round().toString());
    final note = TextEditingController(text: it?.note ?? '');
    var category = it?.category ?? 'misc';
    String? accountId = it?.accountId;
    // 新增時照名稱先帶會計科目（電費、水費、瓦斯費→水電瓦斯費；記帳費→記帳及會計師費）：
    // 原本要自己從十幾個裡找（測試報告 A-23）。自己選過科目就不再動
    var accountPicked = !isNew;
    void suggest(String n) {
      if (accountPicked) return;
      final a = suggestPlAccount(n, _accounts);
      if (a == null && accountId == null) return;
      accountId = a?.id;
      category = a?.category ?? 'misc';
    }

    if (presetName != null) suggest(presetName);
    String? err;
    // 送出中不能再按：新增是每按一次就多一筆，連按會讓每個月重複扣
    var saving = false;
    final result = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => StatefulBuilder(builder: (c, set) {
        final options = [
          for (final a in _accounts)
            if (a.active || a.id == accountId) a
        ];
        Future<void> save() async {
          if (saving) return;
          final n = name.text.trim();
          final amt = double.tryParse(amount.text.trim());
          if (n.isEmpty) {
            set(() => err = '請填名稱');
            return;
          }
          if ((isNew || editFrom != null) && (amt == null || amt < 0)) {
            set(() => err = '請填每月金額（0 以上）');
            return;
          }
          set(() => saving = true);
          try {
            // 金額先存：打開之後被別台改過就整筆不存，不會蓋掉（Codex P1）
            if (editFrom != null) {
              final v = amountOf(amount.text, wasAmount);
              if (v != wasAmount) {
                await _repo.setRecurringAmountFrom(it!.id, editFrom, v, was: wasAmount);
                wasAmount = v; // 後面那步沒存成、再按一次儲存時，不要把自己剛改的當成別人改的
              }
            }
            await _repo.saveRecurringExpenseItem(
              _store,
              RecurringExpenseItem(
                id: it?.id ?? '',
                name: n,
                category: category,
                amount: isNew ? amt! : it.amount,
                amountsFrom: it?.amountsFrom ?? const {},
                accountId: accountId,
                note: note.text,
                // ops 0262：公版新增分類租金的每月固定，跟帳務那邊一樣預設列入租金（取代 0241 的自動列；Codex P2）
                payableKind: isNew && AppConfig.selfSignup && category == 'rent' && _repo.payableKindReady ? 'rent' : null,
              ),
              isNew: isNew,
              // 從這個月起算，之前的月份不變（第四份報告 #13）；每月固定支出頁照頁面上的月份（Codex P2）
              fromMonth: isNew ? (fromMonth ?? bizMonth()) : null,
            );
            markOverviewDataChanged(); // 每月固定支出改了：總覽的損益跟著重算（收費前報告 資料準確性 7）
            // 面板還開著（不是正在被拉下來關掉的動畫中）才關：動畫中 c 還在，
            // 這時再 pop 會把底下的設定畫面關掉（Codex 第三輪）
            if (c.mounted && (ModalRoute.of(c)?.isCurrent ?? false)) {
              Navigator.pop(c, 'saved');
            } else if (mounted) {
              // 面板在儲存中被拉下來關掉了：照樣重新讀，免得以為沒存又新增一次（每月重複扣）
              await _load();
            }
          } on StaleWrite catch (st) {
            if (!c.mounted) return;
            set(() => saving = false);
            if (await showStaleDialog(c, st, reloadLabel: '關掉重新打開') && c.mounted) Navigator.pop(c, 'saved');
          } catch (e) {
            if (c.mounted) {
              set(() {
                saving = false;
                err = friendlyError(e);
              });
            }
          }
        }

        // 儲存中不能按返回、點外面關掉面板
        return PopScope(
          canPop: !saving,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
                20, 0, 20, 20 + MediaQuery.of(c).viewInsets.bottom),
            child: SingleChildScrollView(
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(isNew ? '新增每月固定支出' : '修改每月固定支出',
                        style: const TextStyle(
                            fontSize: AppType.title,
                            fontWeight: AppFont.heading)),
                    if (err != null) ...[
                      const SizedBox(height: 12),
                      _ErrorLine(text: err!)
                    ],
                    const SizedBox(height: 14),
                    TextField(
                      controller: name,
                      decoration: const InputDecoration(labelText: '名稱（例：記帳費）'),
                      onChanged: (v) => set(() {
                        err = null;
                        suggest(v);
                      }),
                    ),
                    const SizedBox(height: 12),
                    if (isNew || editFrom != null)
                      TextField(
                        key: const Key('pl-recurring-amount'),
                        controller: amount,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        decoration: InputDecoration(
                            labelText: '每月金額', prefixText: 'NT\$ ',
                            helperText: editFrom == null
                                ? null
                                : '改了從 ${editFrom.month} 月起生效，之前的月份不變；不用了就填 0',
                            helperMaxLines: 2),
                        onChanged: (_) => set(() => err = null),
                      )
                    else
                      Text(
                          '${widget.fixedCosts ? '${_month.month} 月' : '每月'}金額 ${ntd(it.amountFor(widget.fixedCosts ? _month : DateTime.now()))}。改金額請到總覽的本月損益點這一筆，可以選從哪個月起改。',
                          style: TextStyle(
                              color: AppColors.muted,
                              fontSize: AppType.small,
                              height: 1.5)),
                    const SizedBox(height: 14),
                    SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<String>(
                        showSelectedIcon: false,
                        segments: [
                          for (final e in ExpenseItem.categoryLabels.entries)
                            ButtonSegment(value: e.key, label: Text(e.value))
                        ],
                        selected: {category},
                        onSelectionChanged: (s) =>
                            set(() => category = s.first),
                      ),
                    ),
                    if (_accounts.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String?>(
                        initialValue: options.any((a) => a.id == accountId)
                            ? accountId
                            : null,
                        isExpanded: true,
                        decoration: const InputDecoration(
                            labelText: '會計科目（匯出損益表照這個加總）'),
                        items: [
                          const DropdownMenuItem<String?>(
                              value: null, child: Text('未選')),
                          for (final a in options)
                            DropdownMenuItem<String?>(
                                value: a.id,
                                child: Text(a.name,
                                    overflow: TextOverflow.ellipsis)),
                        ],
                        onChanged: (v) => set(() {
                          accountPicked = true;
                          accountId = v;
                          final a = _accountOf(v);
                          if (a != null) category = a.category;
                        }),
                      ),
                    ],
                    const SizedBox(height: 8),
                    TextField(
                      controller: note,
                      maxLength: 100,
                      decoration:
                          const InputDecoration(labelText: '備註（損益表上看得到，可空白）'),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                        width: double.infinity,
                        height: 48,
                        child: FilledButton(
                            onPressed: saving ? null : save,
                            child: Text(saving ? '儲存中…' : '儲存'))),
                    const SizedBox(height: 8),
                    SizedBox(
                        width: double.infinity,
                        height: 48,
                        child: TextButton(
                            key: const Key('pl-recurring-cancel'),
                            onPressed: saving ? null : () => Navigator.pop(c),
                            child: const Text('取消'))),
                    if (!isNew) ...[
                      const SizedBox(height: 8),
                      SizedBox(
                        width: double.infinity,
                        height: 48,
                        child: TextButton(
                          onPressed:
                              saving ? null : () => Navigator.pop(c, 'delete'),
                          child: Text('刪除這筆固定支出',
                              style: TextStyle(color: AppColors.bad)),
                        ),
                      ),
                    ],
                  ]),
            ),
          ),
        );
      }),
    );
    _disposeLater([name, amount, note]);
    if (result == 'delete' && it != null && mounted) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text('刪除「${it.name}」？'),
          content:
              Text(AppConfig.selfSignup
                  ? '每個月都不會再自動帶入（包括過去的月份）。只想從這個月起不算，請把金額改成 0。'
                  : '每個月都不會再自動帶入（包括過去的月份）。只想從某個月起不算，請到總覽把那個月起的金額改成 0。'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('取消')),
            FilledButton(
                onPressed: () => Navigator.pop(c, true),
                child: const Text('刪除')),
          ],
        ),
      );
      if (ok != true) return;
      try {
        await _repo.deleteRecurringExpenseItem(it.id);
        markOverviewDataChanged(); // 每月固定支出改了：總覽的損益跟著重算（收費前報告 資料準確性 7）
      } catch (e) {
        if (mounted) showMessage(context, friendlyError(e), error: true);
        return;
      }
    }
    if (result != null) await _load();
  }

  // ---------------------------------------------------------------- 畫面
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: settingsTitle(widget.fixedCosts ? '每月固定支出' : '損益設定')),
      body: !_loaded
          ? (_loadError != null
              ? ErrorView(message: _loadError!, onRetry: _load)
              : const Center(child: CircularProgressIndicator()))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                children: widget.fixedCosts ? _fixedChildren() : AppConfig.selfSignup ? [
                  // 公版：老闆會改的放前面；會計科目十幾列，只有匯出給會計才用到，放最後（操作驗收 2026-12-22）
                  // 每月固定支出只有「設定 → 每月固定支出」一個入口（測試報告 A-23：兩頁都能改同一份，這頁還少了房租、勞健保）
                  _taxCard(),
                  const SizedBox(height: 12),
                  if (_accounts.isEmpty) _templateCard() else _accountsCard(),
                ] : [
                  if (_accounts.isEmpty) _templateCard() else _accountsCard(),
                  const SizedBox(height: 12),
                  // 損益表抬頭在「店家資料」（老闆 2026-12-12）；公版的手續費率在「收款方式與營收分類」
                  if (StoreFeatures.ofStore(widget.membership.storeId).excelSynced) ...[
                    _basicsCard(),
                    const SizedBox(height: 12),
                  ],
                  _taxCard(),
                  const SizedBox(height: 12),
                  _recurringCard(),
                ],
              ),
            ),
    );
  }

  // ---------------------------------------------------------------- 每月固定支出頁
  List<Widget> _fixedChildren() {
    final m = _month;
    return [
      Text(
          '${m.month} 月起每月計入損益。'
          '單筆支出請記在「其他支出明細」。手動新增待匯款只提醒付款。',
          style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
      const SizedBox(height: 12),
      _rentCard(),
      if (AppConfig.selfSignup) ...[
        const SizedBox(height: 12),
        _insCard(),
      ],
      const SizedBox(height: 12),
      _quickAddCard(),
      const SizedBox(height: 12),
      _recurringCard(),
    ];
  }

  Widget _rentCard() {
    final m = _month;
    return SectionCard(
      child: InkWell(
        key: const Key('fixed-rent'),
        borderRadius: BorderRadius.circular(AppRadius.sm),
        onTap: _editRent,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('房租', style: TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading)),
                const SizedBox(height: 2),
                Text(
                    _rent == null
                        ? '還沒填。填一次，之後每個月沿用到你改為止（跟總覽「房租（每月金額）」是同一個數字）'
                        : _rentFrom != null
                            ? '沿用 ${_rentFrom!.year == m.year ? '' : '${_rentFrom!.year} 年 '}${_rentFrom!.month} 月填的；點一下改 ${m.month} 月起的金額'
                            : '${m.month} 月的房租，之後每個月沿用到你改為止',
                    style: TextStyle(color: AppColors.muted, fontSize: AppType.caption, height: 1.4)),
              ]),
            ),
            const SizedBox(width: 8),
            Text(_rent == null ? '去填' : ntd(_rent!),
                style: TextStyle(
                    fontSize: AppType.body,
                    fontWeight: AppFont.label,
                    color: _rent == null ? AppColors.primary : null)),
            Icon(Icons.chevron_right, size: 18, color: AppColors.muted),
          ]),
        ),
      ),
    );
  }

  Future<void> _editRent() async {
    final m = _month;
    final ctrl = TextEditingController(text: _rent == null ? '' : _rent!.round().toString());
    String? err;
    final v = await showDialog<double>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text('${m.month} 月起的房租'),
          content: NumberField.money(
            controller: ctrl,
            autofocus: true,
            grouping: false,
            onChanged: (_) => err == null ? null : set(() => err = null),
            decoration: InputDecoration(prefixText: '\$ ', labelText: '每月金額（元）', errorText: err),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
            FilledButton(
                onPressed: () {
                  final n = double.tryParse(ctrl.text.trim());
                  if (n == null || n < 0) return set(() => err = '請填金額（沒有就填 0）');
                  Navigator.pop(c, n);
                },
                child: const Text('儲存')),
          ],
        ),
      ),
    );
    _disposeLater([ctrl]);
    if (v == null || !mounted) return;
    try {
      await _repo.saveFixedCost(_store, m, 'rent', v);
      if (mounted) showMessage(context, '已儲存房租');
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
      return;
    }
    await _load();
  }

  /// 勞健保・勞退（公司負擔）：ops 0287 照投保級距自動算，跟總覽、匯出、待匯款同一個數字；關掉＝自己在其他支出記
  Widget _insCard() {
    final ins = _ins;
    final small = TextStyle(color: AppColors.muted, fontSize: AppType.caption, height: 1.5);
    return SectionCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Expanded(
              child: Text(employerInsName,
                  style: TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading))),
          if (ins != null)
            Switch(
              key: const Key('fixed-ins-auto'),
              value: ins.auto,
              onChanged: _insSaving ? null : _setInsAuto,
            ),
        ]),
        if (ins == null)
          Text('現在讀不到，等一下再打開這頁看看。', style: small)
        else ...[
          Text(
              ins.auto
                  ? '照每個人的投保級距自動算公司要付的勞保、就保、職災（餐飲業）、墊償、健保和 6% 勞退，算進人事，不用自己填；待匯款也會每月多一筆「勞健保・勞退」提醒繳費。'
                  : '已關掉自動算：總覽不會加這筆，待匯款也不提醒。請自己在其他支出或下面的每月固定支出記。',
              style: small),
          const SizedBox(height: 8),
          if (ins.auto) ...[
            Row(children: [
              Expanded(child: Text('${_month.month} 月公司負擔', style: const TextStyle(fontSize: AppType.body))),
              Text(ntd(ins.total), key: const Key('fixed-ins-total'),
                  style: const TextStyle(fontSize: AppType.body, fontWeight: AppFont.label)),
            ]),
            if (ins.counted.isNotEmpty || ins.summaryOnly)
              Text('勞保局 ${ntd(ins.laborBill)}・健保署 ${ntd(ins.health)}・勞退 ${ntd(ins.pension)}', style: small),
            if (ins.summaryMissing)
              Text(employerInsIncomplete, style: TextStyle(color: AppColors.warn, fontSize: AppType.caption)),
            for (final r in ins.counted)
              Text('${r.name}　投保 ${ntd(r.insured ?? 0)}　公司付 ${ntd(r.total)}', style: small),
            if (ins.rows.isEmpty) Text('這個月沒有要保的人（日薪、免出薪資單的不算）。', style: small),
            if (ins.missingNames.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('${ins.missingNames.join('、')} 未填投保級距，公司負擔未計入。請補填「投保薪資」。',
                    style: TextStyle(color: AppColors.warn, fontSize: AppType.caption, height: 1.5)),
              ),
            if (_manualIns.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('其他支出也記了「${_manualIns.join('、')}」，勞健保可能算了兩次：留自動算就把那筆刪掉，或把上面的開關關掉。',
                    key: const Key('fixed-ins-dup'),
                    style: TextStyle(color: AppColors.warn, fontSize: AppType.caption, height: 1.5)),
              ),
            if (ins.unverified)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('${_month.year} 年的費率還沒跟官方級距表逐級核對，先照公告的費率算。', style: small),
              ),
          ],
          const SizedBox(height: 6),
          Text(employerInsNote, style: small),
        ],
      ]),
    );
  }

  Future<void> _setInsAuto(bool on) async {
    if (_insSaving) return;
    setState(() => _insSaving = true);
    try {
      await _repo.setEmployerInsAuto(_store, on);
      if (mounted) showMessage(context, on ? '勞健保公司負擔改成自動算' : '已關掉自動算，請自己記勞健保');
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _insSaving = false);
    }
    await _load();
  }

  static const _quickNames = ['電費', '水費', '瓦斯費', '網路費', '記帳費', '保全'];

  Widget _quickAddCard() {
    final have = {for (final it in _recurring) it.name};
    return SectionCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('常見的，點一下加', style: TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading)),
        const SizedBox(height: 4),
        Text('金額不固定可先填平均，再到總覽調整。',
            style: TextStyle(color: AppColors.muted, fontSize: AppType.caption, height: 1.5)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final n in _quickNames)
            ActionChip(
              key: Key('fixed-quick-$n'),
              avatar: Icon(have.contains(n) ? Icons.check : Icons.add, size: 18),
              label: Text(n),
              onPressed: have.contains(n) ? null : () => _editRecurring(null, presetName: n, fromMonth: _month),
            ),
        ]),
      ]),
    );
  }

  Widget _templateCard() => SectionCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('還沒有會計科目',
              style: TextStyle(
                  fontSize: AppType.title, fontWeight: AppFont.heading)),
          const SizedBox(height: 6),
          Text('依店型帶入常用科目，之後可調整。',
              style: TextStyle(
                  color: AppColors.muted,
                  fontSize: AppType.small,
                  height: 1.5)),
          const SizedBox(height: 14),
          if (_templateError != null)
            _ErrorLine(text: _templateError!)
          else
            for (final t in _templates)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Material(
                  color: AppColors.cardHigh,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    onTap: _busy ? null : () => _previewTemplate(t),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 64),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 12),
                        child: Row(children: [
                          Icon(t.icon, color: AppColors.primary),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(t.label,
                                      style: const TextStyle(
                                          fontSize: AppType.body,
                                          fontWeight: AppFont.heading)),
                                  const SizedBox(height: 2),
                                  Text('${t.summary}・${t.note}',
                                      style: TextStyle(
                                          color: AppColors.muted,
                                          fontSize: AppType.caption,
                                          height: 1.4)),
                                ]),
                          ),
                          Icon(Icons.chevron_right, color: AppColors.muted),
                        ]),
                      ),
                    ),
                  ),
                ),
              ),
          const SizedBox(height: 4),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _busy ? null : () => _editAccount(null),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('不用範本，自己從頭加'),
            ),
          ),
        ]),
      );

  Widget _accountsCard() {
    return SectionCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Expanded(
              child: Text('會計科目',
                  style: TextStyle(
                      fontSize: AppType.title, fontWeight: AppFont.heading))),
          TextButton.icon(
              onPressed: () => _editAccount(null),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('新增')),
        ]),
        Text('損益表按此分類與順序匯出。',
            style: TextStyle(
                color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
        for (final cat in const ['payroll', 'rent', 'misc'])
          if (_accounts.any((a) => a.category == cat)) ...[
            Padding(
              padding: const EdgeInsets.only(top: 14, bottom: 4),
              child: Text(plCategoryLabels[cat]!,
                  style: TextStyle(
                      color: AppColors.muted,
                      fontSize: AppType.caption,
                      fontWeight: AppFont.label)),
            ),
            for (final a in _accounts.where((a) => a.category == cat))
              _accountRow(a),
          ],
      ]),
    );
  }

  Widget _accountRow(PlAccount a) => InkWell(
        borderRadius: BorderRadius.circular(AppRadius.sm),
        onTap: () => _editAccount(a),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(children: [
              Expanded(
                child: Text(a.name,
                    style: TextStyle(
                        fontSize: AppType.body,
                        color: a.active ? null : AppColors.muted,
                        decoration:
                            a.active ? null : TextDecoration.lineThrough)),
              ),
              if (!a.active)
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Text('已停用',
                      style: TextStyle(
                          color: AppColors.muted, fontSize: AppType.caption)),
                ),
              if (a.autoKind != null) _AutoTag(kind: a.autoKind!),
              Icon(Icons.chevron_right, size: 18, color: AppColors.muted),
            ]),
          ),
        ),
      );

  /// 營業稅（ops 0195，三份報告 #86）：選了之後總覽的本月損益多一行預估營業稅、可以切換含稅／未稅
  Widget _taxCard() => SectionCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('營業稅',
              style: TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading)),
          const SizedBox(height: 4),
          Text('按含稅營收預估。一般營業人勾選「有進項發票」可扣進項，最低扣至 0，不計留抵。',
              style: TextStyle(color: AppColors.muted, fontSize: AppType.caption, height: 1.5)),
          const SizedBox(height: 8),
          RadioGroup<String>(
            groupValue: _tax?.key ?? '',
            onChanged: (v) => _saveTax(SalesTaxMode.of(v)),
            child: Column(children: [
              for (final m in [null, ...SalesTaxMode.values])
                RadioListTile<String>(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  enabled: !_taxSaving,
                  value: m?.key ?? '',
                  title: Text(m == null ? '不顯示' : m.title),
                  subtitle: m == null ? null : Text(m.note, style: TextStyle(color: AppColors.muted, fontSize: AppType.caption)),
                ),
            ]),
          ),
          Text('不確定是哪一種：看國稅局寄來的設立登記核准函，或問記帳士。',
              style: TextStyle(color: AppColors.muted, fontSize: AppType.caption, height: 1.5)),
        ]),
      );

  Future<void> _saveTax(SalesTaxMode? m) async {
    if (m == _tax || _taxSaving) return;
    // 從哪個月開始（ops 0288）：之前的月份照原本的課稅方式
    final from = await askFromMonth(context, taipeiNow(), what: m == null ? '不顯示營業稅' : m.title);
    if (from == null || !mounted) return;
    final before = _tax;
    setState(() {
      _tax = m;
      _taxSaving = true;
    });
    try {
      await _repo.setSalesTaxModeFrom(_store, m, from.month);
      if (mounted) showMessage(context, m == null ? '已關掉營業稅預估' : '已儲存：${m.title}');
    } catch (e) {
      if (mounted) {
        setState(() => _tax = before);
        showMessage(context, friendlyError(e), error: true);
      }
    } finally {
      if (mounted) setState(() => _taxSaving = false);
    }
  }

  Widget _basicsCard() => SectionCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('刷卡手續費率',
              style: TextStyle(
                  fontSize: AppType.title, fontWeight: AppFont.heading)),
          const SizedBox(height: 14),
          TextField(
            controller: _rateCtl,
            enabled: !_busy,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration:
                const InputDecoration(labelText: '刷卡手續費率', suffixText: '%'),
            onChanged: (_) => setState(() => _basicError = null),
          ),
          const SizedBox(height: 4),
          Text('每個月的刷卡金額 × 這個費率，自動算進雜項（不用每月輸入）。',
              style: TextStyle(
                  color: AppColors.muted,
                  fontSize: AppType.caption,
                  height: 1.5)),
          if (_basicError != null) ...[
            const SizedBox(height: 12),
            _ErrorLine(text: _basicError!)
          ],
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: FilledButton.tonal(
                onPressed: _busy ? null : _saveBasics, child: const Text('儲存')),
          ),
        ]),
      );

  Widget _recurringCard() {
    // 每月固定支出頁：照選的那個月的金額（從總覽點舊月份進來，金額要跟那個月的損益一樣，Codex P2）
    final now = widget.fixedCosts ? _month : DateTime.now();
    return SectionCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          // 這一頁上面已經有房租、公司負擔：這裡只放其他的（原本也叫「每月固定支出」、空白時寫「還沒有」，
          // 看起來像房租沒算到，會再加一次；全店實測 2026-12-30 A10）
          Expanded(
              child: Text(widget.fixedCosts ? '其他固定支出' : '每月固定支出',
                  style: const TextStyle(
                      fontSize: AppType.title, fontWeight: AppFont.heading))),
          TextButton.icon(
              onPressed: () => _editRecurring(null, fromMonth: widget.fixedCosts ? _month : null),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('新增')),
        ]),
        if (!widget.fixedCosts)
          Text('每月自動計入損益。', style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
        if (_recurring.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
                !widget.fixedCosts
                    ? '還沒有每月固定支出'
                    : AppConfig.selfSignup
                        ? '還沒有其他的。房租、勞健保公司負擔已經算在上面，不用再加一次'
                        : '還沒有其他的。房租已經算在上面，不用再加一次',
                style:
                    TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          ),
        for (final it in _recurring)
          InkWell(
            borderRadius: BorderRadius.circular(AppRadius.sm),
            onTap: () => _editRecurring(it),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 52),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(children: [
                  Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(it.name,
                              style: const TextStyle(fontSize: AppType.body)),
                          Text(
                              [
                                ExpenseItem.categoryLabels[it.category] ?? it.category,
                                if (_accountOf(it.accountId)?.name case final name?) name else if (_missingAccount(it)) '未選會計科目',
                              ].join('・'),
                              style: TextStyle(
                                  color: _missingAccount(it) ? AppColors.warn : AppColors.muted, fontSize: AppType.caption)),
                        ]),
                  ),
                  Text(ntd(it.amountFor(now)),
                      style: const TextStyle(
                          fontSize: AppType.body, fontWeight: AppFont.label)),
                  Icon(Icons.chevron_right, size: 18, color: AppColors.muted),
                ]),
              ),
            ),
          ),
      ]),
    );
  }
}

class _AutoTag extends StatelessWidget {
  const _AutoTag({required this.kind});
  final String kind;
  static const _short = {
    'payroll_base': '人事每月金額',
    'rent_base': '房租每月金額',
    'card_fee': '手續費自動',
    'purchase_misc': '進貨雜項'
  };
  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(left: 8),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: AppColors.primary.withValues(alpha: 0.18),
          borderRadius: BorderRadius.circular(AppRadius.xs),
        ),
        child: Text('自動・${_short[kind] ?? kind}',
            style: const TextStyle(fontSize: AppType.caption)),
      );
}

class _ErrorLine extends StatelessWidget {
  const _ErrorLine({required this.text});
  final String text;
  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppColors.bad.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Icons.error_outline, size: 18, color: AppColors.bad),
          const SizedBox(width: 8),
          Expanded(
              child: Text(text,
                  style: TextStyle(
                      color: AppColors.bad,
                      fontSize: AppType.small,
                      height: 1.4))),
        ]),
      );
}
