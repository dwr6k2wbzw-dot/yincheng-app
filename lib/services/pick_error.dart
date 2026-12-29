/// 選照片、選檔案沒讀到。網頁給的原因是中文就照寫（檔案太大、手機記憶體不足…）；
/// 瀏覽器自己的錯誤是英文，畫面上看不懂，換成 [fallback]（GPT 驗收 SP29，2026-12-29）
class PickError implements Exception {
  PickError(Object e, String fallback) : message = _chinese(e) ?? fallback;
  final String message;

  static String? _chinese(Object e) {
    final s = '$e'.replaceFirst(RegExp(r'^\w*(Error|Exception): '), '');
    return RegExp(r'[\u4e00-\u9fff]').hasMatch(s) ? s : null;
  }

  @override
  String toString() => message;
}
