import 'dart:js_interop';

/// 語音（ops 0176 文件庫）：說話轉文字、把回答唸出來（JS 在 tool/patch_index.py）
@JS('ycSpeechOk')
external JSBoolean _speechOk();
@JS('ycListen')
external JSPromise<JSString> _listen(JSString lang);
@JS('ycListenStop')
external void _listenStop();
@JS('ycSpeak')
external JSBoolean _speak(JSString text);
@JS('ycSpeakStop')
external void _speakStop();
@JS('ycIsSpeaking')
external JSBoolean _isSpeaking();

bool speechInputSupported() {
  try {
    return _speechOk().toDart;
  } catch (_) {
    return false;
  }
}

/// 聽一句話，回辨識出的文字（沒聽到回空字串；失敗丟錯，訊息是中文）
Future<String> listenOnce() async => (await _listen('zh-TW'.toJS).toDart).toDart;

void stopListening() {
  try {
    _listenStop();
  } catch (_) {}
}

bool speak(String text) {
  try {
    return _speak(text.toJS).toDart;
  } catch (_) {
    return false;
  }
}

void stopSpeaking() {
  try {
    _speakStop();
  } catch (_) {}
}

bool isSpeaking() {
  try {
    return _isSpeaking().toDart;
  } catch (_) {
    return false;
  }
}
