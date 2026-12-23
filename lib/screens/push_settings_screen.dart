import 'dart:async';

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../config.dart';
import '../data/repository.dart';
import '../services/home_icon.dart';
import '../services/push.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// 手機通知（修改清單 #56、ops 0212；只在公版的「更多」）：班表公布、自己的班被別人改了；0228 加指定日期的提醒「今天要做」。
/// ops 0292 多：每日營運摘要、訂位待確認、待匯款提醒、文件快到期、試用快到期，而且每一種可以自己關（跟著帳號）。
/// 每支手機各自打開；iPhone 要先把 App 加到主畫面才收得到。
class PushSettingsScreen extends StatefulWidget {
  const PushSettingsScreen({super.key, this.bridge});

  /// 測試換成假的；正式用瀏覽器的
  final PushBridge? bridge;

  @override
  State<PushSettingsScreen> createState() => _PushSettingsScreenState();
}

class _PushSettingsScreenState extends State<PushSettingsScreen> {
  late final PushBridge _b = widget.bridge ?? const WebPushBridge();
  PushState _state = PushState.unsupported;
  String? _key;
  bool _on = false;
  bool _loading = true;
  /// 這個帳號收得到的種類和開關（ops 0292）；空＝資料庫還沒 0292，照舊只列三種說明
  List<PushPref> _prefs = const [];
  final Set<String> _prefBusy = {};
  bool _busy = false;
  bool _started = false;
  String? _err;

  /// 帳號底下每一家都用點單、沒有在收訂位（通知跟著帳號，有一家要訂位就照列）
  bool get _allPos => posStoreOf(context) && !_app.orderModesOf(_app.memberships).booking;

  AppState get _app => AppScope.of(context);
  Repository get _repo => AppScope.of(context).repo;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return; // 讀到別家店的模式會通知重畫，不要因為這樣又讀一次
    _started = true;
    _load();
  }

  Future<void> _load() async {
    final repo = _repo;
    _state = _b.info();
    String? key;
    var on = false;
    if (posStoreOf(context)) await _app.loadAllOrderModes(); // 先知道別家店有沒有在收訂位，再列通知
    try {
      _prefs = await repo.pushPrefs();
    } catch (_) {
      _prefs = const []; // 讀不到設定不擋開關
    }
    try {
      key = AppConfig.demo ? null : await repo.pushPublicKey();
      final sub = await _b.current();
      on = sub != null && key != null && await repo.pushRegistered(sub.endpoint);
    } catch (e) {
      if (mounted) setState(() => _err = friendlyError(e));
    }
    if (!mounted) return;
    setState(() {
      _key = key;
      _on = on;
      _loading = false;
    });
  }

  Future<void> _toggle(bool v) async {
    final key = _key;
    if (_busy || key == null) return;
    final repo = _repo;
    setState(() {
      _busy = true;
      _err = null;
    });
    try {
      if (v) {
        // 先跟瀏覽器要權限（iPhone 一定要在點下去的當下要），再存進資料庫
        final s = await _b.subscribe(key);
        await repo.pushSubscribe(endpoint: s.endpoint, p256dh: s.p256dh, auth: s.auth);
      } else {
        final endpoint = await _b.unsubscribe();
        if (endpoint != null) await repo.pushUnsubscribe(endpoint);
      }
      if (!mounted) return;
      setState(() => _on = v);
      showMessage(context, v ? '這支手機會收到通知了' : '這支手機不會再收到通知', top: true);
    } catch (e) {
      if (!mounted) return;
      final msg = friendlyError(e);
      setState(() {
        _err = msg;
        _state = _b.info(); // 剛剛按了「不允許」→ 改顯示怎麼打開
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setPref(String kind, bool v) async {
    if (_prefBusy.contains(kind)) return;
    final repo = _repo;
    final before = _prefs.firstWhere((p) => p.kind == kind, orElse: () => PushPref(kind, !v)).on;
    setState(() {
      _prefBusy.add(kind);
      _err = null;
      _prefs = [for (final p in _prefs) p.kind == kind ? PushPref(kind, v) : p];
    });
    try {
      await repo.pushPrefSet(kind, v);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        // 只退回這一種（Codex 審查）：同時在存的別種不要被蓋掉
        _prefs = [for (final p in _prefs) p.kind == kind ? PushPref(kind, before) : p];
        _err = friendlyError(e);
      });
    } finally {
      if (mounted) setState(() => _prefBusy.remove(kind));
    }
  }

  static IconData _kindIcon(String kind) => switch (kind) {
        'published' => Icons.event_available_outlined,
        'changed' => Icons.swap_horiz,
        'reminder' => Icons.alarm,
        'digest' => Icons.wb_sunny_outlined,
        'booking' => Icons.event_seat_outlined,
        'noshow' => Icons.pending_actions_outlined,
        'payables' => Icons.payments_outlined,
        'document' => Icons.event_note_outlined,
        'trial' => Icons.hourglass_bottom,
        'community' => Icons.storefront_outlined,
        _ => Icons.notifications_outlined,
      };

  /// 一種通知一列，右邊開關（ops 0292）
  Widget _prefRow(PushPref p) {
    final info = pushInfoFor(p.kind, pos: _allPos)!;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Icon(_kindIcon(p.kind), color: AppColors.primary, size: 22),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(info.title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: AppType.body)),
              const SizedBox(height: 2),
              Text(info.desc, style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.45)),
            ]),
          ),
        ),
        Material(
          type: MaterialType.transparency,
          child: Switch(
            key: Key('push-pref-${p.kind}'),
            value: p.on,
            onChanged: _prefBusy.contains(p.kind) ? null : (v) => _setPref(p.kind, v),
          ),
        ),
      ]),
    );
  }

  Widget _kind(IconData icon, String title, String desc) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: AppColors.primary, size: 22),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: AppType.body)),
              const SizedBox(height: 2),
              Text(desc, style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.45)),
            ]),
          ),
        ]),
      );

  Widget _note(String text, {bool warn = false}) => Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Text(text,
            style: TextStyle(color: warn ? AppColors.warn : AppColors.muted, fontSize: AppType.small, height: 1.5)),
      );

  Widget _steps(List<String> steps) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (final (i, s) in steps.indexed)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                width: 22,
                height: 22,
                alignment: Alignment.center,
                decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: AppColors.primary)),
                child: Text('${i + 1}', style: TextStyle(color: AppColors.primary, fontSize: AppType.caption)),
              ),
              const SizedBox(width: 10),
              Expanded(child: Text(s, style: const TextStyle(fontSize: AppType.body, height: 1.45))),
            ]),
          ),
      ]);

  /// 開關那一塊：看這支手機、這個環境能不能開
  Widget _control() {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.all(8),
        child: Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))),
      );
    }
    final ready = _key != null && (_state == PushState.ok || _state == PushState.iosOk);
    final sw = SwitchListTile(
      key: const Key('push-switch'),
      contentPadding: EdgeInsets.zero,
      value: _on,
      onChanged: ready && !_busy ? _toggle : null,
      title: const Text('這支手機收通知'),
      subtitle: Text(
        _busy ? '處理中…' : (_on ? '開著。換手機、或清掉瀏覽器資料，要再開一次。' : '每支手機要各自打開。'),
        style: TextStyle(fontSize: AppType.small, color: AppColors.muted),
      ),
    );
    final String? why;
    Widget? extra;
    if (AppConfig.demo) {
      why = '示範版不會傳送通知。';
    } else if (_key == null) {
      why = '現在讀不到手機通知的設定，請稍後再打開這一頁試試。';
    } else {
      switch (_state) {
        case PushState.ok:
        case PushState.iosOk:
          why = null;
        case PushState.iosHome:
          why = 'iPhone 要先把這個 App 加到主畫面，才收得到通知：';
          extra = _steps(const [
            '用 Safari 打開這個 App 的網址。',
            '點下面的分享按鈕（方框裡一個往上的箭頭）。',
            '往下找「加入主畫面」，按「加入」。',
            '從主畫面的圖示打開，再到「右上角 ⋯ → 我的帳號 → 手機通知」打開。',
          ]);
        case PushState.denied:
          why = '通知被擋掉了：到瀏覽器的網站設定，把這個網站的「通知」改成允許，再回來這裡打開。';
        case PushState.iosDenied:
          why = '通知被擋掉了：到 iPhone 的「設定 → 通知」，找到這個 App 打開「允許通知」，再回來這裡打開。';
        case PushState.unsupported:
          why = '這個瀏覽器收不到通知。安卓手機請用 Chrome 打開；iPhone 請用 Safari 加到主畫面。';
      }
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Material(type: MaterialType.transparency, child: sw), // 卡片有底色：開關的水波要畫在自己的 Material 上
      if (why != null) _note(why, warn: !AppConfig.demo && _key != null),
      if (extra != null) extra,
      if (_err != null) FieldNote(_err!),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final prefs = [for (final p in _prefs) if (pushInfoFor(p.kind, pos: _allPos) != null) p];
    return Scaffold(
      appBar: AppBar(title: const Text('手機通知')),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
        // 這支手機的總開關放最上面；種類變多（ops 0292）後放下面會要往下捲才看得到
        SectionCard(child: _control()),
        const SizedBox(height: 16),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 10),
          child: Text(
              prefs.isEmpty ? '有這三件事，會推到這支手機：' : '通知項目會同步到同帳號的所有手機。',
              style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
        ),
        if (prefs.isNotEmpty)
          SectionCard(
            child: Column(children: [
              for (final (i, p) in prefs.indexed) ...[
                if (i > 0) Divider(height: 12, color: AppColors.line),
                _prefRow(p),
              ],
            ]),
          )
        else
          SectionCard(
            child: Column(children: [
              _kind(Icons.event_available_outlined, '班表公布', '老闆、店長公布新的班表時。'),
              Divider(height: 16, color: AppColors.line),
              _kind(Icons.swap_horiz, '你的班被換了', '別人改了、或對調了你某一天的班（自己改的不會通知）。'),
              Divider(height: 16, color: AppColors.line),
              _kind(Icons.alarm, '今天要做', '指定日期的提醒，到那天下午 3 點（指定給你、你當天有班、或沒指定給誰的）。'),
            ]),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 12, 4, 0),
          child: Text('只通知你自己的班別異動。',
              style: TextStyle(color: AppColors.muted, fontSize: AppType.small, height: 1.5)),
        ),
      ]),
    );
  }
}

/// 登出（每一個登出按鈕都用這個，程式審查 2026-12-08）：公版先關掉這支手機的通知，再登出
Future<void> signOutWithCleanup(Repository repo) async {
  if (AppConfig.selfSignup) await pushSignOutCleanup(repo);
  await repo.signOut();
  await syncHomeIcon(repo, null); // 公版：桌面名字、圖示回到掌櫃
}

/// 登出前：這支手機的通知是綁在這個帳號的，就一起關掉（不然換別人登入，這支手機還會收到上一個人的班表通知）
Future<void> pushSignOutCleanup(Repository repo, {PushBridge bridge = const WebPushBridge()}) async {
  try {
    await () async {
      final sub = await bridge.current();
      if (sub == null || !await repo.pushRegistered(sub.endpoint)) return;
      await repo.pushUnsubscribe(sub.endpoint);
      await bridge.unsubscribe();
    }()
        .timeout(const Duration(seconds: 5));
  } catch (_) {}
}
