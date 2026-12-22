import 'dart:async';

import 'package:flutter/material.dart';

import '../data/vendor_camera_check.dart';
import '../data/vendor_check.dart';
import '../services/vendor_camera.dart';
import '../theme.dart';
import '../widgets/format.dart';

typedef VendorCameraSave = Future<VendorCheck> Function(VendorCheck before, String id, String status, String note);

/// 開啟說明頁不會要求相機權限。只交回既有進貨的核對註記，不交出影像或辨識原文。
Future<void> showVendorCamera(
  BuildContext context, {
  required String storeName,
  required DateTime month,
  required VendorCheck current,
  required VendorCameraSave save,
  bool Function()? canContinue,
  VendorCamera Function()? createCamera,
}) async {
  await Navigator.of(context).push<void>(MaterialPageRoute<void>(
    builder: (_) => _CameraScreen(
      storeName: storeName, month: month, current: current, save: save,
      canContinue: canContinue, createCamera: createCamera ?? VendorCamera.new,
    ),
  ));
}

class _CameraScreen extends StatefulWidget {
  const _CameraScreen({
    required this.storeName, required this.month, required this.current, required this.save,
    required this.canContinue, required this.createCamera,
  });

  final String storeName;
  final DateTime month;
  final VendorCheck current;
  final VendorCameraSave save;
  final bool Function()? canContinue;
  final VendorCamera Function() createCamera;

  @override
  State<_CameraScreen> createState() => _CameraScreenState();
}

// 每次啟動都換新物件。權限、待確認的單據及版型皆不跨次沿用。
class _Session {
  _Session(this.camera, this.check);
  final VendorCamera camera;
  final VendorCameraCheck check;
  late final Widget preview = camera.preview();
  VendorCameraDecision? pending;
  bool ready = false;
  bool automatic = false;
  bool consent = false;
  bool waitingForGap = false;
}

class _CameraScreenState extends State<_CameraScreen> with WidgetsBindingObserver {
  late VendorCheck _current = widget.current;
  ModalRoute<dynamic>? _route;
  _Session? _session;
  final _history = <VendorCheckRow>[];
  bool _saving = false;
  bool _mustReload = false;
  String? _message;
  bool _warning = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
    if (_route?.isCurrent != true && _session != null) _stop();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final session = _session;
    if (session == null || state == AppLifecycleState.resumed) return;
    // 首次詢問相機權限時，瀏覽器的提示會讓分頁短暫失焦。切背景仍一律停止。
    if (state == AppLifecycleState.inactive && !session.ready) return;
    setState(() => _stop('已離開畫面，相機已暫停。'));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stop();
    super.dispose();
  }

  void _stop([String message = '已暫停。再開相機時，第一張要重新確認。', bool warning = false]) {
    final session = _session;
    _session = null;
    session?.check.pause();
    session?.camera.stop();
    _message = message;
    _warning = warning;
  }

  bool _canWork() {
    if (!mounted || _mustReload) return false;
    if (_route?.isCurrent != true) {
      if (_session != null) setState(() => _stop());
      return false;
    }
    if (_current.locked || _current.done || widget.canContinue?.call() == false) {
      setState(() {
        _mustReload = true;
        _stop('目前無法繼續核對，請回核對頁重新讀取。', true);
      });
      return false;
    }
    return true;
  }

  void _start() {
    if (_saving || _session != null || !_canWork()) return;
    try {
      final session = _Session(widget.createCamera(), VendorCameraCheck(storeName: widget.storeName, check: _current));
      setState(() {
        _session = session;
        _message = '正在啟動相機，第一次要載入辨識工具。';
        _warning = false;
      });
      session.camera.start((event) => _receive(session, event));
    } catch (_) {
      setState(() => _stop('無法啟動相機，請檢查權限或改用紙本核對。', true));
    }
  }

  // 回傳 true 讓相機停止辨識這張，直到整張移開；寫入期間仍接收關閉與離紙事件。
  bool _receive(_Session session, VendorCameraEvent event) {
    if (session != _session || !_canWork()) return false;
    if (event.kind == VendorCameraKind.closed) {
      setState(() => _stop(event.reason.isEmpty ? '相機已中斷，請重新開啟或改用紙本核對。' : event.reason, true));
      return false;
    }
    session.ready = true;
    if (_saving) {
      if (event.kind == VendorCameraKind.pageLeft) session.waitingForGap = false;
      return false;
    }
    final check = session.check;
    switch (event.kind) {
      case VendorCameraKind.ready:
        setState(() => _message = '一次放一張，整張都在畫面內後請保持不動。');
      case VendorCameraKind.reading:
        if (!session.waitingForGap) setState(() => _message = '正在讀取，請先別翻頁。');
      case VendorCameraKind.interrupt:
        if (session.waitingForGap && session.pending == null) return false;
        check.interrupt();
        setState(() {
          session.pending = null;
          session.consent = false;
          _message = session.waitingForGap ? '紙張已移動，請先移開整張再重放。' : '請固定手機，避開反光。';
        });
      case VendorCameraKind.pageLeft:
        check.pageLeft();
        setState(() {
          session.pending = null;
          session.consent = false;
          session.waitingForGap = false;
          _message = '可以放下一張了。';
        });
      case VendorCameraKind.sample:
        if (session.waitingForGap) return true;
        final decision = check.sample(frameId: event.frameId, text: event.text, confidence: event.confidence);
        switch (decision.action) {
          case VendorCameraAction.hold:
            setState(() => _message = decision.message);
          case VendorCameraAction.blocked:
            setState(() => _stop(decision.message, true));
          case VendorCameraAction.already:
            setState(() {
              session.waitingForGap = true;
              _message = decision.message;
            });
            return true;
          case VendorCameraAction.review:
          case VendorCameraAction.auto:
            final automatic = decision.action == VendorCameraAction.auto;
            if (decision.row == null || (automatic && !session.automatic)) {
              setState(() => _stop('無法安全核對，請回核對頁確認。', true));
              return false;
            }
            setState(() {
              session.waitingForGap = true;
              session.pending = decision;
              session.consent = false;
              _message = decision.message;
            });
            if (automatic) unawaited(_write(session, decision));
            return true;
        }
      case VendorCameraKind.closed:
        break;
    }
    return false;
  }

  // 沒有 decision 僅能撤回本頁最後一次成功核對的單。暫停後不採用舊的版型授權，
  // 即使送出中的那一筆稍後成功，也只更新已存清單，不再接受舊相機的事件。
  Future<void> _write(_Session? session, VendorCameraDecision? decision, {VendorCheckRow? last}) async {
    if (_saving || _session != session || !_canWork()) return;
    final undo = decision == null;
    if (undo) {
      if (_history.isEmpty || last != _history.last) return;
    } else if (session == null || session.pending != decision) {
      return;
    }
    final row = decision?.row ?? _history.last;
    final before = _current;
    final mark = before.markFor(row);
    if (undo ? mark?.status != 'ok' : mark != null) {
      setState(() => _stop('單據另有核對紀錄，請回核對頁確認。', true));
      return;
    }
    final automatic = decision?.action == VendorCameraAction.auto;
    final trust = decision?.canTrust == true && session?.consent == true && !automatic;
    setState(() {
      _saving = true;
      if (undo) _stop();
    });
    try {
      final next = await widget.save(before, row.id, undo ? 'clear' : 'ok',
          undo ? '' : automatic ? '相機翻單，自動相符' : '相機翻單，人工確認');
      if (!mounted) return;
      if (next.snapshot != before.snapshot || next.revision != before.revision + 1 ||
          next.vendor != before.vendor || next.month != before.month || next.locked || next.done ||
          (undo ? next.marks.containsKey(row.id) : next.markFor(row)?.status != 'ok')) {
        throw StateError('核對結果已變更');
      }
      setState(() {
        _current = next;
        if (decision == null) {
          _history.removeLast();
          _message = '已撤回上一張。';
        } else {
          _history.add(row);
          if (session == null || session != _session) return;
          if (!session.check.saved(decision, next, trust: trust)) throw StateError('請確認進度');
          session.pending = null;
          session.consent = false;
          session.automatic = automatic || trust;
          if (!session.waitingForGap) session.check.pageLeft();
          _message = session.waitingForGap ? '已相符。請移開整張，讓相機看到深色桌面。' : '已相符，可以放下一張了。';
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _mustReload = true;
        _stop('無法確認儲存結果，已停止翻單。請回核對頁查看最新進度。', true);
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    final decision = session?.pending;
    final active = session != null;
    final last = _history.lastOrNull;
    final canConfirm = decision?.action == VendorCameraAction.review && !_saving;
    final color = _warning ? AppColors.warn : AppColors.primary;
    return PopScope<void>(
      canPop: !_saving,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          _stop();
        } else if (_saving && _session != null) {
          setState(() => _stop());
        }
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('相機翻單'), actions: [
          if (active) TextButton.icon(
            key: const Key('vendor-camera-pause'),
            onPressed: () => setState(() => _stop()),
            icon: const Icon(Icons.pause),
            label: const Text('暫停'),
          ),
        ]),
        body: SafeArea(child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('${widget.storeName}・${widget.month.year} 年 ${widget.month.month} 月',
                style: TextStyle(color: AppColors.muted, fontSize: AppType.small)),
            const SizedBox(height: 4),
            Text(_current.vendor, style: const TextStyle(fontSize: AppType.heading, fontWeight: AppFont.heading)),
            const SizedBox(height: 12),
            if (session != null) ...[
              SizedBox(
                height: (MediaQuery.sizeOf(context).height * .32).clamp(150.0, 400.0).toDouble(),
                child: ColoredBox(color: AppColors.card, child: session.preview),
              ),
              const SizedBox(height: 8),
              Text(session.automatic && !canConfirm ? '自動核對中・只限這次確認的版型' : '逐張確認',
                  style: TextStyle(color: session.automatic ? AppColors.good : AppColors.muted)),
            ],
            if (_message != null || _saving)
              Padding(padding: const EdgeInsets.symmetric(vertical: 10),
                child: Semantics(liveRegion: true, child: Text(_saving ? '正在儲存，請稍候。' : _message!,
                    style: TextStyle(color: color, fontWeight: AppFont.heading)))),
            if (!active && !_mustReload) ...[
              const Text('固定手機，把淺色銷貨單平放在深色素面桌上，讓整張單填滿畫面。翻單時先移開整張，讓相機看到桌面約一秒，等提示再放下一張。'),
              const SizedBox(height: 12),
              const Text('支援一行一欄的印刷單據，像是「單號：A-001」。欄名後要有「：」，日期要含年，總計另列。'),
              const SizedBox(height: 12),
              const Text('請先核對第一張。勾選自動核對後，同版型的店名、廠商、日期、完整單號與金額連續兩次讀取一致，且只對到一筆，才會自動標記相符。'),
              const SizedBox(height: 12),
              Text('影像只在本機辨識，不上傳、不留存。只幫對過的那幾張打勾，不會入帳、付款，也不會幫你勾「已核對」。',
                  style: TextStyle(color: AppColors.muted)),
            ],
            if (canConfirm && decision != null && session != null) ...[
              if (!decision.canTrust)
                Text('紙本單號 ${decision.number?.isNotEmpty == true ? decision.number : '未讀到'}・下方為掌燈進貨'),
              _slip(decision.row!),
              if (decision.canTrust)
                CheckboxListTile(
                  key: const Key('vendor-camera-trust'),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: session.consent,
                  onChanged: (checked) {
                    if (_session == session && session.pending == decision && !_saving) {
                      setState(() => session.consent = checked == true);
                    }
                  },
                  title: const Text('本次從下一張起，自動核對相同版型'),
                ),
            ],
            if (_history.isNotEmpty) ...[
              const Divider(height: 24),
              Wrap(crossAxisAlignment: WrapCrossAlignment.center, alignment: WrapAlignment.spaceBetween, children: [
                Text('本次已相符 ${_history.length} 張', style: TextStyle(color: AppColors.good)),
                if (!_mustReload)
                  TextButton(
                    key: const Key('vendor-camera-undo'),
                    onPressed: _saving ? null : () => _write(session, null, last: last),
                    child: const Text('撤回上張'),
                  ),
              ]),
              for (final row in _history.reversed.take(3)) _slip(row),
              if (_history.length > 3) const Text('其他單據可在核對頁查看。'),
            ],
          ]),
        )),
        bottomNavigationBar: SafeArea(top: false, child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: Row(children: [
            Expanded(child: OutlinedButton(
              key: const Key('vendor-camera-back'),
              onPressed: _saving ? null : () => Navigator.of(context).maybePop(),
              child: const Text('回核對頁'),
            )),
            if (canConfirm || (!active && !_mustReload)) ...[
              const SizedBox(width: 10),
              Expanded(child: FilledButton(
                key: Key(canConfirm ? 'vendor-camera-confirm' : 'vendor-camera-start'),
                onPressed: _saving ? null : canConfirm ? () => _write(session, decision) : _start,
                child: Text(canConfirm ? '確認相符' : '開啟相機'),
              )),
            ],
          ]),
        )),
      ),
    );
  }

  Widget _slip(VendorCheckRow row) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('${dateText(row.day)}・${row.normalized.isEmpty ? '無單號' : row.slip}',
          style: const TextStyle(fontWeight: AppFont.heading)),
      Text(ntdExact(row.cents / 100),
          style: const TextStyle(fontSize: AppType.heading, fontWeight: AppFont.heading)),
    ]),
  );
}
