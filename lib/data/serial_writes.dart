// 一個接一個送出：前一個回來（成功或失敗）才送下一個。
// 連點同一格（指休 → 想上班 → 取消）時，每點一下各送一次；不排隊的話，後按的可能比先按的早寫進資料庫，
// 畫面上是最後一下、資料庫卻停在前一下。
class SerialWrites {
  Future<void> _tail = Future.value();

  /// 排在前面的都回來之後才開始 [job]；[job] 自己的結果、錯誤照樣回給呼叫的人，前面的失敗不影響後面的。
  Future<T> run<T>(Future<T> Function() job) {
    final r = _tail.then((_) => job());
    _tail = r.then<void>((_) {}, onError: (_) {});
    return r;
  }
}
