part of 'open_api_screen.dart';

/// 編輯與單次顯示都留在原頁，返回時直接釋放完整金鑰與通知網址。
class _Editor extends StatefulWidget {
  const _Editor(
      {required this.api, required this.store, required this.hook, required this.replacing, required this.close});
  final OpenApiClient api;
  final String store;
  final bool hook;
  final bool replacing;
  final VoidCallback close;

  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> with WidgetsBindingObserver {
  final _input = TextEditingController();
  final _scopesPicked = <String>{};
  int _days = 30;
  int _rpm = 30;
  bool _sending = false;
  bool _reveal = false;
  bool _showValidation = false;
  String? _secret;
  String? _failure;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && _reveal) setState(() => _reveal = false);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _input.dispose();
    super.dispose();
  }

  String? get _inputError {
    final s = _input.text.trim();
    if (widget.hook) {
      if (widget.api.demo && s == OpenApiClient.demoHookUrl) return null;
      final u = Uri.tryParse(s);
      if (u == null ||
          u.scheme != 'https' ||
          u.host.isEmpty ||
          u.hasPort ||
          u.hasFragment ||
          u.hasQuery ||
          u.userInfo.isNotEmpty ||
          u.path.length < 2) {
        return '請貼上完整的 HTTPS 通知網址，不含查詢參數。';
      }
      if (!RegExp(r'^(hook\.(eu1|eu2|us1|us2)\.make\.com|hooks\.zapier\.com|[a-z0-9-]+\.app\.n8n\.cloud)$')
          .hasMatch(u.host)) {
        return widget.api.demo ? '請按「填入示範網址」試用，請勿輸入正式網址。' : '目前只支援 Make、Zapier 和 n8n Cloud。';
      }
      return null;
    }
    if (s.isEmpty) return '請填寫串接名稱。';
    if (s.runes.length > 32) return '名稱最多 32 字。';
    return null;
  }

  void _fillDemoHook() {
    if (!widget.api.demo || !widget.hook || _sending) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _input.text = OpenApiClient.demoHookUrl;
      _reveal = false;
      _failure = null;
    });
  }

  Future<void> _save() async {
    if (_sending || _secret != null) return;
    setState(() {
      _showValidation = true;
      _failure = null;
    });
    if (_inputError != null || (!widget.hook && _scopesPicked.isEmpty)) return;
    FocusScope.of(context).unfocus();
    setState(() => _sending = true);
    try {
      final value = _input.text.trim();
      final result = widget.hook
          ? await widget.api.hookSet(value)
          : await widget.api.issue(value, _scopesPicked.toList(), _days, _rpm);
      if (!mounted) return;
      final secret = result[widget.hook ? 'secret' : 'token'] as String?;
      if (secret == null || secret.isEmpty) {
        if (widget.hook && result['ok'] == true) {
          widget.close();
          return;
        }
        throw const FormatException();
      }
      _input.clear();
      setState(() {
        _reveal = false;
        _secret = secret;
      });
    } catch (e) {
      if (mounted) setState(() => _failure = e is OpenApiError ? e.toString() : '無法確認結果，請先返回查看狀態再試。');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final secret = _secret;
    final title = widget.hook ? 'Webhook 事件通知' : '新增 API 金鑰';
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && !_sending) widget.close();
      },
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          leading: secret != null
              ? null
              : IconButton(
                  icon: const Icon(Icons.arrow_back),
                  tooltip: '返回',
                  onPressed: _sending ? null : widget.close,
                ),
          title: Text(secret == null
              ? title
              : widget.hook
                  ? '已設定通知'
                  : '金鑰已建立'),
        ),
        body: SafeArea(
            child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 580),
                  child: ListView(
                    key: ValueKey(secret != null),
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 40),
                    children: [
                      _note('${widget.store}${widget.api.demo ? ' · 示範模式' : ''}', color: AppColors.primary),
                      _gap,
                      if (secret != null)
                        ..._result(secret)
                      else ...[
                        if (widget.hook) ...[
                          const Text('接收 POS 日報和日營收更新', style: _label),
                          _gap,
                          if (widget.api.demo) ...[
                            _note('請勿輸入正式網址。使用下方的示範網址即可試用，不會對外傳送通知。', color: AppColors.text),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton(
                                key: const Key('open-api-fill-demo'),
                                onPressed: _sending ? null : _fillDemoHook,
                                child: const Text('填入示範網址'),
                              ),
                            ),
                          ] else ...[
                            _note('只送出事件代號、類型、日期和時間，不含金額與個資。請使用自己管理的正式接收網址。'),
                            _gap,
                            _note('支援 Make（EU1、EU2、US1、US2）、Zapier 和 n8n Cloud。'),
                          ],
                          if (widget.replacing) ...[
                            _gap,
                            _note('儲存後會取代原先的通知網址與簽章密鑰。', color: AppColors.warn),
                          ],
                          _space,
                        ],
                        TextField(
                          key: const Key('open-api-input'),
                          controller: _input,
                          enabled: !_sending,
                          autocorrect: false,
                          enableSuggestions: false,
                          keyboardType: widget.hook ? TextInputType.url : TextInputType.text,
                          maxLength: widget.hook ? null : 32,
                          obscureText: widget.hook && !_reveal,
                          onChanged: (_) {
                            if (_showValidation) setState(() => _failure = null);
                          },
                          decoration: InputDecoration(
                            labelText: !widget.hook
                                ? '串接名稱'
                                : widget.api.demo
                                    ? '示範 Webhook 網址'
                                    : 'Webhook 網址',
                            hintText: widget.hook ? 'https://…' : '例如：收銀機日報',
                            errorText: _showValidation ? _inputError : null,
                            errorMaxLines: 3,
                            suffixIcon: widget.hook ? _visibility('網址') : null,
                          ),
                        ),
                        if (!widget.hook) ..._choices(),
                        _space,
                        if (_failure != null) ...[
                          Semantics(liveRegion: true, child: _note(_failure!, color: AppColors.bad)),
                          _gap,
                        ],
                        FilledButton(
                          key: const Key('open-api-save'),
                          onPressed: _sending ? null : _save,
                          child: Text(_sending
                              ? '處理中…'
                              : widget.hook
                                  ? (widget.replacing ? '確認更換通知網址' : '啟用事件通知')
                                  : '授權並建立金鑰'),
                        ),
                      ],
                    ],
                  ),
                ))),
      ),
    );
  }

  List<Widget> _choices() => [
        _gap,
        const Text('允許這個系統做什麼？', style: _label),
        const SizedBox(height: 4),
        _note('僅限本店，可複選。未勾選的資料不會開放。'),
        for (final item in _scopes.entries)
          CheckboxListTile(
            key: Key('open-api-${item.key}'),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(item.value.$1, style: const TextStyle(fontSize: AppType.body)),
            subtitle: _note(item.value.$2),
            value: _scopesPicked.contains(item.key),
            onChanged: _sending
                ? null
                : (on) => setState(() {
                      if (on == true) {
                        _scopesPicked.add(item.key);
                      } else {
                        _scopesPicked.remove(item.key);
                      }
                      _failure = null;
                    }),
          ),
        if (_showValidation && _scopesPicked.isEmpty)
          Semantics(liveRegion: true, child: _note('至少勾選一項權限。', color: AppColors.bad)),
        _gap,
        _selector('使用期限', _days, const [7, 30, 90], '天', (v) => _days = v),
        _gap,
        _selector('每分鐘上限', _rpm, const [10, 30, 60], '次', (v) => _rpm = v),
        _gap,
        _note('到期前 7 天會通知你，按一下就能延長 90 天，金鑰不用換。'),
        const SizedBox(height: 4),
        _note('完整金鑰只在建立後顯示一次，請先準備好存放位置。'),
      ];

  Widget _selector(String title, int selected, List<int> options, String unit, ValueChanged<int> onSelect) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: const TextStyle(fontSize: AppType.body, fontWeight: AppFont.heading)),
        const SizedBox(height: 6),
        Wrap(spacing: 8, children: [
          for (final n in options)
            ChoiceChip(
              label: Text('$n $unit',
                  style: const TextStyle(fontFamily: AppFont.cjk, fontFamilyFallback: [AppFont.family])),
              selected: n == selected,
              showCheckmark: false,
              selectedColor: AppColors.primary.withValues(alpha: .18),
              side: BorderSide(color: n == selected ? AppColors.primary : AppColors.line),
              onSelected: _sending ? null : (_) => setState(() => onSelect(n)),
            ),
        ]),
      ]);

  Widget _visibility(String type) => IconButton(
        key: const Key('open-api-reveal'),
        tooltip: _reveal ? '隱藏$type' : '顯示$type',
        onPressed: _sending ? null : () => setState(() => _reveal = !_reveal),
        icon: Icon(_reveal ? Icons.visibility_off_outlined : Icons.visibility_outlined),
      );

  List<Widget> _result(String secret) {
    final type = widget.hook ? '簽章密鑰' : '金鑰';
    return [
      Text('請先保存$type', style: _label),
      _gap,
      _note('離開後無法再查看完整$type。請存進密碼管理工具，不要貼到群組或放進公開網頁。', color: AppColors.warn),
      _space,
      DecoratedBox(
        decoration: BoxDecoration(color: AppColors.cardHigh, borderRadius: BorderRadius.circular(AppRadius.md)),
        child: Padding(
          padding: const EdgeInsets.only(left: 14, top: 8, bottom: 8),
          child: Row(children: [
            Expanded(
                child: _reveal
                    ? SelectableText(secret, key: const Key('open-api-secret'))
                    : const Text('•••• •••• •••• ••••', style: TextStyle(letterSpacing: 1.2))),
            _visibility(type),
          ]),
        ),
      ),
      _gap,
      _Copy(value: secret, label: '複製$type'),
      _space,
      if (!widget.hook) ...[_Endpoint(api: widget.api, granted: Set.unmodifiable(_scopesPicked)), _space],
      FilledButton(key: const Key('open-api-done'), onPressed: widget.close, child: const Text('我已保存，完成')),
    ];
  }
}

class _Endpoint extends StatelessWidget {
  const _Endpoint({required this.api, this.granted});
  final OpenApiClient api;
  // null 代表金鑰總覽的共用文件。發行完成頁只列本次授權。
  final Set<String>? granted;

  bool _includes(String scope) => granted?.contains(scope) ?? true;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('串接網址', style: _label),
        const SizedBox(height: 6),
        _note(api.demo ? '示範金鑰和網址無法連線，請勿填入正式系統。' : '在外部系統使用 Bearer 驗證，請勿把金鑰放進網址。'),
        _gap,
        SelectableText(api.baseUrl, style: const TextStyle(fontSize: AppType.small, height: 1.5)),
        _gap,
        _Copy(value: api.baseUrl, label: '複製串接網址'),
        ExpansionTile(
          title: const Text('給串接人員的說明', style: TextStyle(fontSize: AppType.body)),
          tilePadding: EdgeInsets.zero,
          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _note(granted == null ? '以下列出全部功能，每把金鑰只能使用已授權的項目。' : '這把金鑰僅可使用以下功能。', color: AppColors.text),
            _gap,
            _note('請在請求標頭加上 Authorization: Bearer <金鑰>。'),
            _gap,
            if (_includes('revenue:read')) ...[
              _note('每日淨營收'),
              const SelectableText('GET /revenue?date=YYYY-MM-DD'),
              _note('含活動收入，已扣除手記與跨日退款。'),
              _gap,
            ],
            if (_includes('purchases:read')) ...[
              _note('進貨月總額'),
              const SelectableText('GET /purchases?month=YYYY-MM'),
              _note('依成本月份查詢進貨金額和筆數。'),
              _gap,
            ],
            if (_includes('pos:write')) ...[
              _note('送入 POS 日報'),
              const SelectableText('POST /pos-reports'),
              _note('請送出含活動收入、已扣除手記與跨日退款的淨額。允許負數，最多兩位小數。日期只收今天和以前（台灣時間），還沒到的日子會回 400。'),
              _gap,
              _note('日報採 JSON，請加上 Idempotency-Key 標頭（8 至 80 個英數字、底線或連字號），同一筆重送時沿用。'),
              _gap,
              const SelectableText('{"date":"2026-01-15","amount":12500}'),
            ],
          ],
        ),
      ]);
}

/// 權限拒絕時提供可手動選取的替代方案，不將金鑰放到提示訊息。
class _Copy extends StatefulWidget {
  const _Copy({required this.value, required this.label});
  final String value;
  final String label;
  @override
  State<_Copy> createState() => _CopyState();
}

class _CopyState extends State<_Copy> {
  bool? _copied;
  Future<void> _copy() async {
    try {
      await Clipboard.setData(ClipboardData(text: widget.value));
      if (mounted) setState(() => _copied = true);
    } catch (_) {
      if (mounted) setState(() => _copied = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        OutlinedButton.icon(
          key: Key('open-api-copy-${widget.label}'),
          icon: Icon(_copied == true ? Icons.check : Icons.content_copy, size: 18),
          label: Semantics(liveRegion: true, child: Text(_copied == true ? '已${widget.label}' : widget.label)),
          onPressed: _copy,
        ),
        if (_copied == false) _note('無法複製，請顯示內容後長按選取。', color: AppColors.warn),
      ]);
}
