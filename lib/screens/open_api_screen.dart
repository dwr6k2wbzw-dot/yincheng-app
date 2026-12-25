import 'package:yincheng_ops/zg_now.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/models.dart';
import '../data/open_api.dart';
import '../services/clock.dart';
import '../theme.dart';
import '../widgets/format.dart';

part 'open_api_forms.dart';

typedef _Json = Map<String, dynamic>;

const _scopes = {
  'revenue:read': ('讀取每日營收', '查指定營業日的淨營收。'),
  'purchases:read': ('讀取進貨月總額', '查指定成本月份的金額和筆數。'),
  'pos:write': ('送入 POS 日報', '送出金額供核對，不會改帳。'),
};

const _label = TextStyle(fontSize: AppType.title, fontWeight: AppFont.heading);
const _gap = SizedBox(height: 12);
const _space = SizedBox(height: 20);

Widget _note(String message, {Color? color}) =>
    Text(message, style: TextStyle(fontSize: AppType.small, height: 1.5, color: color ?? AppColors.muted));

String _date(dynamic value, {bool time = true}) {
  if (value == null) return '—';
  final parsed = DateTime.tryParse(value.toString());
  if (parsed == null) return '—';
  final d = time ? toTaipei(parsed) : parsed;
  String two(int n) => n.toString().padLeft(2, '0');
  final day = '${d.year}/${two(d.month)}/${two(d.day)}';
  return time ? '$day ${two(d.hour)}:${two(d.minute)}' : day;
}

String _error(Object e) => e is OpenApiError ? e.toString() : '暫時無法連線，請再試一次。';

bool _active(_Json row) =>
    row['revoked_at'] == null && (DateTime.tryParse('${row['expires_at']}')?.isAfter(zgNow()) ?? false);

/// 還有幾天到期（不到一天算 1 天）；讀不到算很久
int openApiDaysLeft(Object? expiresAt, {DateTime? now}) {
  final t = DateTime.tryParse('$expiresAt');
  return t == null ? 999 : (t.difference(now ?? zgNow()).inMinutes / 1440).ceil();
}

/// 老闆管理單店對外串接。換店或失去權限時，連同一次性憑證與編輯中的網址一起卸載。
class OpenApiScreen extends StatelessWidget {
  const OpenApiScreen({super.key, required this.membership, this.client});
  final Membership membership;
  final OpenApiClient? client;

  @override
  Widget build(BuildContext context) {
    if (membership.role != Role.owner) {
      return Scaffold(
        appBar: AppBar(title: const Text('開放平台')),
        body: const Center(child: Text('只有本店老闆能管理串接。')),
      );
    }
    return _Console(key: ValueKey(membership.storeId), membership: membership, client: client);
  }
}

class _Console extends StatefulWidget {
  const _Console({super.key, required this.membership, required this.client});
  final Membership membership;
  final OpenApiClient? client;

  @override
  State<_Console> createState() => _ConsoleState();
}

class _ConsoleState extends State<_Console> with WidgetsBindingObserver {
  late final _api = widget.client ?? OpenApiClient.forApp(widget.membership);
  _Json? _data;
  _Json? _hook;
  String? _problem;
  bool _busy = false;
  bool _loading = true;
  int _version = 0;
  int _page = 0;
  bool? _formIsHook;
  DialogRoute<bool>? _pendingDialog;

  List<_Json> _rows(String key) => (_data![key] as List).cast<_Json>();
  bool get _enabled => _data?['enabled'] == true;
  bool get _blocked => _busy || _loading;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    // 轉店、登出與降權時原頁會卸載。若確認框仍在最上層，僅移除這一個路由，
    // 以免留著前一家店的金鑰名稱或日報金額，也不誤關新頁面。
    final dialog = _pendingDialog;
    if (dialog != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (dialog.isActive) dialog.navigator?.removeRoute(dialog);
      });
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_busy && _formIsHook == null) _load();
  }

  Future<void> _load({bool refreshHook = true}) async {
    final request = ++_version;
    setState(() => _loading = true);
    try {
      final data = await _api.overview();
      if (!mounted || request != _version) return;
      // Webhook 有獨立的開通時程，讀不到狀態仍須能立即撤銷金鑰。
      _Json? hook = _hook;
      if (refreshHook) {
        try {
          hook = await _api.hookStatus();
        } catch (_) {
          hook = null;
        }
      }
      if (!mounted || request != _version) return;
      setState(() {
        _data = data;
        _problem = null;
        _hook = hook;
      });
    } catch (e) {
      if (!mounted || request != _version) return;
      setState(() {
        _data = null;
        _hook = null;
        _problem = _error(e);
      });
    } finally {
      if (mounted && request == _version) setState(() => _loading = false);
    }
  }

  void _notify(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _confirm(String prompt, String explanation, String action, Future<_Json> Function() operation,
      {bool danger = false, ({String id, num? actual})? report}) async {
    if (_blocked) return;
    setState(() => _busy = true);
    try {
      final dialog = DialogRoute<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(prompt),
          content: Text(explanation),
          scrollable: true,
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
            FilledButton(
              key: const Key('open-api-confirm'),
              style:
                  danger ? FilledButton.styleFrom(backgroundColor: AppColors.bad, foregroundColor: AppColors.bg) : null,
              onPressed: () => Navigator.pop(c, true),
              child: Text(action),
            ),
          ],
        ),
      );
      _pendingDialog = dialog;
      final confirmed = await Navigator.of(context).push(dialog);
      _pendingDialog = null;
      if (confirmed != true || !mounted) return;
      if (report != null) {
        // 對話框開著時可能有人改帳。先更新畫面，送出時仍由後端比對原先的金額。
        await _load(refreshHook: false);
        if (!mounted || !_enabled) return;
        final current = _rows('reports').where((r) => r['id'] == report.id).firstOrNull;
        if (current == null || !current.containsKey('actual')) {
          _notify('目前清單找不到這筆日報，請確認處理狀態。');
          return;
        }
        if (current['actual'] != report.actual) {
          _notify(OpenApiError.staleReport.message);
          return;
        }
      }
      setState(() => _loading = true);
      String result;
      try {
        await operation();
        result = '已$action';
      } catch (e) {
        result = _error(e);
      }
      if (!mounted) return;
      await _load(refreshHook: report == null);
      if (mounted) _notify(result);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _edit(bool hook) {
    if (!_blocked && _enabled) setState(() => _formIsHook = hook);
  }

  @override
  Widget build(BuildContext context) {
    final hookForm = _formIsHook;
    if (hookForm != null) {
      return _Editor(
        api: _api,
        store: widget.membership.storeName,
        hook: hookForm,
        replacing: _hook?['enabled'] == true,
        close: () {
          setState(() => _formIsHook = null);
          _load();
        },
      );
    }
    final data = _data;
    final count = data == null ? 0 : _rows('reports').length;
    return Scaffold(
      appBar: AppBar(
        title: const Text('開放平台'),
        actions: [
          IconButton(
              key: const Key('open-api-refresh'),
              onPressed: _blocked ? null : _load,
              tooltip: '重新整理',
              icon: const Icon(Icons.refresh_rounded)),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: data == null
                ? _loading
                    ? const Center(child: CircularProgressIndicator())
                    : ListView(padding: const EdgeInsets.all(24), children: [
                        const Text('無法讀取串接資訊', style: _label),
                        _gap,
                        _note(_problem!),
                        _space,
                        OutlinedButton(onPressed: _load, child: const Text('再試一次')),
                      ])
                : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    _Tabs(page: _page, count: count, select: (i) => setState(() => _page = i)),
                    if (_loading) const LinearProgressIndicator(minHeight: 2) else const SizedBox(height: 2),
                    Expanded(
                      child: RefreshIndicator(
                        onRefresh: () async {
                          if (!_blocked) await _load();
                        },
                        child: ListView(
                          key: ValueKey('open-api-page-$_page'),
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.fromLTRB(18, 16, 18, 36),
                          children: [
                            Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, runSpacing: 6, children: [
                              _note(widget.membership.storeName, color: AppColors.text),
                              if (_api.demo) _note('示範模式・不會對外連線', color: AppColors.primary),
                            ]),
                            _gap,
                            if (!_enabled) ...[
                              _note('本店目前無法對外串接，仍可撤銷金鑰或關閉通知。', color: AppColors.warn),
                              _gap,
                            ],
                            if (_page == 0) ..._keys() else if (_page == 1) ..._reports() else ..._logs(),
                          ],
                        ),
                      ),
                    ),
                  ]),
          ),
        ),
      ),
    );
  }

  List<Widget> _keys() {
    final keys = _rows('keys');
    final active = keys.where(_active).length;
    return [
      DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          border: Border.all(color: AppColors.primary.withValues(alpha: .36)),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color.alphaBlend(AppColors.primary.withValues(alpha: .12), AppColors.card), AppColors.card],
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                _note(_enabled ? '使用中的金鑰' : '未到期的金鑰', color: AppColors.primary),
                const SizedBox(height: 4),
                Text.rich(TextSpan(children: [
                  TextSpan(
                      text: '$active', style: const TextStyle(fontSize: 36, fontWeight: FontWeight.w400, height: 1.15)),
                  TextSpan(text: '  /  5 組', style: TextStyle(fontSize: AppType.body, color: AppColors.muted)),
                ])),
              ])),
              Icon(Icons.key_outlined, size: 58, color: AppColors.primary.withValues(alpha: .65)),
            ]),
            _gap,
            _note(active >= 5 ? '已達上限，先撤銷不再使用的金鑰。' : '一個外部系統用一組金鑰，只開放它需要的資料。', color: AppColors.text),
            _gap,
            FilledButton.icon(
              key: const Key('open-api-add'),
              onPressed: _enabled && !_blocked && active < 5 ? () => _edit(false) : null,
              icon: const Icon(Icons.add_rounded, size: 20),
              label: const Text('新增 API 金鑰'),
            ),
          ]),
        ),
      ),
      _space,
      for (final k in keys) ...[_keyRow(k), const Divider(height: 28)],
      _Endpoint(api: _api),
    ];
  }

  Widget _keyRow(_Json k) {
    final active = _active(k);
    final revoked = k['revoked_at'] != null;
    final name = '${k['name']}';
    final id = k['id'] as String;
    final suffix = '•••• ${k['suffix']}';
    final left = openApiDaysLeft(k['expires_at']), soon = active && left <= 7;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text(name, style: _label)),
        const SizedBox(width: 8),
        _note(
            revoked
                ? '已撤銷'
                : !active
                    ? '已到期'
                    : _enabled
                        ? '使用中'
                        : '已暫停',
            color: active && _enabled ? AppColors.good : AppColors.muted),
      ]),
      const SizedBox(height: 6),
      _note('$suffix　每分鐘 ${k['rpm']} 次'),
      _note((k['scopes'] as List).map((s) => _scopes[s]?.$1 ?? '其他權限').join('、'), color: AppColors.text),
      _gap,
      _note(
          revoked
              ? '撤銷　${_date(k['revoked_at'])}'
              : '到期　${_date(k['expires_at'])}${soon ? '，剩 $left 天。到期那一刻串接就會斷掉' : ''}',
          color: soon ? AppColors.warn : null),
      _note('上次使用　${k['last_used_at'] == null ? '尚未使用' : _date(k['last_used_at'])}'),
      if (active)
        Wrap(alignment: WrapAlignment.end, children: [
          TextButton.icon(
            key: Key('open-api-revoke-$id'),
            style: TextButton.styleFrom(foregroundColor: AppColors.bad),
            onPressed: _blocked
                ? null
                : () => _confirm(
                    '撤銷「$name」？', '金鑰 $suffix 會立即失效，這個系統將停止存取本店。要再使用需建立新金鑰。', '撤銷金鑰', () => _api.revoke(id),
                    danger: true),
            icon: const Icon(Icons.link_off, size: 18),
            label: const Text('撤銷金鑰'),
          ),
          TextButton.icon(
            key: Key('open-api-extend-$id'),
            onPressed: _blocked || !_enabled
                ? null
                : () => _confirm(
                    '「$name」再用 90 天？',
                    '從今天算起，到 ${_date(zgNow().add(const Duration(days: 90)).toIso8601String()).split(' ').first} 才到期。金鑰不變，對方不用改設定。',
                    '延長 90 天',
                    () => _api.extend(id)),
            icon: const Icon(Icons.update_rounded, size: 18),
            label: const Text('延長 90 天'),
          ),
        ]),
    ]);
  }

  List<Widget> _reports() {
    final reports = _rows('reports');
    final hook = _hook;
    final sending = hook?['enabled'] == true;
    final code = hook?['last_status'] as int?;
    final needsReset = hook?['needs_reset'] == true;
    final notice = needsReset
        ? '通知已暫停，請重新設定網址'
        : hook?['config_error'] == true
            ? '通知設定暫時無法讀取，稍後會自動重試'
            : null;
    final status = hook == null
        ? '暫時讀不到通知設定'
        : sending
            ? '${hook['host']}・${hook['pending']} 筆待送'
            : '未開啟';
    return [
      ExpansionTile(
        key: const Key('open-api-hook-toggle'),
        tilePadding: EdgeInsets.zero,
        childrenPadding: const EdgeInsets.only(bottom: 12),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        title: const Text('Webhook 事件通知', style: _label),
        subtitle: notice == null ? _note(status) : _note(notice, color: AppColors.warn),
        children: [
          _note('收到 POS 日報或更新日營收時，通知指定的外部系統。只送出事件代號、類型、日期和時間。'),
          _gap,
          if (sending) ...[
            if (notice != null) ...[
              if (needsReset)
                _note('${hook?['host']}・重新設定後只會傳送新通知，先前未送出的通知不會補送。')
              else
                _note(status),
              if (!needsReset && hook?['retry_at'] != null) _note('下次重試　${_date(hook?['retry_at'])}'),
            ] else
              _note(code == null
                  ? '尚未傳送'
                  : '${_date(hook?['last_at'])}　${code == 0 ? '連線失敗' : code >= 200 && code < 300 ? '送達' : '未送達（$code）'}'),
            _gap,
          ],
          if (hook == null)
            OutlinedButton(onPressed: _blocked ? null : _load, child: const Text('重新讀取'))
          else ...[
            OutlinedButton(
              key: const Key('open-api-hook'),
              onPressed: _blocked || !_enabled ? null : () => _edit(true),
              child: Text(needsReset ? '重新設定網址' : sending ? '更換通知網址' : '設定通知網址'),
            ),
            if (sending)
              TextButton(
                key: const Key('open-api-hook-remove'),
                style: TextButton.styleFrom(foregroundColor: AppColors.bad),
                onPressed: _blocked
                    ? null
                    : () => _confirm('關閉事件通知？', '將移除 ${hook['host']} 的設定，並取消尚未送出的通知。', '關閉通知', () => _api.hookSet(null),
                        danger: true),
                child: const Text('關閉通知'),
              ),
          ],
        ],
      ),
      _space,
      Text('待核對日報　${reports.length} 筆', style: _label),
      const SizedBox(height: 6),
      _note('淨營收含活動收入，已扣除手記與跨日退款。核對或忽略只會移出清單，不會變更帳務。'),
      if (reports.length == 100) _note('這裡先顯示最新 100 筆。處理後會補上較早的日報。'),
      _space,
      if (reports.isEmpty) _note('目前沒有待核對的日報。'),
      for (final r in reports) ...[_report(r), const Divider(height: 32)],
    ];
  }

  Widget _report(_Json item) {
    final id = item['id'] as String;
    final date = _date(item['biz_date'], time: false);
    final amount = item['amount'] as num;
    final actual = item['actual'] as num?;
    final diff = actual == null ? null : ((amount * 100).round() - (actual * 100).round()) / 100;
    final difference = diff == null
        ? '掌燈尚無當日營收'
        : diff == 0
            ? '金額相符'
            : 'POS ${diff > 0 ? '多' : '少'} ${ntdExact(diff.abs())}';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(alignment: WrapAlignment.spaceBetween, runSpacing: 6, spacing: 8, children: [
        Text(date, style: _label),
        Text(difference,
            style: TextStyle(fontWeight: AppFont.heading, color: diff == 0 ? AppColors.good : AppColors.warn)),
      ]),
      const SizedBox(height: 6),
      _note('${item['key_name']} · ${_date(item['created_at'])} 收到'),
      _gap,
      Wrap(spacing: 24, runSpacing: 8, children: [
        for (final (label, value) in [('POS 日報', amount), ('掌燈營收', actual)])
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _note(label),
            Text(value == null ? '—' : ntdExact(value),
                style: const TextStyle(fontSize: AppType.heading, fontFeatures: tabular)),
          ]),
      ]),
      _gap,
      Wrap(spacing: 8, alignment: WrapAlignment.end, children: [
        for (final (decision, label) in [('ignored', '忽略'), ('checked', '完成核對')])
          TextButton(
            key: Key('open-api-$decision-$id'),
            style: TextButton.styleFrom(foregroundColor: decision == 'ignored' ? AppColors.muted : AppColors.primary),
            onPressed: _blocked || !_enabled
                ? null
                : () => _confirm(
                    '$label $date 的日報？',
                    '$difference。這筆日報會移出待核對清單，不會修改掌燈的營收。',
                    label,
                    () => _api.review(id, decision, actual),
                    report: (id: id, actual: actual),
                  ),
            child: Text(label),
          ),
      ]),
    ]);
  }

  List<Widget> _logs() {
    final logs = _rows('logs');
    return [
      const Text('最近的 API 使用紀錄', style: _label),
      const SizedBox(height: 6),
      _note('顯示最近 50 筆，採台灣時間。'),
      _space,
      if (logs.isEmpty) _note('還沒有使用紀錄。'),
      for (final log in logs) ...[
        _log(log),
        const Divider(height: 26),
      ],
    ];
  }

  Widget _log(_Json row) {
    final status = row['status'] as int;
    final ok = status >= 200 && status < 300;
    final result = const {
          400: '格式錯誤',
          401: '金鑰失效',
          403: '權限不足',
          409: '內容衝突',
          429: '超過上限',
          503: '暫停服務',
        }[status] ??
        (ok ? '成功' : '失敗');
    final action = row['action'];
    final label = _scopes[action]?.$1 ??
        const {
          'issue': '新增金鑰',
          'revoke': '撤銷金鑰',
          'extend': '延長金鑰',
          'checked': '完成核對',
          'ignored': '忽略日報',
          'unpilot': '停止串接',
          'invalid': '無效的要求',
        }[action] ??
        '管理串接';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(alignment: WrapAlignment.spaceBetween, spacing: 10, runSpacing: 6, children: [
        Text(label, style: const TextStyle(fontSize: AppType.body, fontWeight: AppFont.heading)),
        _note('$result · $status', color: ok ? AppColors.good : AppColors.warn),
      ]),
      const SizedBox(height: 4),
      _note('${row['key_name'] ?? '本店'} · ${_date(row['created_at'])}'),
    ]);
  }
}

class _Tabs extends StatelessWidget {
  const _Tabs({required this.page, required this.count, required this.select});
  final int page;
  final int count;
  final ValueChanged<int> select;
  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
        child: Row(children: [
          for (final (i, (name, key)) in [('金鑰', 'keys'), ('POS 日報', 'pos'), ('使用紀錄', 'logs')].indexed)
            Expanded(
                child: Semantics(
              selected: page == i,
              child: TextButton(
                key: Key('open-api-tab-$key'),
                onPressed: () => select(i),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  foregroundColor: page == i ? AppColors.primary : AppColors.muted,
                ),
                child: Container(
                  alignment: Alignment.center,
                  constraints: const BoxConstraints(minHeight: 46),
                  decoration: BoxDecoration(
                      border: Border(
                          bottom: BorderSide(
                    width: 2,
                    color: page == i ? AppColors.primary : Colors.transparent,
                  ))),
                  child: Text(i == 1 && count > 0 ? '$name ($count)' : name, textAlign: TextAlign.center),
                ),
              ),
            )),
        ]),
      );
}
