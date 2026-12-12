import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../data/payroll.dart';
import '../data/repository.dart' show friendlyError;
import '../theme.dart';
import '../widgets/common.dart';

String _num(double v) => v % 1 == 0
    ? v.toStringAsFixed(0)
    : v.toStringAsFixed(v * 10 % 1 == 0 ? 1 : 2);

/// 加班費算法（月薪制）的視窗；按儲存回傳選好的，取消回 null。薪資頁、設定 → 薪資設定共用
Future<({String mode, double rate})?> askPayrollOvertime(
    BuildContext context, PayrollSettings s) async {
  var mode = s.otMode;
  final rate = TextEditingController(text: _num(s.otRate));
  String? err;
  final ok = await showDialog<bool>(
    context: context,
    builder: (d) => StatefulBuilder(
      builder: (d, set) => AlertDialog(
        title: const Text('加班費算法（月薪制）'),
        content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              RadioGroup<String>(
                groupValue: mode,
                onChanged: (v) => set(() => mode = v!),
                child: const Column(children: [
                  RadioListTile(
                      contentPadding: EdgeInsets.zero,
                      value: 'fixed',
                      title: Text('固定時薪')),
                  RadioListTile(
                      contentPadding: EdgeInsets.zero,
                      value: 'lsa',
                      title: Text('依勞基法計算'),
                      subtitle: Text('月薪÷240，每次前 2 小時 ×1.34、第 3 小時起 ×1.67')),
                ]),
              ),
              if (mode == 'fixed')
                TextField(
                    controller: rate,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    onChanged: (_) =>
                        err == null ? null : set(() => err = null),
                    decoration:
                        InputDecoration(labelText: '加班時薪', errorText: err)),
              const SizedBox(height: 8),
              Text('改了之後，還沒發布的月份在薪資頁按「重新帶入」才會照新的算',
                  style: TextStyle(
                      color: AppColors.muted, fontSize: AppType.caption)),
            ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(d, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () {
                final v = double.tryParse(rate.text.trim());
                if (mode == 'fixed' && (v == null || v <= 0)) {
                  set(() => err = '請填大於 0 的數字（例如 200）');
                  return;
                }
                Navigator.pop(d, true);
              },
              child: const Text('儲存')),
        ],
      ),
    ),
  );
  final r = double.tryParse(rate.text.trim());
  if (ok != true || (mode == 'fixed' && (r == null || r <= 0))) return null;
  return (mode: mode, rate: mode == 'fixed' ? r! : s.otRate);
}

/// 薪資單抬頭（公司登記全名）的視窗；按儲存回傳填的（空白＝改回店名），取消回 null
Future<String?> askPayrollCompany(
    BuildContext context, PayrollSettings s) async {
  final c = TextEditingController(text: s.companyName ?? '');
  final ok = await showDialog<bool>(
    context: context,
    builder: (d) => AlertDialog(
      title: const Text('薪資單抬頭'),
      content: TextField(
        controller: c,
        autofocus: true,
        maxLength: 60,
        decoration: const InputDecoration(
            labelText: '公司登記全名',
            hintText: '例如：○○股份有限公司',
            helperText: '請填跟扣繳憑單上一樣的公司全名。留空白＝薪資單抬頭用店名。',
            helperMaxLines: 3),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(d, false), child: const Text('取消')),
        FilledButton(
            onPressed: () => Navigator.pop(d, true), child: const Text('儲存')),
      ],
    ),
  );
  return ok == true ? c.text.trim() : null;
}

/// 設定 → 薪資設定（老闆 2026-12-12：原本要打開某個月的薪資才改得到）。只有老闆
class PayrollSettingsScreen extends StatefulWidget {
  const PayrollSettingsScreen({super.key, required this.membership});
  final Membership membership;

  @override
  State<PayrollSettingsScreen> createState() => _PayrollSettingsScreenState();
}

class _PayrollSettingsScreenState extends State<PayrollSettingsScreen> {
  PayrollSettings? _s;
  Object? _error;
  bool _busy = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_s == null && _error == null) _load();
  }

  Future<void> _load() async {
    try {
      final s = await AppScope.of(context)
          .repo
          .payrollSettings(widget.membership.storeId);
      if (mounted) {
        setState(() {
          _s = s;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _save(Future<void> Function() f, String done) async {
    setState(() => _busy = true);
    try {
      await f();
      if (mounted) showMessage(context, done);
      await _load();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    final repo = AppScope.of(context).repo;
    final store = widget.membership.storeId;
    return Scaffold(
      appBar: AppBar(title: const Text('薪資設定')),
      body: _error != null
          ? ErrorView(
              message: friendlyError(_error!),
              onRetry: () {
                setState(() => _error = null);
                _load();
              })
          : s == null
              ? const Center(child: CircularProgressIndicator())
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                  children: [
                      SectionCard(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Material(type: MaterialType.transparency, child: Column(children: [
                          ListTile(
                            key: const Key('payset-ot'),
                            enabled: !_busy,
                            title: const Text('加班費算法（月薪制）'),
                            subtitle: Text(s.otMode == 'fixed'
                                ? '固定時薪 ${_num(s.otRate)} 元／小時'
                                : '依勞基法（月薪÷240，前 2 小時 ×1.34、之後 ×1.67）'),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () async {
                              final v = await askPayrollOvertime(context, s);
                              if (v == null) return;
                              await _save(
                                  () => repo.setPayrollOvertime(
                                      store, v.mode, v.rate),
                                  '已儲存加班費算法');
                            },
                          ),
                          Divider(height: 1, indent: 16, color: AppColors.line),
                          ListTile(
                            key: const Key('payset-company'),
                            enabled: !_busy,
                            title: const Text('薪資單抬頭'),
                            subtitle: Text(
                                s.companyName ??
                                    '還沒填公司登記全名（現在用店名「${widget.membership.storeName}」）',
                                style: s.companyName == null
                                    ? TextStyle(color: AppColors.warn)
                                    : null),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () async {
                              final name = await askPayrollCompany(context, s);
                              if (name == null) return;
                              await _save(
                                  () => repo.setPayrollCompany(store, name),
                                  name.isEmpty ? '已清掉，薪資單抬頭改回店名' : '已儲存薪資單抬頭');
                            },
                          ),
                        ])),
                      ),
                      const SizedBox(height: 8),
                      const InfoLine(
                        icon: Icons.info_outline,
                        text: '每個人的時薪、月薪在員工資料改',
                        detail: '改了加班費算法，還沒發布的月份在薪資頁按「重新帶入」才會照新的算；已經發布的不會變。',
                      ),
                    ]),
    );
  }
}
