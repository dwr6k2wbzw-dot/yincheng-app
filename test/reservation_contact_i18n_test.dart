import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/reservation_models.dart';

// ops 0173：「其他店家資訊」的英文、日文（訂位頁大標下面那段）
void main() {
  Map<String, dynamic> row([Map<String, dynamic> extra = const {}]) => {
        'store_id': 's1', 'slug': 'demo', 'first_slot': '19:00', 'last_slot': '23:00', 'same_day_cutoff': '17:00',
        ...extra,
      };

  test('資料庫有這一欄：讀得到英日文，空的、別的語言不算', () {
    final s = ReservationSettings.fromRow(row({
      'contact_note': '中文',
      'contact_note_i18n': {'en': 'English\nline 2', 'ja': '', 'fr': 'x'},
    }));
    expect(s.contactNoteI18n, {'en': 'English\nline 2'});
    expect(s.contactNote, '中文');
  });

  test('資料庫有這一欄但還沒填：空的（畫面要顯示欄位）', () {
    expect(ReservationSettings.fromRow(row({'contact_note_i18n': <String, dynamic>{}})).contactNoteI18n, isEmpty);
  });

  test('資料庫還沒有這一欄（0173 還沒套用）：null，畫面不顯示、存檔不送', () {
    expect(ReservationSettings.fromRow(row()).contactNoteI18n, isNull);
  });

  test('存檔：去掉前後空白、空的不存、只存英日', () {
    expect(contactNoteI18nRow({'en': '  Hello\nworld  ', 'ja': '   ', 'zh': '中文'}), {'en': 'Hello\nworld'});
    expect(contactNoteI18nRow({'en': '', 'ja': 'こんにちは'}), {'ja': 'こんにちは'});
    expect(contactNoteI18nRow({}), <String, String>{});
  });

  test('字數照資料庫算（碼位）：分開打的濁音記號算 2 字', () {
    const ga = 'か\u3099'; // 畫面上是一個「が」
    expect(contactNoteI18nTooLong({'ja': ga * 150}), isNull);
    expect(contactNoteI18nTooLong({'ja': ga * 151}), 'ja');
    expect(contactNoteI18nTooLong({'en': '${'a' * 300}   ', 'ja': ''}), isNull);
    expect(contactNoteI18nTooLong({'en': 'a' * 301}), 'en');
  });
}
