part of 'vendor_check_screen.dart';

extension _Review on _VendorCheckScreenState {
  // 總覽只列前幾筆。完整清單以可搜尋的懶載入清單呈現，不一次建數千列。
  List<Widget> _section(VendorCheck v, List<VendorCheckMatch> items, String title, Color color) {
    final rows = _paper && !_locked ? items.where((m) => m.type != 'unmarked').toList() : items;
    if (rows.isEmpty) return [];
    return [
      const SizedBox(height: 20),
      Row(children: [
        Expanded(child: Text('$title・${rows.length}', style: _heading.copyWith(color: color))),
        if (rows.length > 4) TextButton(onPressed: () => _all(v, rows, title), child: const Text('查看全部')),
      ]),
      for (final m in rows.take(4)) ...[
        _item(m, () => _review(v, m)),
        Divider(height: 1, color: AppColors.line),
      ],
    ];
  }

  Widget _item(VendorCheckMatch m, VoidCallback tap) {
    final l = m.line;
    final b = m.book;
    final e = m.extra;
    final suggestion = _groups.pairs[l?.row];
    if (l != null && suggestion != null) {
      final diff = l.cents - suggestion.cents;
      return InkWell(
        key: ValueKey('vendor-check-item-${l.row}'),
        onTap: tap,
        child: Padding(padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('${dateText(l.date)}・可能是同一筆', style: _heading),
            _hint('廠商 ${_slipNo(l.number)}・掌燈 ${_slipNo(suggestion.slip)}'),
            const SizedBox(height: 8),
            _totals('廠商請款', l.cents, '掌燈進貨', suggestion.cents),
            const SizedBox(height: 6),
            _hint('廠商${diff > 0 ? "多" : "少"}列 ${_cash(diff.abs())}・點開比對原單', color: AppColors.warn),
          ]),
        ),
      );
    }
    final mark = b == null ? null : _check?.markFor(b);
    final paper = paperAmountCents(mark);
    final cents = l?.cents ?? e?.cents ?? b!.cents;
    final gap = l != null && b != null ? l.cents - b.cents : 0;
    return _slipRow(
      key: ValueKey('vendor-check-item-${l?.row ?? e?.id ?? b?.id}'),
      date: l?.date ?? e?.date ?? b!.day,
      number: l?.number ?? e?.number ?? b?.slip,
      cents: cents,
      caption: [
        if (paper != null && b != null && paper != b.cents)
          '紙本 ${_cash(paper)}，${paper > b.cents ? "多" : "少"} ${_cash((paper - b.cents).abs())}'
        else if (m.type == 'lineOnly')
          '未找到對應進貨'
        else if (m.type == 'bookOnly')
          '未找到對應帳單'
        else
          m.label,
        if (gap != 0) '差 ${_cash(gap.abs())}',
        if (l != null) l.sourceLabel,
      ].join('・'),
      color: m.matched ? AppColors.good : null,
      onTap: tap,
    );
  }

  Future<T?> _choose<T extends Object>(String title, List<T> data,
      String Function(T) search, Widget Function(T, VoidCallback) tile) {
    var term = '';
    return showModalBottomSheet<T>(
      context: context, isScrollControlled: true, useSafeArea: true,
      builder: (sheet) => FractionallySizedBox(heightFactor: .87, child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(18, 14, 18, MediaQuery.viewInsetsOf(sheet).bottom),
          child: StatefulBuilder(builder: (context, update) {
            final items = term.isEmpty ? data : data.where((item) =>
                search(item).toUpperCase().replaceAll(',', '').contains(term)).toList();
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Expanded(child: Text('$title・${items.length}', style: _heading)),
                IconButton(onPressed: () => Navigator.pop(sheet), tooltip: '關閉', icon: const Icon(Icons.close)),
              ]),
              TextField(
                key: const Key('vendor-check-search'),
                textAlignVertical: TextAlignVertical.center,
                decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: '輸入完整單號、末碼或金額'),
                onChanged: (s) => update(() => term = s.trim().toUpperCase().replaceAll(',', '')),
              ),
              const SizedBox(height: 8),
              Expanded(child: items.isEmpty
                  ? Center(child: _hint('找不到相符的單據'))
                  : ListView.separated(
                      key: ValueKey(term),
                      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                      itemCount: items.length,
                      itemBuilder: (context, i) => tile(items[i], () => Navigator.pop(sheet, items[i])),
                      separatorBuilder: (context, index) => Divider(height: 1, color: AppColors.line),
                    )),
            ]);
          }),
        ),
      )),
    );
  }

  String _query(VendorCheckRow b) => '${b.slip ?? ''} ${_cash(b.cents)}';

  Future<void> _all(VendorCheck v, List<VendorCheckMatch> items, String title) async {
    final picked = await _choose(title, items, (m) => [
      if (m.book != null) _query(m.book!),
      if (_groups.pairs[m.line?.row] case final other?) _query(other),
      if (m.line != null) '${m.line!.number} ${_cash(m.line!.cents)}',
      if (m.extra != null) '${m.extra!.number} ${_cash(m.extra!.cents)}',
    ].join(' '), _item);
    if (mounted && picked != null && _check == v) await _review(v, picked);
  }

  Future<void> _find(VendorCheck v) async {
    final items = {for (final m in [..._result!.issues, ..._result!.matched]) if (m.book != null) m.book!.id: m};
    final picked = await _choose('尋找進貨', _ordered(v), _query, (b, tap) {
      final m = items[b.id];
      return _slipRow(
        date: b.day, number: b.slip, cents: b.cents,
        caption: m?.waiting == true ? '待回覆' : m?.label ?? '待確認',
        color: m?.matched == true ? AppColors.good : null,
        onTap: tap,
      );
    });
    if (!mounted || picked == null || _check != v) return;
    if (_canEdit && v.markFor(picked) == null && items[picked.id]?.matched != true) {
      _jumpToCard(picked.id);
    } else if (items[picked.id] != null) {
      await _review(v, items[picked.id]!);
    }
  }

  bool _thisMonth(DateTime d) => d.year == _month.year && d.month == _month.month;

  List<VendorCheckRow> _candidates(VendorCheck v, VendorCheckLine l) {
    if (!_thisMonth(l.date) || v.waits.contains(l.row) ||
        v.rows.any((b) => v.linkFor(b)?.row == l.row)) return [];
    final reserved = <String>{
      for (final m in [..._result!.matched, ..._result!.waiting]) if (m.book != null) m.book!.id,
    };
    final candidates = _ordered(v).where((b) =>
        b.cents == l.cents && _thisMonth(b.day) && !reserved.contains(b.id) &&
        v.linkFor(b) == null && (v.markFor(b)?.status ?? 'ok') == 'ok').toList();
    return [...candidates.where((b) => b.day == l.date), ...candidates.where((b) => b.day != l.date)];
  }

  Future<void> _link(VendorCheck v, VendorCheckLine l, List<VendorCheckRow> candidates) async {
    final picked = await _choose('選擇同額進貨', candidates, _query, (b, tap) => _slipRow(
      date: b.day, number: b.slip, cents: b.cents,
      caption: b.day == l.date ? '同日同額' : '同額，日期不同', onTap: tap,
    ));
    if (!mounted || picked == null || _check != v || !_canEdit) return;
    final data = await _edit(_EntryKind.link, row: picked, line: l);
    if (mounted && data != null) {
      await _write(v, 'link', data, '已確認是同一筆', after: _undo.clear);
    }
  }

  Future<void> _purchase(VendorCheck v, VendorCheckMatch m, {required bool add}) async {
    final l = m.line;
    final e = m.extra;
    if (add) {
      final day = l?.date ?? e!.date;
      final no = l?.number ?? e!.number;
      final cents = l?.cents ?? e!.cents;
      final same = v.rows.where((b) => b.day == day && b.cents == cents).length;
      final alternatives = _groups.candidates(m);
      final go = await _ask(alternatives.isEmpty ? '已確認這筆交易？' : '確定是不同的單據？', '開啟進貨草稿', [
        Text(v.vendor, style: _heading),
        _gap,
        _pair('日期', dateText(day)),
        _pair('單號', _slipNo(no)),
        _pair('金額', _cash(cents)),
        _gap,
        if (same > 0) ...[_hint('已有 $same 筆同日同額進貨，請先排除重複登記。', color: AppColors.warn), _gap],
        if (alternatives.isNotEmpty) ...[
          _hint('掌燈同日另有 ${alternatives.length} 筆金額不同的進貨。只在確定是不同交易時補登。', color: AppColors.warn),
          _gap,
        ],
        Text(cents < 0 ? '請確認退貨或折讓已發生，且未重複登記。' : '請確認已收貨，並查過重複登記、跨期與退貨。'),
        _gap,
        _hint('進貨表單儲存後才會入帳。'),
      ]);
      if (!go || !mounted || _check != v || !_canEdit) return;
    }
    final changed = await openCheckPurchase(context, widget.membership, _month, v.vendor,
      expected: v,
      id: add ? null : m.book!.id,
      date: add ? l?.date ?? e!.date : null,
      number: add ? l?.number ?? e!.number : null,
      cents: add ? l?.cents ?? e!.cents : null,
      initialLineId: !add ? null : l == null ? 'paper:${e!.id}' : 'file:${v.statement!.fingerprint}:${l.row}',
    );
    if (!mounted || v != _check || !changed) return;
    await _load();
    if (mounted && e != null && _error == null) {
      showMessage(context, '已重讀進貨，請核對新增的單據，再解除多出的紙本。', top: true);
    }
  }

  Future<void> _review(VendorCheck v, VendorCheckMatch m) async {
    final l = m.line;
    final b = m.book;
    final e = m.extra;
    final mark = b == null ? null : v.markFor(b);
    final link = b == null ? null : v.linkFor(b);
    final waiting = l != null && v.waits.contains(l.row);
    final candidates = l != null && !m.matched && !m.waiting ? _candidates(v, l) : <VendorCheckRow>[];
    final external = l != null || e != null;
    final number = normalizeVendorNumber(l?.number ?? e?.number);
    final sameNumber = external && number.isNotEmpty && v.rows.any((row) => row.normalized == number);
    final possible = e == null ? <VendorCheckRow>[] : v.rows.where((row) =>
        number.isNotEmpty && row.normalized == number || row.cents == e.cents && row.day == e.date).toList();
    final canAdd = external && b == null && !sameNumber && !m.waiting && _thisMonth(l?.date ?? e!.date);
    final alternatives = _groups.candidates(m);
    final title = alternatives.isNotEmpty ? '同日進貨，請先比對'
        : m.type == 'lineOnly' ? '未找到對應進貨'
        : m.type == 'bookOnly' ? '未找到對應帳單' : m.label;
    final chosen = await _sheet<String>(context, title, (sheet) {
      Widget option(String action, String title, {bool main = false}) => Padding(
        padding: const EdgeInsets.only(top: 10),
        child: _button(title, () => Navigator.pop(sheet, action),
            key: ValueKey('vendor-check-review-$action'), primary: main),
      );
      return [
        _hint('${v.vendor}・${_monthName(_month)}'),
        if (l != null) ...[
          _gap,
          Text('電子帳單・${l.sourceLabel}', style: _heading),
          _hint(v.statement!.filename),
          _slipRow(date: l.date, number: l.number, cents: l.cents, caption: '廠商請款'),
        ],
        if (l != null && alternatives.isNotEmpty) ...[
          _hint('同日有 ${alternatives.length} 筆進貨金額不同。點選進貨查看原單，不會自動合併。', color: AppColors.warn),
          for (final other in alternatives.take(3))
            _slipRow(
              key: ValueKey('vendor-check-compare-${other.id}'),
              date: other.day, number: other.slip, cents: other.cents,
              caption: '掌燈進貨・廠商${l.cents > other.cents ? "多" : "少"}列 ${_cash((l.cents - other.cents).abs())}',
              onTap: () => Navigator.pop(sheet, 'see:${other.id}'),
            ),
          if (alternatives.length > 3) option('allDay', '查看同日所有候選'),
        ],
        if (e != null) ...[
          _slipRow(date: e.date, number: e.number, cents: e.cents, caption: '手上的紙本'),
          if (e.note.isNotEmpty) Text(e.note),
          if (possible.isNotEmpty) ...[
            _gap,
            _hint('掌燈有 ${possible.length} 筆同號或同日同額的進貨，請先核對。', color: AppColors.warn),
            for (final candidate in possible.take(3))
              _slipRow(date: candidate.day, number: candidate.slip, cents: candidate.cents, caption: '掌燈進貨',
                  onTap: () => Navigator.pop(sheet, 'see:${candidate.id}')),
          ],
        ],
        if (b != null) ...[
          _gap,
          Text('掌燈進貨', style: _heading),
          _slipRow(date: b.day, number: b.slip, cents: b.cents, caption: b.source == 'import' ? '日報表' : '已登記'),
          if (l != null && b.cents != l.cents)
            _pair(l.cents > b.cents ? '廠商多列' : '掌燈多列', _cash((l.cents - b.cents).abs()), color: AppColors.warn),
          if (mark != null && mark.note.isNotEmpty) _pair('紙本註記', mark.note),
          if (mark?.status == 'ok') _pair('紙本註記', '已核對相符'),
          if (link != null) _pair('確認原因', link.note),
          _gap,
          _photo(sheet, b.photo),
          if (b.source != 'app' && !m.matched) ...[_gap, _hint('請回原始來源更正這筆進貨，再重讀本頁。')],
        ],
        _gap,
        if (m.type == 'bookOnly') _hint('請查上期、下期與退貨紀錄，或請廠商核對是否漏列。'),
        if (m.type == 'crossPeriod') _hint('日期不在本期，請回原單或帳單查明歸屬月份。'),
        if (sameNumber && b == null && e == null) _hint('已有相同單號，請先核對原進貨。', color: AppColors.warn),
        if (_canEdit) ...[
          if (candidates.isNotEmpty)
            option('link', '核對同額進貨（${candidates.length} 筆）', main: true),
          if (link != null) option('unlink', '取消人工連結'),
          if (b != null && (l == null || mark != null || m.matched))
            option('paper', '重新核對紙本'),
          if (b != null && mark != null && mark.status != 'ok' && mark.status != 'waiting')
            option('clear', '差異已處理，清除紙本註記'),
          if (b != null && b.source == 'app' && !m.matched) option('edit', '查看或更正原進貨'),
          if (canAdd) option('add', alternatives.isEmpty ? '開啟補登草稿' : '分開處理，準備補登'),
          if (e != null) ...[
            option('waitExtra', m.waiting ? '已收到回覆，繼續核對' : '先標成待廠商回覆'),
            option('remove', '已確認，解除這張差異'),
          ],
          if (l != null && !m.matched) ...[
            if (waiting || mark?.status != 'waiting') option('wait', waiting ? '已收到回覆，繼續核對' : '先標成待廠商回覆'),
            option('replace', '換更正版帳單'),
          ],
          if (b != null && !m.matched && !waiting && (l == null || mark?.status == 'waiting'))
            option('waitBook', mark?.status == 'waiting' ? '已收到回覆，重新核對進貨' : '先標成待廠商回覆'),
          if (!m.matched) ...[_gap, _hint('待回覆只記在店內，不會發信。')],
        ],
      ];
    });
    if (!mounted || chosen == null || v != _check) return;
    if (chosen == 'allDay' || chosen.startsWith('see:')) {
      final id = chosen == 'allDay' ? (await _choose('選擇當日進貨', alternatives, _query,
          (b, tap) => _slipRow(date: b.day, number: b.slip, cents: b.cents, caption: '掌燈進貨', onTap: tap)))?.id
          : chosen.substring(4);
      if (id == null || !mounted || v != _check) return;
      final row = [..._result!.issues, ..._result!.matched].where((i) => i.book?.id == id).firstOrNull;
      if (row != null) await _review(v, row);
      return;
    }
    if (!_canEdit) return;
    switch (chosen) {
      case 'paper':
        _jumpToCard(b!.id);
      case 'edit':
        await _purchase(v, m, add: false);
      case 'add':
        await _purchase(v, m, add: true);
      case 'replace':
        await _import(v);
      case 'wait':
        await _write(v, 'wait', {'row': l!.row, 'waiting': !waiting},
            waiting ? '已取消待回覆，請核對最新結果' : '已記為待回覆，未發送郵件');
      case 'waitExtra':
        await _write(v, 'wait_extra', {'id': e!.id, 'waiting': !m.waiting},
            m.waiting ? '請重新核對這張紙本' : '已記為待回覆，未發送郵件');
      case 'waitBook':
        final resume = mark?.status == 'waiting';
        final note = mark?.note ?? '';
        final status = !resume ? 'waiting' : note.isNotEmpty ? 'issue' : 'clear';
        await _write(v, 'mark', {'id': b!.id, 'status': status, 'note': note},
            resume ? '請重新核對這張' : '已記為待回覆，未發送郵件', after: _undo.clear);
      case 'clear':
        await _write(v, 'mark', {'id': b!.id, 'status': 'clear', 'note': ''}, '已清除紙本註記，請重新核對', after: _undo.clear);
      case 'link':
        await _link(v, l!, candidates);
      case 'unlink':
        final go = await _ask('取消這筆人工連結？', '取消連結', [
          const Text('取消後會重新比對，不會改動帳單或進貨。'),
        ]);
        if (mounted && go) await _write(v, 'unlink', {'id': b!.id}, '已取消人工連結', after: _undo.clear);
      case 'remove':
        final go = await _ask('已經查明這張紙本？', '解除差異', [
          _pair('單號', _slipNo(e!.number)), _pair('金額', _cash(e.cents)),
          _gap,
          const Text('請確認這筆已經登記、重複或不屬於本期。移除差異不會變更原進貨。'),
        ]);
        if (mounted && go) await _write(v, 'remove_extra', {'id': e.id}, '已解除這張紙本差異');
    }
  }
}
