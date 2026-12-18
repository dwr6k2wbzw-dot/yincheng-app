import 'dart:convert';

/// 建立帳號時先記在這台手機的邀請碼，連 Email 一起記（GPT CR-DB-01）：
/// 建立帳號失敗、或這台之後換別人登入，碼不會被別的帳號用掉。
String pendingInviteValue(String code, String email) =>
    jsonEncode({'code': code.trim().toUpperCase(), 'email': email.trim().toLowerCase()});

/// 記著的碼只給用同一個 Email 登入的帳號；舊版只記碼（沒有 Email）的不用
String? pendingInviteFor(String? stored, String? email) {
  if (stored == null || stored.isEmpty || email == null || email.trim().isEmpty) return null;
  try {
    final m = jsonDecode(stored);
    if (m is! Map) return null;
    final code = m['code'], who = m['email'];
    if (code is! String || code.isEmpty || who is! String) return null;
    return who == email.trim().toLowerCase() ? code : null;
  } catch (_) {
    return null;
  }
}
