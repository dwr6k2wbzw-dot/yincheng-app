part of 'vendor_check_screen.dart';

String _activationNote(VendorCheck v, int? vendorCount) {
  if (v.legacyConfirmed || v.legacyMonth) {
    return '其他已確認的廠商會保留。這家開始逐筆核對後，重新完成前暫停列款，合併匯款要整組完成。';
  }
  final scope = vendorCount == null ? '本月廠商' : '本月 $vendorCount 家廠商';
  return '儲存後，$scope改為逐家確認。已確認的廠商才列入待匯款，合併匯款要整組完成。';
}

Widget _quickDifference(VendorCheck check, int book, int cents) {
  final diff = cents - book;
  if (check.rows.isEmpty) {
    return _hint('本月沒有這家的進貨。請確認廠商和月份，另行補登進貨才會計入成本。', color: AppColors.warn);
  }
  if (diff == 0) return _hint('與本期進貨合計相同。', color: AppColors.good);
  return _hint('本期應付比進貨合計${diff > 0 ? "多" : "少"} ${_cash(diff.abs())}，差額仍待查。', color: AppColors.warn);
}

Widget _quickSummary(VendorCheck v, VendorCheckResult result) => SectionCard(
  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    _totals('本期應付', v.quickCents!, '進貨・${v.rows.length} 筆', result.bookCents),
    _gap,
    _quickDifference(v, result.bookCents, v.quickCents!),
    if (result.waiting.isNotEmpty)
      _hint('另有 ${result.waiting.length} 筆待廠商回覆。', color: AppColors.warn),
    _hint('已保留原本核對紀錄，進貨成本沒有變動。'),
  ]),
);

typedef _QuickChoice = ({String action, int? cents, bool review});

extension _QuickFlow on _VendorCheckScreenState {
  Future<String?> _groupNote(VendorCheck v) async {
    if (!_owner) return null;
    final month = _service.month;
    try {
      final merges = await _service.repo.payableVendorMerges(widget.membership.storeId)
          .timeout(const Duration(seconds: 8));
      final target = payeeOf(v.vendor, payeeMapFor(merges, month));
      final group = mergedInto(target, merges, month);
      if (group.isEmpty) return null;
      return '合併匯給「$target」，要整組確認。只填「${v.vendor}」的金額，請勿填整組帳單。';
    } catch (_) {
      return '無法確認合併設定。請先查看待匯款，避免重複計入其他廠商。';
    }
  }

  Future<void> _quick(VendorCheck v, {int? prefillCents, bool fromList = false}) async {
    if (!_allowed || !_canEdit || !v.quickSupported || _loading || _check != v) return;
    final generation = _generation;
    final entry = _QuickEntry(
      check: v, result: _result!, owner: _owner, store: widget.membership.storeName,
      month: _month, prefillCents: prefillCents, groupNote: _groupNote(v), vendorCount: _monthVendorCount,
    );
    final choice = await Navigator.of(context).push<_QuickChoice>(MaterialPageRoute(builder: (_) => entry));
    if (!mounted || generation != _generation || v != _check ||
        _user != _service.repo.currentUserId || !_canEdit || !_allowed) return;
    if (choice == null) {
      if (fromList) _select(null);
      return;
    }
    if (choice.action == 'quick' && !_owner) return;
    final message = switch (choice.action) {
      'quick_clear' => v.quickCents == null ? '已清除總額草稿' : '已清除失效總額',
      'quick_draft' => '已存草稿，原本的待匯款不變',
      _ => '已確認 ${_cash(choice.cents!)}，尚未匯款',
    };
    await _write(v, choice.action, {if (choice.cents != null) 'cents': choice.cents}, message,
        after: choice.review ? () {
          _choosing = false;
          _paper = true;
          _focus = null;
        } : null);
  }

  Future<void> _goPayables() async {
    if (_busy || !_owner) return;
    final navigator = Navigator.of(context);
    if (widget.fromPayables) {
      navigator.pop<DateTime>(_month);
      return;
    }
    final generation = _generation;
    final payables = PayablesScreen(membership: widget.membership, initialMonth: _month, fromCheck: true);
    final month = await navigator.push<DateTime>(MaterialPageRoute<DateTime>(builder: (_) => payables));
    if (!mounted || generation != _generation) return;
    if (month == null) {
      await _load();
    } else {
      _start(overviewMonth: month);
    }
  }

  Widget _doneActions(VendorCheck v) {
    final next = _nextToFill(v.vendor);
    return Column(mainAxisSize: MainAxisSize.min, children: [
    Row(children: [
      Expanded(child: TextButton(
        key: const Key('vendor-check-reopen'), onPressed: () => _reopen(v), child: const Text('重新核對'),
      )),
      Expanded(child: TextButton(
        key: const Key('vendor-check-another'), onPressed: () => _select(null), child: const Text('回廠商清單'),
      )),
    ]),
    if (next != null) ...[
      _button('下一家：$next', () {
        _finished.add(v.vendor);
        _select(next, quick: true);
      }, icon: Icons.arrow_forward, key: const Key('vendor-check-next')),
      const SizedBox(height: 8),
    ],
    if (_owner) _button('查看待匯款', _goPayables, icon: Icons.payments_outlined,
        primary: next == null, key: const Key('vendor-check-payables')),
  ]);
  }
}

/// 這裡只決定金額，不直接呼叫付款。離開輸入頁後由原對帳頁檢查同一份快照再寫入。
class _QuickEntry extends StatefulWidget {
  const _QuickEntry({
    required this.check, required this.result, required this.owner, required this.store,
    required this.month, this.prefillCents, required this.groupNote, required this.vendorCount,
  });
  final VendorCheck check;
  final VendorCheckResult result;
  final bool owner;
  final String store;
  final DateTime month;
  final int? prefillCents;
  final int? vendorCount;
  final Future<String?> groupNote;

  @override
  State<_QuickEntry> createState() => _QuickEntryState();
}

class _QuickEntryState extends State<_QuickEntry> {
  VendorCheck get _v => widget.check;
  String get _where => '${widget.store}・${_monthName(widget.month)}';
  int get _book => widget.result.bookCents;
  int? get _existing => _v.quickDraftCents ?? _v.quickCents;
  String get _clearLabel => _v.quickCents == null ? '清除草稿' : '清除失效總額';
  String _input(int? cents) => cents == null ? '' : (cents ~/ 100).toString();
  late final _field = TextEditingController(text: _input(widget.prefillCents ?? _existing));
  bool _sending = false;

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  bool get _openIssues => _v.waits.isNotEmpty || _v.extras.isNotEmpty ||
      _v.marks.values.any((m) => m.status != 'ok') ||
      (_v.statement != null && widget.result.issues.isNotEmpty);

  Future<bool> _confirm(int? cents, String? note) async {
    final clear = cents == null;
    var answered = false;
    return await showDialog<bool>(context: context, builder: (dialog) {
      void answer(bool ok) {
        if (answered) return;
        answered = true;
        Navigator.pop(dialog, ok);
      }
      return AlertDialog(
        scrollable: true,
        title: Text(clear ? '確定要$_clearLabel？' : AppConfig.selfSignup ? '確認這家廠商的應付總額？' : '照廠商金額列款？'),
        content: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _hint(_where),
          Text(_v.vendor, style: _heading),
          _gap,
          if (cents == null) ...[
            _amount(_existing!),
            _hint('清除後不會變更進貨、核對紀錄或原有的待匯款。'),
          ] else ...[
            _pair('本期應付', _cash(cents), color: AppColors.primary),
            _pair('進貨合計', _cash(_book)),
            _quickDifference(_v, _book, cents),
            if (note != null) _hint(note, color: AppColors.warn),
            if (widget.result.vendorCents != null && widget.result.vendorCents != cents)
              _hint('已存的帳單總額為 ${_cash(widget.result.vendorCents!)}，和這次輸入不同。', color: AppColors.warn),
            if (_openIssues) _hint('原有差異或待回覆的紀錄會保留。', color: AppColors.warn),
            _gap,
            if (_v.legacyConfirmed || _v.legacyMonth)
              const Text('這家改用本次應付總額，其他已確認的廠商保留。')
            else if (!_v.enabled)
              Text(_activationNote(_v, widget.vendorCount)),
            if (_v.enabled || _v.legacyConfirmed || _v.legacyMonth) const Text('合併匯款要整組完成。'),
            const Text('只確認總額，沒有逐筆核對，不會變更成本或自動匯款。'),
          ],
        ]),
        actions: [
          TextButton(onPressed: () => answer(false), child: const Text('回去修改')),
          FilledButton(
            key: const Key('vendor-quick-confirm'), onPressed: () => answer(true),
            child: Text(cents == null ? _clearLabel : '確認應付 ${_cash(cents)}'),
          ),
        ],
      );
    }) ?? false;
  }

  Future<void> _submit(String action, {bool review = false}) async {
    if (_sending || ModalRoute.of(context)?.isCurrent != true || storeReadOnly(context)) return;
    final approve = action == 'quick';
    final clear = action == 'quick_clear';
    final cents = clear ? null : parseVendorCents(_field.text);
    if ((approve && !widget.owner) || (clear ? _existing == null : !validQuickCents(cents))) return;
    setState(() => _sending = true);
    FocusScope.of(context).unfocus();
    final note = approve ? await widget.groupNote : null;
    if (!mounted) return;
    if (ModalRoute.of(context)?.isCurrent != true) {
      setState(() => _sending = false);
      return;
    }
    final mustCheck = clear || approve && (
      note != null || !_v.enabled || _v.legacyConfirmed || _v.rows.isEmpty || _book != cents || _openIssues ||
      widget.result.vendorCents != null && widget.result.vendorCents != cents
    );
    if (mustCheck && !await _confirm(cents, note)) {
      if (mounted) setState(() => _sending = false);
      return;
    }
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop<_QuickChoice>((action: action, cents: cents, review: review));
    }
  }

  @override
  Widget build(BuildContext context) {
    final amount = parseVendorCents(_field.text);
    final valid = validQuickCents(amount);
    final original = widget.result.vendorCents;
    final enabled = !_sending && !storeReadOnly(context);
    final canSubmit = valid && enabled;
    return UnsavedGuard(
      dirty: () => _field.text != _input(_existing),
      busy: _sending,
      child: Scaffold(
        appBar: AppBar(title: const Text(_quickEntryLabel)),
        body: SafeArea(top: false, child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 30),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _hint(_where),
            Text(_v.vendor, style: _heading.copyWith(fontSize: AppType.heading)),
            _gap,
            _hint('不含上期欠款，折讓或預付款勿重複扣除。'),
            if (widget.owner)
              FutureBuilder<String?>(
                future: widget.groupNote,
                builder: (_, snap) => snap.data == null ? const SizedBox.shrink()
                    : _hint(snap.data!, color: AppColors.warn),
              )
            else
              _hint('合併匯款也只填這一家，其他廠商會另外加總。'),
            if (widget.prefillCents != null) _hint('已帶入帳單總額，請確認與原件相符。', color: AppColors.primary)
            else if (_v.quickCents != null) _hint('進貨已變更，請重新確認上次的金額。', color: AppColors.warn)
            else if (_v.quickDraftCents != null) _hint('已帶入上次暫存的草稿。', color: AppColors.primary),
            _gap,
            NumberField(
              key: const Key('vendor-quick-amount'),
              controller: _field,
              enabled: enabled,
              keepInvalid: true, autofocus: true, selectAllOnFocus: true,
              textInputAction: TextInputAction.done,
              style: _digits.copyWith(fontSize: AppType.heading),
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: '本期應付總額', suffixText: '元',
                errorText: _field.text.isEmpty || valid ? null : amount != null && amount <= 0
                    ? '本期不用匯款，請保留退貨或折讓紀錄。'
                    : '請填整元，最多 9,999,999,999 元。',
              ),
            ),
            // 請款單跟進貨一樣是最常見的，點一下就帶入（驗收 2026-12-22；兩家店也開，老闆同一天）
            if (_v.rows.isNotEmpty && validQuickCents(_book) && amount != _book)
              TextButton.icon(
                key: const Key('vendor-quick-use-book'),
                onPressed: enabled ? () {
                  FocusScope.of(context).unfocus(); // 金額填好了，收起鍵盤，下面的確認鈕才看得到
                  setState(() => _field.text = _input(_book));
                } : null,
                icon: const Icon(Icons.done_all, size: 18),
                label: Text('跟進貨合計一樣：${_cash(_book)}'),
              ),
            if (original != null && validQuickCents(original) && amount != original)
              TextButton(
                key: const Key('vendor-quick-use-total'),
                onPressed: enabled ? () => setState(() => _field.text = _input(original)) : null,
                child: Text('帶入已存的帳單總額 ${_cash(original)}'),
              ),
            _gap,
            SectionCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _pair('本期進貨 ${_v.rows.length} 筆', _cash(_book)),
              if (valid && amount != null) _quickDifference(_v, _book, amount),
              if (AppConfig.selfSignup && _v.rows.isNotEmpty && valid && amount != _book)
                TextButton.icon(
                  key: const Key('vendor-quick-review'),
                  onPressed: canSubmit ? () => _submit('quick_draft', review: true) : null,
                  icon: const Icon(Icons.fact_check_outlined, size: 18),
                  label: const Text('暫存並逐張核對'),
                ),
              if (_openIssues) _hint('還有明細未釐清，確認總額仍會保留原紀錄。', color: AppColors.warn),
              if (widget.owner) _hint('只確認總額，不改進貨成本，需另行匯款。')
              else _hint('店長可先存草稿，請老闆確認應付總額。'),
            ])),
            _gap,
            if (AppConfig.selfSignup && widget.owner && (!_v.enabled || _v.legacyConfirmed)) ...[
              _hint(_v.legacyConfirmed || _v.legacyMonth
                  ? '確認後改用這次的應付總額，其他已確認的廠商不變。'
                  : '確認後，本月${widget.vendorCount == null ? '' : ' ${widget.vendorCount} 家'}改為逐家對帳。已確認的廠商才列入待匯款。',
                  color: AppColors.warn),
              _gap,
            ],
            if (widget.owner)
              _button(valid && amount != null ? '確認應付 ${_cash(amount)}' : '確認應付總額',
                  canSubmit ? () => _submit('quick') : null,
                  key: const Key('vendor-quick-approve')),
            if (widget.owner) _gap,
            _button('暫存草稿', canSubmit ? () => _submit('quick_draft') : null,
                primary: !widget.owner, key: const Key('vendor-quick-draft')),
            if (_existing != null)
              TextButton(key: const Key('vendor-quick-clear'),
                  onPressed: enabled ? () => _submit('quick_clear') : null, child: Text(_clearLabel)),
            const SizedBox(height: 6),
            _hint('草稿不影響對帳方式及待匯款。'),
          ]),
        )),
      ),
    );
  }
}
