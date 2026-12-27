// 進貨報價怎麼認品項（老闆 2026-12-27）：讀錯一個字變成兩項、看不清楚的手寫也進了報價、第一次進的先問
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestClient;
import 'package:yincheng_ops/data/purchase_items_math.dart';
import 'package:yincheng_ops/data/quote_book.dart';
import 'package:yincheng_ops/data/quote_match.dart';

void main() {
  test('看不清楚的品名：整個名字都在講看不清楚才算，旁邊有註記的照看得到的字', () {
    for (final s in [
      '（手寫品名看不清楚）', '(手寫看不清，疑似「生…」)', '（手寫看不清，疑似「葡萄柚(?)」）', '手寫看不清，疑似生薑', '（字跡潦草，無法辨識）',
      '疑似「青蔥」類，無法辨識', '看不清楚', '看不清楚（像是葡萄柚）', '（疑似「橙」）', '？？', '…', '商品 1503（品名被摺住看不到）', '',
    ]) {
      expect(unreadableItem(s), isTrue, reason: s);
    }
    for (final s in ['참이슬', 'カルピス', '坦奎利10號琴酒', '檸檬(?)', '黃檸檬(字跡難辨)', '帕干型法式苦艾?', '約翰走路(黑牌)', '薑', 'CO2（鋼瓶，手寫字跡難辨）', '手寫卡片']) {
      expect(unreadableItem(s), isFalse, reason: s);
    }
    expect(tidyItemName('黃金甜酒 18% 500（品名模糊，編號 00115-10）'), '黃金甜酒 18% 500');
    expect(tidyItemName('帕干型法式苦艾?'), '帕干型法式苦艾');
    expect(tidyItemName('義大利苦艾酒 VER...'), '義大利苦艾酒 VER');
    expect(tidyItemName('約翰走路(黑牌) JOHNNIE'), '約翰走路(黑牌) JOHNNIE');
  });

  group('兩個品名是不是同一樣', () {
    ItemMatch m(String a, String b, {double? pa = 500, double? pb, String va = '甲酒商', String? vb, String ua = '瓶', String ub = '瓶', bool slip = false}) =>
        matchItems(ItemFace(a, unit: ua, vendor: va, price: pa), ItemFace(b, unit: ub, vendor: vb ?? va, price: pb ?? pa), sameSlip: slip);

    test('讀錯字、包裝寫法、被裁掉、活動記號：同一樣', () {
      for (final (a, b) in const [
        ('坦奎利10號琴酒 TANQUERAY TEN T10', '坦奎利10號零酒 TANQUERAY TEN T10'),
        ('金巴利 CAMPARI 12入/箱', '金巴利 CAMPARI 12人/箱'),
        ('金巴利(報表) CAMPARI', '金巴利 CAMPARI 12入/'),
        ('思美諾夫伏特加 SMIRNOFF', '思美諾夫伏特加 12人/箱 SMIRNOFF'),
        ('軒尼斯HENNESSY [VS] VERY SPECIA', '軒尼斯 HENNESSY [VS] VERY SPECIAL'),
        ('馬丁米勒琴酒(藍色) MARTIN MILL', '馬丁米勒琴酒 (藍色) MARTIN MILLER'),
        ('尊美純愛爾蘭威士忌 JAME', '尊美醇愛爾蘭威士忌 JAMESON 12入/箱'),
        ('西班牙堤歐雪莉酒 TIO PEPE FINO', '西班牙堤歐雪莉酒TIO PEPE FINO S'), // 後面被裁到剩一個字母
        ('拉佛格10年 LAPHROAIG 10 YEARS', '拉佛格10年 LAPHROAIG 10 YEARS OL'),
        ('聖杰曼接骨木花利口酒 6人/箱 ST.', '聖杰曼接骨木花利口酒 ST. GERMAIN'), // 寫到欄位最後，後面整個字被裁掉
        ('約翰走路(黑牌) JOHNNIE WALKER-活', '約翰走路(黑牌)JOHNNIE WALKER'),
        ('OLD PARR 老伯12年 0.75L', 'OLD PARR 老怕12年 750ML'),
        ('帕干型法式苦艾 ORIGINAL', '帕于型法式苦艾酒 ORIGINAL'),
        ('高登琴酒 GORDON\'S', '高登琴酒 GORDON\'S GIN'), // 只多一個「GIN」
        ('Old Forester 86', 'OLD FORESTR 86'),
        ('La Herencia Espadín', 'LA HERENCIA ESPADIN'),
        ("GORDON'S LONDON DRY GIN", "GORDON'S GIN"), // 倫敦琴酒是種類，不是另一款
        ('TANQUERAY LONDON DRY', 'TANQUERAY GIN'),
        ('拉佛格10年 LAPHROAIG 10 YEARS OLD', '拉佛格10年 LAPHROAIG 10Y'), // 年數看數字，寫法不管
        ('Macallan 12年', 'Macallan 12'),
        ('Macallan 12年', 'MACALLAN 12 YEARS OLD'),
        ('百富12年', '百富 12'),
        ('帕里尼檸檬香甜酒 PALLINI LIMONCELLO', '帕里尼檸檬香甜酒 PALLINI LIMONCELLO LIQUEUR'), // 中文寫了是哪一種
        ('Jack Daniels Whiskey', 'JACK DANIELS WHISKY'),
        ('Añejo Espadín', 'An\u0303ejo Espadi\u0301n'), // 聲調分開存的
      ]) {
        expect(m(a, b), ItemMatch.yes, reason: '$a｜$b');
        expect(m(b, a), ItemMatch.yes, reason: '$b｜$a');
      }
      expect(m('亨利琴酒 HENDRICKS GIN', '[B]亨利琴酒 HENDRICKS GIN', pa: 1000, pb: 900), ItemMatch.yes); // 名字一樣，漲跌一點
      expect(m('九層塔', '九層塔', ub: ''), ItemMatch.yes); // 有一張沒寫單位
    });

    // 老闆 2026-12-27：「Tanqueray」和「Tanqueray Ten」是不同的酒，其他類似的也不能併在一起
    test('名字很像、其實不同的東西：同廠商、同單位、同價錢也不自動併', () {
      const different = [
        ['Tanqueray', 'Tanqueray Ten', 'Tanqueray Sevilla', 'Tanqueray Rangpur', 'Tanqueray Blackcurrant Royale'],
        ['坦奎利琴酒 TANQUERAY', '坦奎利琴酒 TANQUERAY TEN', '坦奎利10號琴酒 TANQUERAY TEN T10', '坦奎利琴酒 TANQUERAY SEVILLA'],
        ['Bombay', 'Bombay Sapphire', 'Bombay Bramble', 'Bombay Sapphire Premier Cru'],
        ['Smirnoff', 'Smirnoff Red', 'Smirnoff Black', 'Smirnoff Blue'],
        ['Gordon\'s Gin', 'Gordon\'s Pink Gin', 'Gordon\'s Sloe Gin', 'Gordon\'s Vodka'],
        ['高登琴酒 GORDON', '高登粉琴酒 GORDON', '高登琴酒 GORDON PINK', '高登琴酒 GORDON SLOE'],
        ['Johnnie Walker', 'Johnnie Walker Red Label', 'Johnnie Walker Black Label', 'Johnnie Walker Double Black', 'Johnnie Walker Gold Label', 'Johnnie Walker Blue Label', 'Johnnie Walker Green Label'],
        ['約翰走路(黑牌) JOHNNIE WALKER', '約翰走路(紅牌) JOHNNIE WALKER', '約翰走路(綠牌) JOHNNIE WALKER', '約翰走路(金牌) JOHNNIE WALKER', '約翰走路(藍牌) JOHNNIE WALKER', '約翰走路(雙黑) JOHNNIE WALKER'],
        ['Jameson', 'Jameson Black Barrel', 'Jameson Caskmates', 'Jameson Crested'],
        ['Bulleit Bourbon', 'Bulleit Rye', 'Bulleit'],
        ['布雷特波本威士忌 BULLEIT', '布雷特裸麥威士忌 BULLEIT', '布雷特波本威士忌 BULLEIT RYE'],
        ['美格波本威士忌 MAKER\'S MARK', '美格波本威士忌 MAKER\'S MARK 46', '美格波本威士忌 MAKER\'S MARK CASK'],
        ['玫瑰波本 FOUR ROSES', '玫瑰波本 FOUR ROSES SINGLE BARREL', '玫瑰波本 FOUR ROSES SMALL BATCH'],
        ['軒尼斯 HENNESSY VS', '軒尼斯 HENNESSY XO', '軒尼斯 HENNESSY VSOP', '軒尼斯 HENNESSY'],
        ['Remy Martin VSOP', 'Remy Martin XO', 'Remy Martin', 'Remy Martin Tercet'],
        ['格蘭菲迪12年 GLENFIDDICH', '格蘭菲迪15年 GLENFIDDICH', '格蘭菲迪18年 GLENFIDDICH'],
        ['麥卡倫12年 MACALLAN DOUBLE CASK', '麥卡倫12年 MACALLAN SHERRY OAK', '麥卡倫12年 MACALLAN TRIPLE CASK'],
        ['哈瓦那3年蘭姆酒 HAVANA CLUB', '哈瓦那7年蘭姆酒 HAVANA CLUB'],
        ['Bacardi Carta Blanca', 'Bacardi Carta Oro', 'Bacardi Carta Negra', 'Bacardi 8', 'Bacardi 151'],
        ['Martini Rosso', 'Martini Bianco', 'Martini Extra Dry', 'Martini Rosato'],
        ['多林 紅香艾酒 DOLIN', '多林 白香艾酒 DOLIN', '多林 乾香艾酒 DOLIN'],
        ['柯奇美國(白) COCCHI AMERICANO', '柯奇美國(粉) COCCHI AMERICANO', '柯奇美國(紅) COCCHI AMERICANO'],
        ['希瑪寶龍舌蘭(金) EL JIMADOR', '希瑪寶龍舌蘭(銀) EL JIMADOR'],
        ['Don Julio Blanco', 'Don Julio Reposado', 'Don Julio Anejo', 'Don Julio 1942'],
        ['Patron Silver', 'Patron Reposado', 'Patron Anejo', 'Patron XO Cafe'],
        ['修道院(綠) CHARTREUSE', '修道院(黃) CHARTREUSE'],
        ['MB 白可可 MARIE BRIZARD', 'MB 黑可可 MARIE BRIZARD', 'MB 白薄荷 MARIE BRIZARD', 'MB 綠薄荷 MARIE BRIZARD', 'MB 茉莉香 MARIE BRIZARD', 'MB 香蕉 MARIE BRIZARD'],
        ['MONIN 焦糖糖漿', 'MONIN 蔗糖糖漿', 'MONIN 香草糖漿', 'MONIN 香蕉糖漿', 'MONIN 艾草糖漿', 'MONIN 肉桂糖漿', 'MONIN 月桂糖漿', 'MONIN 桂花糖漿', 'MONIN 櫻花糖漿', 'MONIN 榛果糖漿', 'MONIN 芒果糖漿', 'MONIN 荔枝糖漿'],
        ['MONIN 草莓 STRAWBERRY', 'MONIN 藍莓 BLUEBERRY', 'MONIN 黑莓 BLACKBERRY', 'MONIN 青蘋果 GREEN APPLE', 'MONIN 百香果 PASSION FRUIT'],
        ['樂傑 水蜜桃 LEJAY', '樂傑 黑醋栗 LEJAY', '樂傑 紅醋栗 LEJAY', '樂傑 荔枝 LEJAY', '樂傑 草莓 LEJAY'],
        ['勒薩多 杏桃 LUXARDO', '勒薩多 櫻桃 LUXARDO', '勒薩多 黑櫻桃 LUXARDO', '勒薩多 血橙 LUXARDO'],
        ['芬味樹地中海通寧水 FEVER TREE', '芬味樹印度通寧水 FEVER TREE', '芬味樹頂級薑汁 FEVER TREE', '芬味樹接骨木花通寧水 FEVER TREE'],
        ['紀凡花果香琴酒(綠) GVINE', '紀凡花果香琴酒(藍) GVINE'],
        ['Fernet Branca', 'Branca Menta', 'Fernet Hunter'],
        ['Luxardo Cherry', 'Luxardo Sherry', 'Luxardo Maraschino'],
        ['Tanqueray 750ML', 'Tanqueray 1L'],
        ['Plymouth Dry Gin', 'Plymouth Sloe Gin'], ['Dolin Dry', 'Dolin Rouge', 'Dolin'], ['Johnnie Walker 12Y', 'Johnnie Walker 18Y', 'Johnnie Walker'],
        ['龍舌蘭酒', '龍舌蘭酒 PATRON', '龍舌蘭酒 CAZADORES'],
        ['氣泡酒 PROSECCO', '氣泡酒 CAVA', '氣泡酒'],
        ['無鹽奶油', '有鹽奶油', '發酵奶油', '鮮奶油'],
        ['檸檬', '黃檸檬', '萊姆', '無籽檸檬', '香水檸檬'],
        ['小黃瓜', '大黃瓜'], ['紅蘿蔔', '白蘿蔔'], ['青蔥', '洋蔥', '紅蔥'], ['紅葡萄', '白葡萄', '綠葡萄'],
        ['牛五花肉片', '豬五花肉片', '牛梅花肉片'], ['無骨雞腿排', '帶骨雞腿排', '無骨雞胸排'],
        ['高筋麵粉', '中筋麵粉', '低筋麵粉'], ['特級初榨橄欖油', '純橄欖油', '初榨橄欖油'],
      ];
      for (final group in different) {
        for (final a in group) {
          for (final b in group) {
            if (a != b) expect(m(a, b), isNot(ItemMatch.yes), reason: '$a｜$b');
            if (a != b) expect(m(a, b, pa: null), isNot(ItemMatch.yes), reason: '入庫頁沒有價錢可以對：$a｜$b');
          }
        }
      }
      // 多一個英文字的，連「很像」都不提：按錯一下就併在一起了
      expect(m('Tanqueray', 'Tanqueray Ten'), ItemMatch.no);
      expect(m('坦奎利琴酒 TANQUERAY', '坦奎利琴酒 TANQUERAY TEN'), ItemMatch.no);
      expect(m('MB 白可可 MARIE BRIZARD', 'MB 黑可可 MARIE BRIZARD'), ItemMatch.no);
    });

    test('入庫頁：明顯是另一樣的不用問，看不出來的才問', () {
      bool other(String a, String b) {
        final x = ItemFace(a, unit: '瓶', vendor: '甲'), y = ItemFace(b, unit: '瓶', vendor: '甲');
        expect(clearlyOther(x, y), clearlyOther(y, x), reason: '$a｜$b');
        return clearlyOther(x, y);
      }

      for (final (a, b) in const [
        ('Tanqueray', 'Tanqueray Ten'),
        ('坦奎利琴酒 TANQUERAY', '坦奎利10號琴酒 TANQUERAY TEN T10'),
        ('希瑪寶龍舌蘭(銀) EL JIMADOR BL', '希瑪寶龍舌蘭(金) JIMADOR REPOSA'),
        ('MB 茉莉香 500ML MARIE BRIZARD', 'MB 白可可 MARIE BRIZARD'),
        ('BULLEIT 布雷特波本威士忌', '布雷特裸麥威士忌 BULLEIT RYE'),
        ('希琳櫻桃香甜酒', '希琳杏桃香甜酒'),
      ]) {
        expect(other(a, b), isTrue, reason: '$a｜$b');
      }
      for (final (a, b) in const [
        ('白桃汁', '白桃果汁'),
        ('聖杰曼接骨木花利口酒 ST. GERMAIN', '聖杰曼接骨木花利口酒 ST.'), // 中文一樣，英文可能被裁掉
        ('軒尼斯 HENNESSY VS', '軒尼斯HENNESSY [VS] VERY SPECIA'),
        ('諾利帕(ORIGINAL)帕干型法式苦香', '諾利帕(ORIGINAL) 帕于型法式苦艾'), // 寫到欄位最後那個字常常讀錯
        ('BANHEZ ENSEMBLE 梅斯卡混合', 'BANHEZ ENSEMBLE 本赫梅斯卡混合'),
        ('拉佛格10年 LAPHROAIG 10 YEARS OL', '拉弗格 10年(活動檔) LAPHROAIG 10Y ISLAY'),
        ('亨利爵士琴酒', "Hendrick's Gin"),
      ]) {
        expect(other(a, b), isFalse, reason: '$a｜$b');
      }
    });

    test('名字很長不代表後面被裁掉：最後是包裝、活動、容量的，名字已經寫完了', () {
      for (final (a, b) in const [
        ("Jack Daniel's(報表) 750ml 12入/箱", "Jack Daniel's Honey"),
        ('傑克丹尼威士忌 JACK DANIELS 750ML 12入/箱', '傑克丹尼威士忌 JACK DANIELS HONEY'),
        ('坦奎利琴酒 TANQUERAY 750ML 12入/箱', '坦奎利琴酒 TANQUERAY TEN'),
        ('Fever-Tree Ginger Beer 200ml', 'Fever-Tree Ginger Ale'),
        ('Fever-Tree Ginger Beer(活動)', 'Fever-Tree Ginger Ale'),
        ('台灣菸酒金牌啤酒330ML 24入/箱', '台灣菸酒金牌啤酒禮盒'),
        // 短的那個字本身就是完整的字，不是裁剩的
        ('Monin Grape', 'Monin Grapefruit'),
        ('Monin Lemon', 'Monin Lemongrass'),
        ('Monin Rose', 'Monin Rosemary'),
        ('Monin Blue', 'Monin Blueberry'),
        ('De Kuyper Peach', 'De Kuyper Peachtree'),
        ('莫林糖漿 MONIN GRAPE', '莫林糖漿 MONIN GRAPEFRUIT'),
      ]) {
        expect(m(a, b), ItemMatch.no, reason: '$a｜$b');
        expect(m(b, a), ItemMatch.no, reason: '$b｜$a');
      }
      // 真的寫到最後的，後面可能還有字：問人，不自己併
      for (final (a, b) in const [
        ("The Glenlivet Founder's Reserve", "The Glenlivet Founder's Reserve American Oak"),
        ('坦奎利琴酒 750ML 12入/箱 TANQUERAY', '坦奎利琴酒 TANQUERAY TEN'),
        ('Monin Rasp', 'Monin Raspberry'),
      ]) {
        expect(m(a, b), ItemMatch.ask, reason: '$a｜$b');
        expect(m(b, a), ItemMatch.ask, reason: '$b｜$a');
      }
    });

    test('名字很短、只寫中文，只差一個常讀錯的字：價錢一樣就是同一樣，對不起來的問人', () {
      for (final (a, b) in const [('10號琴酒', '10號零酒'), ('琴酒', '零酒'), ('龐貝琴酒', '龐貝零酒'), ('T10 琴酒', 'T10 零酒'), ('伯朗咖啡', '怕朗咖啡'), ('干邑', '于邑')]) {
        expect(m(a, b), ItemMatch.yes, reason: '$a｜$b');
        expect(m(b, a), ItemMatch.yes, reason: '$b｜$a');
        expect(m(a, b, pb: 520), ItemMatch.ask, reason: '價錢不一樣 $a｜$b');
        expect(m(a, b, slip: true), ItemMatch.ask, reason: '同一張單 $a｜$b');
        expect(matchItems(ItemFace(a, unit: '瓶', vendor: '甲'), ItemFace(b, unit: '瓶', vendor: '甲')), ItemMatch.ask, reason: '沒有價錢 $a｜$b');
      }
    });

    test('分不出來的：不自動併，讓人決定', () {
      expect(m('費拓卡門特級皮斯可 750ML', '奧拓卡門特級皮斯可 750ML'), ItemMatch.ask); // 差一個字、沒有英文可以對
      expect(m('普雷森三星蘭姆酒 PLANTATION', '睿雷森三星蘭姆酒 PLANTATION'), ItemMatch.ask); // 不是常讀錯的字
      expect(m('坦奎利10號琴酒 TANQUERAY TEN T10', '坦奎利10號零酒 TANQUERAY TEN T10', pb: 520), ItemMatch.ask); // 價錢也不一樣
      expect(m('坦奎利10號琴酒 TANQUERAY TEN T10', '坦奎利10號零酒 TANQUERAY TEN T10', slip: true), ItemMatch.ask); // 同一張單上兩行都有
      expect(m('活勝獅蘇打水 SODA', '勝獅蘇打水 SODA'), ItemMatch.ask);
      expect(m('高登琴酒 GORDON', '高登琴酒 GORDON', pb: 900), ItemMatch.ask); // 名字一樣、價錢差很多
      expect(m('金巴利', '金巴利 CAMPARI'), ItemMatch.ask); // 有一張沒寫英文
      expect(m('Campari', '金巴利 CAMPARI'), ItemMatch.ask); // 有一張沒寫中文
      expect(m("GORDON'S", "高登粉紅琴酒 GORDON'S"), ItemMatch.ask); // 中文才寫得出是哪一款
      expect(m('Tanqueray', '坦奎利10號琴酒 TANQUERAY TEN T10'), ItemMatch.no);
    });
    test('單位、廠商、一箱幾瓶不同：不是同一樣', () {
      expect(m('可口可樂', '可口可樂', ua: '罐', ub: '箱'), ItemMatch.no);
      expect(m('朝日啤酒 ASAHI 24入/箱', '朝日啤酒 ASAHI 12入/箱', ua: '箱', ub: '箱'), ItemMatch.no);
      expect(m('高登琴酒 GORDON', '高登琴酒 GORDON', vb: '乙酒商'), ItemMatch.no);
      expect(m('高登琴酒 GORDON', '高登琴酒 GORDON', va: '', vb: ''), ItemMatch.no); // 不知道是哪一家
    });
  });

  group('報價表', () {
    String? group(String c) => {'d': 'drink', 'f': 'food', 'm': 'other'}[c];
    final since = DateTime(2026, 12, 28);
    QuoteLine line(String name, double price, int day, {int month = 12, String? unit = '瓶', String? vendor = '甲酒商', String cat = 'd', int hour = 12, bool stocked = false, String? stockName}) =>
        QuoteLine(name: name, unit: unit, unitPrice: price, qty: 1, date: DateTime(2026, month, day), at: DateTime(2026, month, day, hour), vendor: vendor, categoryCode: cat,
            stocked: stocked || stockName != null, stockName: stockName);
    List<ItemQuote> build(List<QuoteLine> lines, [List<QuoteEdit> edits = const [], bool Function(String?)? skip]) =>
        buildQuotes(lines, edits, group, askSince: since, skipVendor: skip);
    const gin = '坦奎利10號琴酒 TANQUERAY TEN T10', typo = '坦奎利10號零酒 TANQUERAY TEN T10';

    test('讀錯字的併成一項：單價看最近一次，名字用沒讀錯、沒有包裝寫法的那個', () {
      final q = build([line(typo, 1000, 14), line(gin, 1000, 21)]).single;
      expect([q.name, q.price, q.date.day, q.also.map((a) => a.name).toList(), q.pending], [gin, 1000, 21, [typo], false]);
      final late = build([line(gin, 1000, 1), line(typo, 1020 - 20, 2), line(typo, 1000, 20)]).single; // 讀錯的比較多、比較近
      expect([late.name, late.date.day], [gin, 20]);
      final pack = build([line('金巴利 CAMPARI 12人/箱', 570, 1), line('金巴利 CAMPARI 12入/箱', 570, 2), line('金巴利 CAMPARI', 570, 3), line('金巴利(活動) CAMPARI', 570, 4)]).single;
      expect(pack.name, '金巴利 CAMPARI');
      // 都一樣乾淨：常出現的，再來最近的
      expect(build([line('Zubrowka', 500, 1), line('ZUBROWKA ', 500, 2)]).single.name, 'ZUBROWKA');
    });
    test('小數點不見就會撞在一起的：1.8L 和 18L 各自一項；以前用舊寫法記的修改照樣認得（GPT 驗收 PQ27）', () {
      final oil = [line('沙拉油 1.8L', 150, 1), line('沙拉油 18L', 900, 2)];
      expect({for (final q in build(oil)) q.name: q.price}, {'沙拉油 1.8L': 150, '沙拉油 18L': 900});
      for (final (a, b) in const [('1.5L', '15L'), ('1/2 奶油', '12 奶油'), ('A 12 24', 'A 1224'), ('3/8 薯條', '3.8 薯條'), ('5-10 號', '510 號')]) {
        expect(quoteKey(a, '瓶'), isNot(quoteKey(b, '瓶')), reason: '$a｜$b');
      }
      // 只差空格、符號的還是同一個
      for (final (a, b) in const [('沙拉油 1.8L', '沙拉油1.8 L'), ('ZUBROWKA ', 'Zubrowka'), ('薯條（3/8）', '薯條 3/8'), ('St. Germain', 'ST GERMAIN')]) {
        expect(quoteKey(a, '瓶'), quoteKey(b, '瓶'), reason: '$a｜$b');
      }
      // 2026-12-27 以前存的鍵沒有小數點：只有 1.8L 的時候認得，存回去也是同一列
      const old = QuoteEdit(key: '沙拉油18l|瓶', name: '大瓶沙拉油');
      final one = build([oil.first], const [old]).single;
      expect([one.name, one.key, one.pending], ['大瓶沙拉油', '沙拉油18l|瓶', false]);
      expect(one.toHide().single.key, '沙拉油18l|瓶');
      // 兩種都有：那一列是 18L 的
      expect({for (final q in build(oil, const [old])) q.price: q.name}, {150: '沙拉油 1.8L', 900: '大瓶沙拉油'});
      // 剛進的那一行找得到自己是哪一項
      expect([for (final l in oil) quoteOf(build(oil, const [old]), l)?.price], [150, 900]);
      expect(quoteOf(build([oil.first], const [old]), oil.first)?.name, '大瓶沙拉油');
      expect(quoteOf(build(oil), line('沒進過的', 1, 1)), isNull);
    });
    test('本來就在表上的，滿一年後舊的進貨看不到了，也不會變成「第一次進」（Codex #560）', () {
      QuoteLine later(String name, {String vendor = '甲酒商', String unit = '瓶'}) => QuoteLine(
          name: name, unit: unit, unitPrice: 1100, qty: 1, date: DateTime(2028, 1, 5), at: DateTime(2028, 1, 5, 12), vendor: vendor, categoryCode: 'd');
      List<ItemQuote> read(QuoteLine now, List<QuoteLine> past) => buildQuotes([now], const [], group, askSince: since, past: past);
      expect(read(later(gin), const []).single.pending, isTrue);
      final q = read(later(gin), [line(gin, 900, 14, month: 11)]).single;
      expect([q.pending, q.price, q.previous, q.date.year, q.also], [false, 1100, null, 2028, isEmpty], reason: '一年前的單價不拿來比');
      expect(read(later(gin), [line(typo, 1100, 14, month: 11)]).single.pending, isFalse, reason: '以前那次讀錯字，一樣認得');
      // 真的第一次進的還是要問
      expect(read(later('Tanqueray'), [line('Tanqueray Ten', 1000, 14, month: 11)]).single.pending, isTrue);
      expect(read(later(gin, vendor: '乙酒商'), [line(typo, 1100, 14, month: 11)]).single.pending, isTrue, reason: '另一家的');
      // 一年多沒進的不會跑回表上
      expect(read(later(gin), [line('高登琴酒 GORDON', 900, 14, month: 11)]).map((x) => x.name), [gin]);
    });
    test('AI 自己沒把握是哪一樣的：名字照單子上寫的，不會變成兩個同名（GPT 第三輪）', () {
      const doubt = 'Tanqueray（疑似 Ten）';
      final kept = build([line('Tanqueray', 100, 1), line(doubt, 200, 29, stocked: true)]); // 入庫頁確認過，直接在表上
      expect({for (final x in kept) x.name: (x.price, x.listed)}, {'Tanqueray': (100, true), doubt: (200, true)});
      final ask = build([line('Tanqueray', 100, 1), line(doubt, 100, 29)]).firstWhere((x) => x.pending);
      expect([ask.name, ask.like?.name], [doubt, 'Tanqueray']);
      // 老闆說是同一樣的：名字用原本那一項；只是在說看不清楚的註記照樣拿掉
      final same = build([line('Tanqueray', 100, 1), line(doubt, 100, 29)], [QuoteEdit(key: quoteKey(doubt, '瓶'), sameAs: quoteKey('Tanqueray', '瓶'))]).single;
      expect([same.name, same.also.single.name], ['Tanqueray', doubt]);
      expect(build([line('檸檬（手寫，字跡潦草）', 30, 1)]).single.name, '檸檬');
    });
    test('入庫時人選好是哪一樣的：用他選的庫存品名，之後寫清楚的也是同一項（GPT 第三輪）', () {
      const doubt = 'Tanqueray（疑似 Ten）', ten = 'Tanqueray Ten';
      final plain = line('Tanqueray', 100, 1, stockName: 'Tanqueray'), told = line(doubt, 200, 27, stockName: ten);
      Map<String, double> prices(List<QuoteLine> l, [List<QuoteEdit> edits = const []]) => {for (final x in build(l, edits)) if (x.listed) x.name: x.price};
      expect(prices([plain, told]), {'Tanqueray': 100, ten: 200});
      expect(prices([plain, told, line(ten, 260, 28)]), {'Tanqueray': 100, ten: 260}, reason: '漲價也還是同一項，不會變兩個同名的');
      expect(prices([plain, line(doubt, 110, 27, stockName: 'Tanqueray')]), {'Tanqueray': 110}, reason: '他選的是原本那一款');
      // 沒有這種註記的照單子上寫的，不換成庫存的名字；老闆在單價表改過、加入過的照他改的
      expect(prices([line('坦奎利琴酒', 300, 27, stockName: '琴酒')]), {'坦奎利琴酒': 300});
      expect(prices([told], [QuoteEdit(key: quoteKey(doubt, '瓶'), name: '坦奎利十號')]), {'坦奎利十號': 200});
    });
    test('超過一年的那些，滿一年才開始讀、只讀開始問之前登記的', () async {
      final asked = <Uri>[];
      final db = PostgrestClient('https://demo.invalid', httpClient: MockClient((req) async {
        asked.add(req.url);
        return http.Response(jsonEncode([
          {'item_name': 'ROKU', 'qty': 2, 'unit': '瓶', 'unit_price': 710, 'purchases': {'store_id': 's', 'purchase_date': '2026-11-03', 'created_at': '2026-11-03T04:00:00+00:00', 'category_code': 'd', 'vendor_name': 'A', 'suppliers': null}},
        ]), 200, request: req, headers: {'content-type': 'application/json'});
      }));
      Future<int> read(DateTime now, {bool past = true}) async => (await readQuoteLines(db, 's', now: now, past: past)).length;
      expect([await read(DateTime(2026, 12, 28)), await read(DateTime(2027, 10, 31)), asked.length], [0, 0, 0]);
      expect(await read(DateTime(2027, 11, 1)), 1);
      final q = asked.single.queryParametersAll;
      expect([q['purchases.purchase_date'], q['purchases.created_at']], [['lt.2026-11-01'], ['lt.2026-12-26T16:00:00.000Z']]);
      await read(DateTime(2027, 11, 1), past: false);
      expect([asked.last.queryParametersAll['purchases.purchase_date'], asked.last.queryParametersAll['purchases.created_at']], [['gte.2026-11-01'], null]);
    });
    test('資料庫還沒更新（0379）：改價、拿掉、加回來照原本的寫法存；同一樣沒有地方記，請他晚點再試（Codex #560）', () async {
      var updated = false; // 資料庫更新了沒
      final sent = <String>[];
      final db = PostgrestClient('https://demo.invalid', httpClient: MockClient((req) async {
        final at = req.url.path.split('/').last, body = req.body.isEmpty ? null : jsonDecode(req.body);
        http.Response reply(Object json, [int status = 200]) => http.Response.bytes(utf8.encode(jsonEncode(json)), status, request: req, headers: {'content-type': 'application/json'});
        if (at == 'purchase_quote_save') {
          if (!updated) return reply({'code': 'PGRST202', 'message': 'Could not find the function'}, 404);
          sent.add('save ${[for (final r in body['p_rows']) '${r['key']} ${r['same_as']} ${r['gone'] ?? r['hidden']}'].join('、')}');
          return reply([for (final r in body['p_rows']) if (r['gone'] == null) {'item_key': r['key'], 'updated_at': 'v2'}]);
        }
        if (req.method == 'DELETE') {
          sent.add('delete ${req.url.queryParameters['item_key']}');
          return reply(const []);
        }
        expect([at, req.url.queryParameters['on_conflict'], body['store_id'], body.containsKey('same_as')], ['purchase_quote_edits', 'store_id,item_key', 's', false]);
        sent.add('${body['item_key']} ${body['name']} ${(body['unit_price'] as num?)?.toInt()} ${body['hidden']}');
        return reply([{'item_key': body['item_key'], 'updated_at': 'v1'}]);
      }));
      final q = build([line(typo, 1000, 14), line(gin, 1000, 21)]).single;
      final a = q.key, b = q.keys.firstWhere((k) => k != q.key);
      Future<Object> save(List<QuoteEdit> rows, {List<String> gone = const []}) async {
        sent.clear();
        return saveQuoteEdits(db, 's', rows, seen: q.seen, gone: gone);
      }
      expect(await save(q.toEdit(QuoteEdit(key: a, name: '坦奎利', unitPrice: 990))), {a: 'v1'});
      expect(sent, ['$a 坦奎利 990 false'], reason: '讀錯字的那個寫法，讀的時候會自己併進來');
      expect(await save(q.toHide()), {a: 'v1', b: 'v1'});
      expect(sent, ['$a null null true', '$b null null true'], reason: '兩種寫法都要拿掉，不然又從另一個冒出來');
      await save(const [], gone: [a, b]);
      expect(sent.single, startsWith('delete in.'));
      await expectLater(save(q.toMerge('別項|瓶')), throwsA(predicate((e) => '$e'.contains('系統正在更新'))));
      expect(sent, isEmpty);
      updated = true;
      expect(await save(q.toHide()), {a: 'v2', b: 'v2'});
      expect(sent, ['save $a null true、$b $a false']);
    });
    // 「Campari」跟哪個容量都對得上：兩個容量不同的不能靠它混成一項
    test('容量、單位、一箱幾瓶不同的，不會靠中間沒寫的那個寫法併在一起', () {
      Map<String, int> sizes(List<QuoteLine> l) => {for (final q in build(l)) for (final k in q.keys) k.split('|').first: q.keys.length};
      for (final (names, units) in const [
        (['Campari', 'Campari 700ml', 'Campari 1000ml'], ['瓶', '瓶', '瓶']),
        (['Campari 700ml', 'Campari', 'Campari 1000ml'], ['瓶', '瓶', '瓶']),
        (['檸檬', '檸檬', '檸檬'], [null, '顆', '公斤']),
        (['可口可樂 COCA COLA', '可口可樂 COCA COLA 24入/箱', '可口可樂 COCA COLA 12入/箱'], ['箱', '箱', '箱']),
      ]) {
        final q = build([for (var i = 0; i < 3; i++) line(names[i], 600, i + 1, unit: units[i])]);
        expect(q.map((x) => x.keys.length).toList()..sort(), [1, 2], reason: '$names $units');
        final last = q.firstWhere((x) => x.keys.contains(quoteKey(names[2], units[2])));
        expect(last.keys, hasLength(1), reason: '${names[2]} 自己一項');
        expect(last.like, isNull, reason: '看得出來不同，不用問');
      }
      expect(sizes([line('Campari 700ml', 600, 1), line('Campari 1000ml', 600, 2)]).values, [1, 1]);
      // 老闆自己說是同一樣的照他說的，之後的寫法跟著
      final mine = build([line('Campari 700ml', 600, 1), line('Campari 1000ml', 600, 2), line('Campari 1000ml 12入/箱', 600, 3)],
          [QuoteEdit(key: quoteKey('Campari 700ml', '瓶')), QuoteEdit(key: quoteKey('Campari 1000ml', '瓶'), sameAs: quoteKey('Campari 700ml', '瓶'))]);
      expect(mine.single.keys, hasLength(3));
    });
    test('老闆改過名字的：之後讀到別的寫法照樣併進來，名字留老闆改的', () {
      final q = build([line(typo, 1000, 14), line(gin, 1000, 29)], [QuoteEdit(key: quoteKey(typo, '瓶'), name: '坦奎利 10 號')]).single;
      expect([q.name, q.price, q.date.day, q.pending], ['坦奎利 10 號', 1000, 29, false]);
      // 名字改短了、沒寫英文：英文照原本單子上的比，粉紅的那一款不會併進來
      final short = build([line('金巴利(餐酒) CAMPARI 12入/箱', 570, 1), line('金巴利(報表) CAMPARI 12人/箱', 570, 15), line('金巴利 CAMPARI PINK', 570, 16)],
          [QuoteEdit(key: quoteKey('金巴利(餐酒) CAMPARI 12入/箱', '瓶'), name: '金巴利')]);
      expect({for (final x in short) x.name: x.keys.length}, {'金巴利': 2, '金巴利 CAMPARI PINK': 1});
      // 改過的名字也拿來認：讀到的跟改過的一樣
      final r = build([line('冷凍水產', 60, 14), line('廣島生蠔', 60, 29)], [QuoteEdit(key: quoteKey('冷凍水產', '瓶'), name: '廣島生蠔')]).single;
      expect([r.name, r.date.day], ['廣島生蠔', 29]);
    });
    test('重複的有一項拿掉過、另一項還在：算還在；兩項都拿掉才是拿掉', () {
      final lines = [line(typo, 1000, 14), line(gin, 1000, 21)];
      final kept = build(lines, [QuoteEdit(key: quoteKey(typo, '瓶'), hidden: true)]).single;
      expect([kept.hidden, kept.name, kept.also.length], [false, gin, 1]);
      final gone = build(lines, [for (final n in [typo, gin]) QuoteEdit(key: quoteKey(n, '瓶'), hidden: true)]).single;
      expect(gone.hidden, isTrue);
    });
    test('第一次進的放待確認；開始問之前就有的、決定過的不問；同一樣連買三次只問一次', () {
      final lines = [line('舊的琴酒 OLD', 500, 20), line('新的琴酒 NEW', 600, 28), line('新的琴酒 NEW', 610, 29), line('新的琴酒 NEW 12入/箱', 610, 30)];
      final rows = build(lines);
      expect({for (final r in rows) r.name: r.pending}, {'新的琴酒 NEW': true, '舊的琴酒 OLD': false});
      expect(rows.firstWhere((r) => r.pending).price, 610);
      expect(build(lines, [QuoteEdit(key: quoteKey('新的琴酒 NEW', '瓶'))]).any((r) => r.pending), isFalse); // 按過「加入」
      expect(buildQuotes(lines, const [], group).any((r) => r.pending), isFalse); // 沒給開始的時間：不問
    });
    test('掌燈確認入庫過的：看過了，不再問一次要不要放；拿掉過的照樣拿掉', () {
      final lines = [line('新的琴酒 NEW', 600, 28, stocked: true), line('新的琴酒 NEW 12入/箱', 610, 29), line('沒入庫的酒 OTHER', 300, 29)];
      expect({for (final r in build(lines)) r.name: r.pending}, {'新的琴酒 NEW': false, '沒入庫的酒 OTHER': true});
      expect(build(lines, [QuoteEdit(key: quoteKey('新的琴酒 NEW', '瓶'), hidden: true)]).firstWhere((r) => r.name == '新的琴酒 NEW').hidden, isTrue);
      // 後來那張才入庫的也算
      expect(build([line('新的琴酒 NEW', 600, 28), line('新的琴酒 NEW 12入/箱', 610, 29, stocked: true)]).single.pending, isFalse);
    });
    test('運費、服務費、折扣不是貨：不列也不問；老闆自己加過、改過的留著（GPT 驗收 PQ27-06）', () {
      final fee = line('宅配費', 150, 29, unit: null), gin29 = line(gin, 1000, 29);
      expect(build([fee, gin29]).map((r) => r.name), [gin]);
      final kept = build([fee], [QuoteEdit(key: quoteKey('宅配費', null), name: '黑貓宅配')]).single;
      expect([kept.name, kept.listed], ['黑貓宅配', true]);
    });
    test('自己改了單位和單價（一箱改一罐）：不跟一箱的單價比漲跌；之後又整箱進，單位、單價一起換回來（GPT 驗收 PQ27-10）', () {
      final box = [line('通寧水 200ml', 720, 1, unit: '箱')];
      final can = QuoteEdit(key: quoteKey('通寧水 200ml', '箱'), unit: '罐', unitPrice: 30, asOf: DateTime(2026, 12, 1), asOfAt: DateTime(2026, 12, 1, 12));
      final q = build(box, [can]).single;
      expect([q.unit, q.price, q.previous], ['罐', 30, null]);
      final again = build([...box, line('通寧水 200ml', 744, 20, unit: '箱')], [can]).single;
      expect([again.unit, again.price, again.previous], ['箱', 744, 720]);
      // 只改單價、只改單位的照舊
      final price = build(box, [QuoteEdit(key: can.key, unitPrice: 700, asOf: can.asOf, asOfAt: can.asOfAt)]).single;
      expect([price.unit, price.price, price.previous], ['箱', 700, 720]);
      final unit = build([...box, line('通寧水 200ml', 744, 20, unit: '箱')], [QuoteEdit(key: can.key, unit: '件')]).single;
      expect([unit.unit, unit.price, unit.previous], ['件', 744, 720]);
    });
    test('按過「不用」的：之後再進、讀成別的寫法都不再問', () {
      final rows = build([line('花束 FLOWER', 350, 28), line('花束 FLOWER', 360, 29), line('花束(活動) FLOWER', 360, 30)], [QuoteEdit(key: quoteKey('花束 FLOWER', '瓶'), hidden: true)]);
      expect([rows.single.hidden, rows.single.pending], [true, false]);
    });
    test('跟現有的很像但不確定：放待確認，寫出像哪一項', () {
      final rows = build([line('費拓卡門特級皮斯可 750ML', 500, 1), line('奧拓卡門特級皮斯可 750ML', 500, 29), line('MB 白可可 MARIE BRIZARD', 400, 1), line('MB 黑可可 MARIE BRIZARD', 400, 29)]);
      final [ask, dark] = [for (final r in rows) if (r.pending) r];
      expect([ask.name, ask.like?.name, ask.like?.key], ['奧拓卡門特級皮斯可 750ML', '費拓卡門特級皮斯可 750ML', quoteKey('費拓卡門特級皮斯可 750ML', '瓶')]);
      expect([dark.name, dark.like], ['MB 黑可可 MARIE BRIZARD', null]);
      // 兩項都符合：不猜，讓人決定
      final two = build([
        line('裸麥威士忌 BULLEIT RYE', 700, 1), line('裸麥威士忌 BULLEIT RYE', 700, 2, unit: '支'),
        line('裸麥威士忌 BULLEIT RYE', 700, 29, unit: null),
      ]);
      expect(two.where((r) => r.pending).single.unit, isNull);
    });
    test('按「是新的」記住：之後價錢變一樣也不會自己併過去（Codex #560）', () {
      final lines = [line('Campari', 100, 1), line('Campari 12入/箱', 200, 29)];
      final ask = build(lines).firstWhere((r) => r.pending);
      expect(ask.like?.name, 'Campari');
      final saved = ask.toList(alone: true);
      final later = [...lines, line('Campari 12入/箱', 100, 30)];
      expect(build(later, saved).map((r) => (r.name, r.price, r.listed)).toSet(), {('Campari', 100, true), ('Campari 12入/箱', 100, true)});
      // 順手改了品名的也一樣
      expect(build(later, ask.toList(name: '金巴利大瓶', alone: true)).map((r) => (r.name, r.listed)).toSet(), {('Campari', true), ('金巴利大瓶', true)});
    });
    test('按「同一樣」記住：掛到那一項；拆開的自己一項，不再自動併', () {
      final white = quoteKey('MB 白可可 MARIE BRIZARD', '瓶'), dark = quoteKey('MB 黑可可 MARIE BRIZARD', '瓶');
      final lines = [line('MB 白可可 MARIE BRIZARD', 500, 1), line('MB 黑可可 MARIE BRIZARD', 520, 29)];
      final q = build(lines, [QuoteEdit(key: dark, sameAs: white)]).single;
      expect([q.key, q.price, q.previous, q.keys], [white, 520, 500, {white, dark}]);
      final split = build([line(gin, 1000, 1), line(typo, 1000, 2)], [QuoteEdit(key: quoteKey(typo, '瓶'), sameAs: quoteKey(typo, '瓶'))]);
      expect(split.map((r) => (r.name, r.pending, r.hidden)).toSet(), {(gin, false, false), (typo, false, false)});
      // 掛過去的那一項最近一年沒進了：照舊用那一項的名字
      final far = build([line('MB 黑可可 MARIE BRIZARD', 520, 29)], [QuoteEdit(key: dark, sameAs: white), QuoteEdit(key: white, name: '白可可')]).single;
      expect([far.key, far.name, far.price], [white, '白可可', 520]);
      // 互相指來指去、指到不見的：各自一項，不能不見
      expect(build(lines, [QuoteEdit(key: dark, sameAs: white), QuoteEdit(key: white, sameAs: dark)]), hasLength(2));
      expect(build([line('MB 黑可可 MARIE BRIZARD', 520, 29)], [QuoteEdit(key: dark, sameAs: white)]).single.pending, isFalse);
    });
    test('掛在別項上的寫法，那一項後來又自己併到另一項：三個都還在同一項裡', () {
      const a = '坦奎利10號琴酒 TANQUERAY TEN T10', b = '坦奎利10號零酒 TANQUERAY TEN T10', c = 'T10 琴酒';
      final q = build([line(a, 1000, 1), line(a, 1000, 2), line(b, 1000, 3), line(c, 1010, 4)], [QuoteEdit(key: quoteKey(c, '瓶'), sameAs: quoteKey(b, '瓶'))]).single;
      expect([q.name, q.price, q.keys.length], [a, 1010, 3]);
    });
    test('看不清楚的、設定不進報價的廠商不列；老闆自己改過名字的留著', () {
      final blur = line('（手寫品名看不清楚）', 53, 26, vendor: '乙水果行', cat: 'f'), melon = line('香瓜', 60, 26, unit: '顆', vendor: '乙水果行', cat: 'f');
      expect(build([blur, melon]).map((r) => r.name), ['香瓜']);
      expect(build([blur, melon], const [], (v) => v == '乙水果行'), isEmpty);
      final fixed = build([blur, melon], [QuoteEdit(key: quoteKey(blur.name, '瓶'), name: '生薑')], (v) => v == '乙水果行').single;
      expect([fixed.name, fixed.price], ['生薑', 53]);
      expect(build([blur], [QuoteEdit(key: quoteKey(blur.name, '瓶'), hidden: true)]), isEmpty); // 拿掉過的看不清楚也不用再列在「已拿掉」
      expect(build([line('帕干型法式苦艾?', 900, 1)]).single.name, '帕干型法式苦艾');
    });
    test('按下去記的那幾列：拿掉不會從別的寫法又冒出來，放回去整項回來', () {
      final lines = [line(gin, 1000, 1), line(typo, 1000, 2), line(typo, 1000, 29)];
      List<ItemQuote> after(List<QuoteEdit> e) => build(lines, e);
      final q = after(const []).single;
      final hid = after(q.toHide());
      expect([hid.single.hidden, hid.single.keys.length], [true, 2]);
      final back = {for (final e in [...q.toHide(), ...hid.single.toList()]) e.key: e}.values.toList();
      expect([after(back).single.listed, after(back).single.keys.length], [true, 2]);
      expect(after(q.toList(name: '十號琴酒')).single.name, '十號琴酒');
      expect([after(q.toRestore()).single.edited, after(q.toRestore()).single.pending], [false, false]);
    });
    test('拆開：兩邊各一項、都不用再問；拆掉的是主要的那個，改過的名字和單價留給另一項', () {
      final lines = [line(gin, 1000, 1), line(gin, 1000, 2), line(typo, 1000, 29)];
      final q = build(lines).single;
      final a = build(lines, q.toSplit(quoteKey(typo, '瓶')));
      expect(a.map((r) => (r.name, r.listed)).toSet(), {(gin, true), (typo, true)});
      // 主要的那個（先進的）是讀錯的，畫面上用的是比較常出現的
      final odd = [line(typo, 1000, 1), line(gin, 1000, 28), line(gin, 1000, 29), line('坦奎利10號寧酒 TANQUERAY TEN T10', 1000, 30)];
      final named = [QuoteEdit(key: quoteKey(typo, '瓶'), name: '十號琴酒', group: 'misc')];
      final p = build(odd, named).single;
      expect([p.key, p.shownKey, p.keys.length], [quoteKey(typo, '瓶'), quoteKey(gin, '瓶'), 3]);
      final b = build(odd, p.toSplit(p.key));
      expect(b.map((r) => (r.name, r.group, r.listed, r.keys.length)).toSet(), {('十號琴酒', 'misc', true, 2), (typo, 'drink', true, 1)});
    });
    test('拆開之後照樣可以拿掉、放回去；拿掉的不會又被別的寫法帶回來（Codex #560）', () {
      final lines = [line(gin, 1000, 1), line(gin, 1000, 2), line(typo, 1000, 29)];
      final saved = {for (final e in build(lines).single.toSplit(quoteKey(typo, '瓶'))) e.key: e};
      ItemQuote alone() => build(lines, saved.values.toList()).firstWhere((r) => r.key == quoteKey(typo, '瓶'));
      for (final e in alone().toHide()) {
        saved[e.key] = e;
      }
      expect([alone().hidden, alone().listed, alone().keys.length], [true, false, 1]);
      for (final e in alone().toList()) {
        saved[e.key] = e;
      }
      expect([alone().hidden, alone().listed, alone().keys.length], [false, true, 1]);
    });
    test('主要的那一項最近一年沒進、又沒改過名字：很像的新寫法照樣問，不會整張表讀不出來（Codex #560）', () {
      final main = quoteKey('金巴利 CAMPARI 1L裝', '瓶'), old = quoteKey('金巴利 CAMPARI', '瓶');
      final rows = build([line('金巴利 CAMPARI', 500, 20), line('金巴利 CAMPARI 12入/箱', 900, 29)],
          [QuoteEdit(key: main), QuoteEdit(key: old, sameAs: main)]);
      expect(rows.map((r) => (r.name, r.pending, r.like?.name)).toSet(), {('金巴利 CAMPARI', false, null), ('金巴利 CAMPARI 12入/箱', true, '金巴利 CAMPARI')});
    });
    test('併過去：這一項的每種寫法都跟著走；之後再讀到類似的也認得', () {
      final lines = [
        line('費拓卡門特級皮斯可 750ML', 750, 1), line('奧拓卡門特級皮斯可 750ML', 750, 28), line('奧拓卡門特級皮斯可 750ML 6入/箱', 750, 29),
      ];
      final ask = build(lines).firstWhere((r) => r.pending);
      expect([ask.keys.length, ask.like?.name], [2, '費拓卡門特級皮斯可 750ML']);
      final merged = [...ask.toMerge(ask.like!.key)];
      expect([build(lines, merged).single.keys.length, build(lines, merged).single.pending, build(lines, merged).single.name], [3, false, '費拓卡門特級皮斯可 750ML']);
      final later = build([...lines, line('奧拓卡門特級皮斯可 750ML 12人/箱', 760, 30)], merged).single;
      expect([later.price, later.keys.length], [760, 4]);
    });
    test('英文單據的 btl 寫成瓶', () {
      final q = build([line('Tanqueray Ten', 1000, 1, unit: 'btl'), line('Tanqueray Ten', 1000, 2), line('Zubrowka', 500, 3, unit: 'bt1')]);
      expect(q.map((r) => (r.name, r.unit, r.keys.length)), [('Tanqueray Ten', '瓶', 2), ('Zubrowka', '瓶', 1)]);
    });
    test('同一張單上差一個字的兩行：不是同一樣', () {
      expect(build([line(gin, 1000, 21), line(typo, 1000, 21)]), hasLength(2));
    });
  });
}
