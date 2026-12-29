// 只有瀏覽器有這個通知；一般的測試（不是瀏覽器）不引入 DOM
export 'browser_online_stub.dart' if (dart.library.js_interop) 'browser_online_web.dart';
