import 'dart:js_interop';

import 'package:flutter/widgets.dart';

enum VendorCameraKind { ready, reading, sample, interrupt, pageLeft, closed }

class VendorCameraEvent {
  final VendorCameraKind kind;
  final int frameId;
  final String text;
  final num confidence;
  final String reason;

  const VendorCameraEvent(
    this.kind, {
    this.frameId = 0,
    this.text = '',
    this.confidence = 0,
    this.reason = '',
  });
}

/// 每次由使用者啟動時建立一個。僅建立預覽不會開鏡頭。
abstract interface class VendorCamera {
  factory VendorCamera() = _WebVendorCamera;

  Widget preview();

  /// 收到 sample 時回傳 true 表示這張已判定，等前一張移開才開始讀下一張。
  void start(bool Function(VendorCameraEvent) onEvent);

  /// 永久停止這次取樣。包含權限、辨識或預覽還在準備的情況。
  void stop();
}

extension type _Session(JSObject _) implements JSObject {
  external void stop();
}

@JS('ycVendorCamera')
external _Session _open(JSObject video, JSFunction report);

String _message(String code) => switch (code) {
      'background' => '離開畫面，已停止翻單。',
      'permission' => '相機權限未開啟。請允許使用相機，或改用手動核對。',
      'unsupported' => '這個瀏覽器無法開啟相機，請改用手動核對。',
      'offline' => '網路中斷，已停止翻單。請連線後重新核對。',
      'ocr' => '這支手機暫時無法辨識，請檢查網路後重試或改用手動核對。',
      _ => '無法使用相機，請重試或改用手動核對。',
    };

class _WebVendorCamera implements VendorCamera {
  JSObject? _video;
  _Session? _session;
  bool Function(VendorCameraEvent)? _callback;
  bool _stopped = false;

  @override
  Widget preview() => HtmlElementView.fromTagName(
        key: ObjectKey(this),
        tagName: 'video',
        onElementCreated: (Object element) {
          if (_stopped) return;
          if (_session != null) {
            // 重新掛載預覽時不能把鏡頭留在已移除的節點上。
            _end('background');
            return;
          }
          _video = element as JSObject;
          _startWhenReady();
        },
      );

  @override
  void start(bool Function(VendorCameraEvent) onEvent) {
    if (_stopped || _callback != null) return;
    _callback = onEvent;
    _startWhenReady();
  }

  void _startWhenReady() {
    final video = _video;
    if (video == null || _callback == null || _stopped || _session != null) return;
    try {
      _session = _open(video, _receive.toJS);
    } catch (_) {
      _end('unsupported');
    }
  }

  JSBoolean _receive(
    JSString kind,
    JSNumber frameId,
    JSString text,
    JSNumber confidence,
    JSString reason,
  ) {
    if (_stopped) return false.toJS;
    final type = VendorCameraKind.values.byName(kind.toDart);
    if (type == VendorCameraKind.closed) {
      _end(reason.toDart);
      return false.toJS;
    }
    return (_callback?.call(VendorCameraEvent(
          type,
          frameId: frameId.toDartInt,
          text: text.toDart,
          confidence: confidence.toDartDouble,
        )) ??
        false).toJS;
  }

  void _end(String code) {
    final callback = _callback;
    stop();
    callback?.call(VendorCameraEvent(VendorCameraKind.closed, reason: _message(code)));
  }

  @override
  void stop() {
    _stopped = true;
    _callback = null;
    _video = null;
    _session?.stop();
    _session = null;
  }
}
