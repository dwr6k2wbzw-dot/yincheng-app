/// 新密碼的規則（ops 0172）：8～72 碼、兩次一樣。回 null＝可以
String? newPasswordError(String p1, String p2) {
  if (p1.length < 8) return '至少要 8 碼';
  if (p1.length > 72) return '最多 72 碼';
  if (p1 != p2) return '兩次輸入的不一樣';
  return null;
}
