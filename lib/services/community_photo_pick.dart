// Web 選檔只在網頁版載入，測試與其他平台不引入 DOM。
export 'community_photo_pick_stub.dart' if (dart.library.js_interop) 'community_photo_pick_web.dart';
