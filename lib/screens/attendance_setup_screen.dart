import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/attendance_setup.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../services/clock.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../data/attendance_settings.dart';
import '../widgets/copy_button.dart';
import '../widgets/retry_online.dart';
import 'attendance_check_screen.dart' show editShiftMarkTimes;
import 'staff_screen.dart';
import 'kiosk_setup_sheet.dart';

/// 打卡設定（ops 0164，公版階段 4；老闆、店長）。新店從零開始用打卡，一步一步做完：
/// 開放打卡 → 店裡的打卡平板 → 每個人的打卡密碼 → 班的時間 → 試打一次卡（老闆 2026-12-12：密碼、App 帳號在「新增員工」就做好，這裡只看）。
/// 每一步做完了沒都從資料庫算（`attendance_setup_status`），點進去就能做。
class AttendanceSetupScreen extends StatefulWidget {
  const AttendanceSetupScreen({super.key, required this.membership, this.embedded = false});
  final Membership membership;

  /// 放在「打卡」那一頁的分頁裡（修改清單 #42）：不另外畫標題列
  final bool embedded;
  @override
  State<AttendanceSetupScreen> createState() => _AttendanceSetupScreenState();
}

class _AttendanceSetupScreenState extends State<AttendanceSetupScreen> {
  AttendanceSetupStatus? _s;
  String? _loadError;
  bool _started = false;
  bool _busy = false;

  Repository get _repo => AppScope.of(context).repo;
  String get _store => widget.membership.storeId;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _load();
    }
  }

  Future<void> _load() async {
    try {
      final s = await _repo.attendanceSetupStatus(_store);
      if (mounted) {
        setState(() {
          _s = s;
          _loadError = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _loadError = friendlyError(e));
    }
  }

  Future<void> _run(Future<void> Function() f) async {
    setState(() => _busy = true);
    try {
      await f();
    } catch (e) {
      if (mounted) showMessage(context, friendlyError(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    await _load();
  }

  Future<void> _enable() => _run(() async {
        await _repo.attendanceSetupEnable(_store);
        if (mounted) showMessage(context, '打卡打開了');
      });

  Future<void> _kiosk() async {
    if (await showKioskSetup(context, widget.membership)) await _load();
  }

  /// 開放打卡只有這一個開關（老闆 2026-12-12）：打開直接開；關掉先問
  Future<void> _toggle(bool on) async {
    if (on) {
      await _enable();
      notifyAttendanceSettingsSaved(_store);
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('關掉打卡？'),
        content: const Text('關掉之後員工不能打卡、不能申請補登；已經打的卡和紀錄都會留著。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('關掉')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _run(() async {
      await _repo.saveAttendanceSettings(_store, {'enabled': false});
      notifyAttendanceSettingsSaved(_store);
      if (mounted) showMessage(context, '打卡關掉了');
    });
  }

  Future<void> _times() async {
    final changed = await editShiftMarkTimes(context, _store);
    if (changed) await _load();
  }

  /// 還沒有密碼的人一次產生（老闆 2026-12-12「打卡設定簡單」）：一人一組，結果只顯示這一次
  Future<void> _pinsAll(List<SetupPerson> people) async {
    final done = <(String, String)>[];
    final failed = <String>[];
    setState(() => _busy = true);
    try {
      for (final p in people) {
        try {
          final r = await _repo.pinSet(p.id, null);
          if (r.ok && r.pin != null) {
            done.add((p.name, r.pin!));
          } else {
            failed.add('${p.name}（${r.message}）');
          }
        } catch (e) {
          failed.add('${p.name}（${friendlyError(e)}）');
        }
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted) return;
    final text = [for (final (n, pin) in done) '$n：$pin'].join('\n');
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('打卡密碼產生好了'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final (n, pin) in done)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(children: [
                  Expanded(child: Text(n)),
                  SelectableText(pin,
                      style: const TextStyle(fontSize: AppType.title, fontWeight: AppFont.figure, letterSpacing: 4)),
                ]),
              ),
            if (failed.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text('沒產生到：${failed.join('、')}', style: TextStyle(color: AppColors.warn, fontSize: AppType.small)),
            ],
            const SizedBox(height: 8),
            Text('只顯示這一次。複製下來，個別傳給每個人。',
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
          ]),
        ),
        actions: [
          if (done.isNotEmpty) CopyButton(text: text, label: '複製全部'),
          FilledButton(onPressed: () => Navigator.pop(c), child: const Text('好了')),
        ],
      ),
    );
    await _load();
  }

  void _staff(Membership staff) => Navigator.of(context)
      .push(MaterialPageRoute(builder: (_) => StaffScreen(membership: staff)))
      .then((_) => _load());

  // 已經有進度、重新整理失敗時（例如設完密碼、產生邀請碼之後）：照樣顯示上一次的進度，
  // 上面標出「這不是最新的」和重試（Codex：原本這種失敗看不到）
  Widget _staleBanner(String message) => Semantics(
        liveRegion: true,
        child: Container(
          key: const Key('setup_stale_banner'),
          padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
          decoration: BoxDecoration(
            color: AppColors.bad.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.bad.withValues(alpha: 0.5)),
          ),
          child: Row(
            children: [
              Icon(Icons.error_outline, size: 20, color: AppColors.bad),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '沒有更新到最新的進度：$message',
                  style: const TextStyle(fontSize: 13.5, height: 1.4),
                ),
              ),
              TextButton(
                onPressed: _busy ? null : _load,
                style: TextButton.styleFrom(minimumSize: const Size(64, 44)),
                child: const Text('重試'),
              ),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final s = _s;
    final body = _body(s);
    if (widget.embedded) return body;
    return Scaffold(appBar: AppBar(title: const Text('打卡開始使用')), body: body);
  }

  Widget _body(AttendanceSetupStatus? s) => s == null
          ? (_loadError != null
              ? ErrorView(message: _loadError!, onRetry: _load)
              : const Center(child: CircularProgressIndicator()))
          : RetryOnline.on(_loadError, retry: _load, child: RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                children: [
                  if (_loadError != null) ...[
                    _staleBanner(_loadError!),
                    const SizedBox(height: 12),
                  ],
                  _progress(s),
                  const SizedBox(height: 12),
                  _step(
                    s,
                    SetupStep.enable,
                    1,
                    '開放打卡',
                    '開啟後可用平板打卡，紀錄見「出勤管理」。',
                    _enableBody(s),
                  ),
                  _step(
                    s,
                    SetupStep.kiosk,
                    2,
                    AppConfig.selfSignup ? '店裡的平板' : '店裡的打卡平板',
                    AppConfig.selfSignup ? '放一台平板，大家輸入自己的密碼打卡。' : '在店內平板設定打卡鍵盤。',
                    _kioskBody(s),
                  ),
                  _step(
                    s,
                    SetupStep.pins,
                    3,
                    '每個人的打卡密碼',
                    '新增員工時自動產生 4 位數密碼。',
                    _pinsBody(s),
                  ),
                  _step(
                    s,
                    SetupStep.times,
                    4,
                    '班的時間',
                    '用於比對遲到、早退和加班。',
                    _timesBody(s),
                  ),
                  _step(
                    s,
                    SetupStep.test,
                    5,
                    '試打一次卡',
                    '在平板輸入一位員工的密碼，確認打得進來。',
                    _testBody(s),
                  ),
                ],
              ),
            ));

  Widget _progress(AttendanceSetupStatus s) {
    final n = s.requiredDone, total = AttendanceSetupStatus.required.length;
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                s.ready ? Icons.check_circle_outline : Icons.fingerprint,
                color: s.ready ? AppColors.good : AppColors.primary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  s.ready ? '打卡設定好了' : '還差 ${total - n} 項就能開始打卡',
                  style: const TextStyle(
                    fontSize: AppType.title,
                    fontWeight: AppFont.heading,
                  ),
                ),
              ),
              Text(
                '$n／$total',
                style: TextStyle(
                  color: AppColors.muted,
                  fontSize: AppType.small,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: total == 0 ? 0 : n / total,
              minHeight: 6,
              backgroundColor: AppColors.cardHigh,
              color: s.ready ? AppColors.good : AppColors.primary,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            s.ready
                ? '員工可以在店裡的平板輸入密碼打卡了。遲到、早退、漏打會列在出勤管理的「待處理」。'
                : '照順序做完 5 項就能打卡。',
            style: TextStyle(
              color: AppColors.muted,
              fontSize: AppType.small,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }

  Widget _step(
    AttendanceSetupStatus s,
    SetupStep step,
    int no,
    String title,
    String desc,
    Widget body,
  ) {
    final done = s.done(step);
    final optional = !AttendanceSetupStatus.required.contains(step);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: SectionCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _badge(no, done, optional),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: AppType.title,
                          fontWeight: AppFont.heading,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        desc,
                        style: TextStyle(
                          color: AppColors.muted,
                          fontSize: AppType.small,
                          height: 1.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            body,
          ],
        ),
      ),
    );
  }

  Widget _badge(int no, bool done, bool optional) => Semantics(
        label: done ? '已完成' : (optional ? '建議' : '還沒完成'),
        child: Container(
          width: 28,
          height: 28,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: done ? AppColors.good : Colors.transparent,
            border: done ? null : Border.all(color: AppColors.muted),
          ),
          child: done
              ? Icon(Icons.check, size: 18, color: AppColors.bg)
              : optional
                  ? Icon(Icons.lightbulb_outline, size: 16, color: AppColors.muted)
                  : Text(
                      '$no',
                      style: TextStyle(
                          color: AppColors.muted, fontSize: AppType.small),
                    ),
        ),
      );

  Widget _doneLine(String text) => Row(
        children: [
          Icon(Icons.check, size: 18, color: AppColors.good),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(fontSize: AppType.small, height: 1.5),
            ),
          ),
        ],
      );

  Widget _note(String text, {bool warn = false}) => Text(
        text,
        style: TextStyle(
          color: warn ? AppColors.warn : AppColors.muted,
          fontSize: AppType.small,
          height: 1.5,
        ),
      );

  Widget _button(
    String label,
    IconData icon,
    VoidCallback? onPressed, {
    bool tonal = false,
  }) =>
      SizedBox(
        width: double.infinity,
        height: 48,
        child: tonal
            ? FilledButton.tonalIcon(
                onPressed: _busy ? null : onPressed,
                icon: Icon(icon, size: 20),
                label: Text(label),
              )
            : FilledButton.icon(
                onPressed: _busy ? null : onPressed,
                icon: Icon(icon, size: 20),
                label: Text(label),
              ),
      );

  Widget _enableBody(AttendanceSetupStatus s) => Material(
      type: MaterialType.transparency,
      child: SwitchListTile(
        key: const Key('setup-enable'),
        contentPadding: EdgeInsets.zero,
        value: s.enabled,
        onChanged: s.canOwner && !_busy ? _toggle : null,
        title: Text(s.enabled ? '打卡開著' : '打卡關著'),
        subtitle: s.canOwner ? null : const Text('只有老闆能開關', style: TextStyle(fontSize: AppType.small)),
      ));

  Widget _kioskBody(AttendanceSetupStatus s) {
    final until = s.kioskInviteUntil;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (s.kioskName != null)
          _doneLine('${AppConfig.selfSignup ? '平板' : '平板帳號'}：${s.kioskName}')
        else if (until != null)
          _note('已經產生一組邀請碼，${DateFormat('M/d').format(toTaipei(until))} 前在平板上輸入有效。忘記代碼就重新產生（舊的會作廢）。'),
        if (!s.canOwner && s.kioskName == null) _note('打卡平板只有老闆能設定。'),
        if (s.canOwner) ...[
          const SizedBox(height: 10),
          // 公版：打開「店裡的平板」（ops 0384），加一台、解除都在那裡
          _button(AppConfig.selfSignup ? '到店裡的平板' : s.kioskName == null ? '設定店裡的打卡平板' : '換一台／換帳號', Icons.tablet_mac_outlined, _kiosk,
              tonal: s.kioskName != null),
        ],
      ],
    );
  }

  Widget _pinsBody(AttendanceSetupStatus s) {
    final staff = AppScope.of(context).staffPage(widget.membership);
    if (s.people == 0) return _note(staff == null ? '還沒有員工，請老闆或店長先新增。' : '還沒有員工。先到「員工」按「新增員工」。');
    if (s.noPin.isEmpty) return _doneLine('${s.people} 個人都有密碼');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _note('還沒有密碼：${s.noPin.map((p) => p.name.isEmpty ? '（沒有名字）' : p.name).join('、')}'),
        const SizedBox(height: 8),
        _note('按下面一次幫他們產生，一人一組、只顯示這一次${staff == null ? '。' : '；也可以到「員工」點那個人個別設。'}'),
        const SizedBox(height: 10),
        _button('幫還沒有的人一次產生', Icons.pin_outlined, () => _pinsAll(s.noPin)),
        if (staff != null) ...[
          const SizedBox(height: 8),
          _button('到員工', Icons.badge_outlined, () => _staff(staff), tonal: true),
        ],
      ],
    );
  }

  Widget _timesBody(AttendanceSetupStatus s) {
    final parts = <Widget>[];
    if (s.done(SetupStep.times)) {
      parts.add(_doneLine(s.shiftCodes ? '每個班別都有時間' : '班的時間設好了'));
    } else if (s.untimed.isNotEmpty) {
      parts.add(_note('班表上排了「${s.untimed.join('、')}」，還不知道是幾點到幾點。', warn: true));
    } else if (!s.hasTime) {
      parts.add(_note(s.shiftCodes ? '還沒有任何班別。' : '還沒設「上班（V）」是幾點到幾點。'));
    }
    if (s.shiftCodes) {
      if (!s.done(SetupStep.times)) {
        parts
          ..add(const SizedBox(height: 8))
          ..add(_note('到「班表」頁按「班別與上班時間」，替每個班別填上時段。'));
      }
    } else {
      parts
        ..add(const SizedBox(height: 10))
        ..add(
          _button(
            s.done(SetupStep.times) ? '修改班的時間' : '設定班的時間',
            Icons.schedule_outlined,
            _times,
            tonal: s.done(SetupStep.times),
          ),
        );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: parts,
    );
  }

  Widget _testBody(AttendanceSetupStatus s) {
    final last = s.lastPinPunch;
    if (last != null) {
      return _doneLine(
        '最近一次密碼打卡：${DateFormat('M/d HH:mm').format(toTaipei(last))}',
      );
    }
    final ready = s.enabled && s.kioskName != null && s.noPin.length < s.people;
    return _note(
      ready
          ? '在店裡的平板上，請一位員工輸入自己的密碼。打進來之後這一步就會打勾；試打的那筆可以到出勤管理按「不採用」。'
          : '前面的步驟（打開打卡、平板帳號、至少一個人的密碼）做好之後，在平板上試打一次。',
    );
  }
}

