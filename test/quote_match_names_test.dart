// 認品名的規則拿六百多樣市售商品試（老闆 2026-12-27：Tanqueray 和 Tanqueray Ten 是不同的酒，其他類似的也不能併在一起）。
// 每一樣都是不同的東西：不管怎麼寫，都不能自動併到別樣；同一樣的不同寫法要回到自己那一項。
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/purchase_items_math.dart';
import 'package:yincheng_ops/data/quote_match.dart';
import 'package:yincheng_ops/data/stock_math.dart';
import 'package:yincheng_ops/data/stock_receive_history.dart';
import 'package:yincheng_ops/data/stock_receive_plan.dart';

final _names = '''
Tanqueray、Tanqueray Ten、Tanqueray Sevilla、Tanqueray Rangpur、Tanqueray 0.0、Hendrick's Gin、Hendrick's Orbium Gin、Hendrick's Midsummer Solstice
Hendrick's Neptunia、Hendrick's Flora Adora、Bombay Sapphire、Bombay Sapphire East、Bombay Sapphire Premier Cru、Bombay Bramble、Bombay Dry Gin、Beefeater
Beefeater 24、Beefeater Pink、Gordon's Gin、Gordon's Pink Gin、Gordon's Sloe Gin、Roku Gin、Roku Sakura Bloom、Monkey 47、Monkey 47 Sloe Gin、Ki No Bi、Ki No Tea
Sipsmith、Sipsmith VJOP、Plymouth Gin、Plymouth Navy Strength、Absolut Vodka、Absolut Citron、Absolut Vanilia、Absolut Mandrin、Absolut Pears、Absolut Elyx
Grey Goose、Grey Goose L'Orange、Grey Goose La Poire、Grey Goose Le Citron、Ketel One、Ketel One Citroen、Belvedere、Belvedere Heritage 176、Smirnoff Red
Smirnoff Blue、Smirnoff Black、Stolichnaya、Stolichnaya Elit、Bacardi Carta Blanca、Bacardi Carta Oro、Bacardi Carta Negra、Bacardi Reserva Ocho、Bacardi 151
Havana Club 3、Havana Club 7、Havana Club Especial、Havana Club Seleccion de Maestros、Diplomatico Planas、Diplomatico Mantuano
Diplomatico Reserva Exclusiva、Appleton Estate Signature、Appleton Estate 8、Appleton Estate 12、Plantation 3 Stars、Plantation Pineapple、Plantation OFTD
Plantation 5 Years、Ron Zacapa 23、Ron Zacapa XO、Captain Morgan White、Captain Morgan Spiced Gold、Captain Morgan Black、Myers's Rum、Patron Silver
Patron Reposado、Patron Anejo、Patron XO Cafe、Don Julio Blanco、Don Julio Reposado、Don Julio Anejo、Don Julio 1942、Jose Cuervo Especial Silver
Jose Cuervo Especial Gold、Jose Cuervo Tradicional、Herradura Plata、Herradura Reposado、Del Maguey Vida、Del Maguey Chichicapa、Montelobos Espadin
Montelobos Tobala、Jack Daniel's、Jack Daniel's Honey、Jack Daniel's Fire、Jack Daniel's Apple、Jack Daniel's Single Barrel、Gentleman Jack、Jim Beam White
Jim Beam Black、Jim Beam Rye、Maker's Mark、Maker's Mark 46、Woodford Reserve、Woodford Reserve Rye、Woodford Reserve Double Oaked、Buffalo Trace
Bulleit Bourbon、Bulleit Rye、Wild Turkey 81、Wild Turkey 101、Wild Turkey Rare Breed、Four Roses、Four Roses Small Batch、Four Roses Single Barrel
Rittenhouse Rye、Knob Creek 9、Knob Creek 12、Jameson、Jameson Black Barrel、Jameson Caskmates Stout、Jameson Caskmates IPA、Bushmills Original
Bushmills Black Bush、Bushmills 10、Redbreast 12、Redbreast 15、Johnnie Walker Red Label、Johnnie Walker Black Label、Johnnie Walker Double Black
Johnnie Walker Green Label、Johnnie Walker Gold Label Reserve、Johnnie Walker Blue Label、Chivas Regal 12、Chivas Regal 18、Chivas Regal Mizunara
Dewar's White Label、Dewar's 12、Dewar's 15、Monkey Shoulder、Monkey Shoulder Smokey Monkey、The Macallan 12 Sherry Oak、The Macallan 12 Double Cask
The Macallan 12 Triple Cask、The Macallan 15 Double Cask、The Macallan 18 Sherry Oak、Glenfiddich 12、Glenfiddich 15、Glenfiddich 18、The Glenlivet 12
The Glenlivet 15、The Glenlivet Founder's Reserve、The Balvenie 12 DoubleWood、The Balvenie 14 Caribbean Cask、Laphroaig 10、Laphroaig Quarter Cask
Laphroaig Lore、Ardbeg 10、Ardbeg Uigeadail、Ardbeg Corryvreckan、Ardbeg An Oa、Lagavulin 8、Lagavulin 16、Bowmore 12、Bowmore 15、Bowmore 18、Talisker 10
Talisker Storm、Highland Park 12、Highland Park 18、Springbank 10、Springbank 15、Hibiki Harmony、Hibiki 17、Hibiki 21、Yamazaki 12、Yamazaki 18
Yamazaki Distiller's Reserve、Hakushu 12、Hakushu Distiller's Reserve、Suntory Toki、Suntory Kakubin、Nikka From The Barrel、Nikka Coffey Grain
Nikka Coffey Malt、Nikka Coffey Gin、Nikka Coffey Vodka、Nikka Taketsuru、Kavalan Classic、Kavalan Solist Vinho Barrique、Kavalan Solist Sherry
Kavalan Concertmaster、Hennessy VS、Hennessy VSOP、Hennessy XO、Remy Martin VSOP、Remy Martin XO、Remy Martin 1738、Martell VSOP、Martell Cordon Bleu
Martell Blue Swift、Pierre Ferrand 1840、Pierre Ferrand Ambre、Pierre Ferrand Dry Curacao、Campari、Aperol、Cynar、Cynar 70、Cointreau、Cointreau Noir
Grand Marnier Cordon Rouge、Grand Marnier Cordon Jaune、Baileys Original、Baileys Almande、Baileys Salted Caramel、Kahlua、Kahlua Especial、Chartreuse Verte
Chartreuse Jaune、Chartreuse VEP Verte、Benedictine DOM、Benedictine B&B、St Germain、Luxardo Maraschino、Luxardo Amaretto、Luxardo Apricot、Luxardo Triplum
Luxardo Sambuca、Disaronno、Disaronno Velvet、Fernet Branca、Branca Menta、Montenegro、Averna、Lucano、Nonino、Suze、Lillet Blanc、Lillet Rouge、Lillet Rose
Martini Rosso、Martini Bianco、Martini Extra Dry、Martini Prosecco、Cinzano Rosso、Cinzano Bianco、Carpano Antica Formula、Carpano Classico、Carpano Bianco
Carpano Dry、Punt e Mes、Cocchi Americano、Cocchi Americano Rosa、Cocchi Vermouth di Torino、Noilly Prat Dry、Noilly Prat Rouge、Noilly Prat Ambre、Dolin Dry
Dolin Rouge、Dolin Blanc、Angostura Aromatic Bitters、Angostura Orange Bitters、Angostura Cocoa Bitters、Peychaud's Bitters、Fee Brothers Orange Bitters
Fee Brothers Peach Bitters、Fee Brothers Walnut Bitters、Fee Brothers Grapefruit Bitters、Monin Vanilla、Monin Hazelnut、Monin Caramel、Monin Grenadine
Monin Blue Curacao、Monin Elderflower、Monin Rose、Monin Lavender、Monin Passion Fruit、Monin Lychee、Monin Green Apple、Giffard Banane du Bresil
Giffard Pamplemousse、Giffard Creme de Violette、Giffard Creme de Cassis、Giffard Creme de Peche、Giffard Creme de Cacao White、Giffard Creme de Cacao Brown
Marie Brizard Creme de Cacao White、Marie Brizard Creme de Cacao Brown、Marie Brizard Apry、Bols Blue Curacao、Bols Triple Sec、Bols Amaretto、Bols Genever
Bols Genever Barrel Aged、De Kuyper Peachtree、De Kuyper Butterscotch、De Kuyper Triple Sec、Fever-Tree Indian Tonic Water
Fever-Tree Mediterranean Tonic Water、Fever-Tree Elderflower Tonic Water、Fever-Tree Light Tonic Water、Fever-Tree Ginger Beer、Fever-Tree Ginger Ale
Fever-Tree Soda Water、Schweppes Tonic Water、Schweppes Ginger Ale、Schweppes Soda Water、Perrier、Perrier Lime、Perrier Lemon、San Pellegrino、Acqua Panna
Evian、Coca-Cola、Coca-Cola Zero、Coca-Cola Light、Sprite、Fanta Orange、Fanta Grape、Red Bull、Red Bull Sugarfree、Heineken、Heineken Silver、Heineken 0.0
Budweiser、Corona Extra、Corona Light、Asahi Super Dry、Asahi Black、Kirin Ichiban、Sapporo Premium、Hoegaarden White、Hoegaarden Rosee、Stella Artois
Guinness Draught、Guinness Extra Stout、Leffe Blonde、Leffe Brune、Chimay Blue、Chimay Red、Chimay White、Duvel、Duvel Tripel Hop、Erdinger Weissbier
Erdinger Dunkel、Moet Chandon Brut Imperial、Moet Chandon Rose Imperial、Moet Chandon Ice Imperial、Veuve Clicquot Yellow Label、Veuve Clicquot Rose
Dom Perignon 2012、Dom Perignon 2013、Cloudy Bay Sauvignon Blanc、Cloudy Bay Chardonnay、Cloudy Bay Pinot Noir、Penfolds Bin 389、Penfolds Bin 407
Penfolds Bin 28、青島啤酒、台灣啤酒金牌、台灣啤酒經典、台灣啤酒18天、十八天生啤、百威啤酒、海尼根、可樂娜、麒麟一番搾、朝日啤酒、三得利啤酒、札幌啤酒、金門高粱58度、金門高粱38度、玉山高粱、米酒、紅標米酒、料理米酒、紹興酒、花雕酒、梅酒、柚子酒、荔枝酒、烏梅酒、清酒、獺祭23
獺祭39、獺祭45、久保田千壽、久保田萬壽、八海山、白鶴、月桂冠、大關、黃檸檬、綠檸檬、檸檬、萊姆、柳橙、香吉士、葡萄柚、紅葡萄柚、金桔、百香果、鳳梨、蘋果、青蘋果、水梨、西洋梨、水蜜桃、草莓、藍莓、黑莓、覆盆莓、蔓越莓、櫻桃、香蕉、芒果、木瓜、西瓜、哈密瓜、奇異果、火龍果、紅火龍果、白火龍果、酪梨
小黃瓜、大黃瓜、苦瓜、絲瓜、番茄、小番茄、牛番茄、洋蔥、紅洋蔥、青蔥、蒜頭、蒜苗、老薑、嫩薑、辣椒、朝天椒、青椒、紅椒、黃椒、薄荷、九層塔、羅勒、迷迭香、百里香、鼠尾草、香菜、巴西里、芹菜、西洋芹、高麗菜、大白菜、小白菜、青江菜、空心菜、地瓜葉、菠菜、萵苣、蘿蔓、美生菜、芝麻葉、花椰菜、青花菜、玉米
玉米筍、馬鈴薯、地瓜、芋頭、南瓜、紅蘿蔔、白蘿蔔、蘆筍、茄子、秋葵、香菇、金針菇、杏鮑菇、鴻喜菇、洋菇、木耳、豆腐、板豆腐、嫩豆腐、豆干、豆皮、豆漿、無糖豆漿、牛奶、鮮奶、低脂鮮奶、全脂鮮奶、燕麥奶、椰奶、椰漿、椰子水、鮮奶油、動物性鮮奶油、植物性鮮奶油、奶油、無鹽奶油、有鹽奶油、奶油乳酪、馬斯卡彭
莫札瑞拉、帕瑪森、切達起司、藍紋起司、優格、雞蛋、土雞蛋、洗選蛋、皮蛋、鹹蛋、雞胸、雞腿、雞翅、雞爪、雞里肌、豬五花、豬里肌、豬絞肉、豬排骨、豬腳、牛腱、牛五花、牛小排、牛絞肉、牛舌、羊小排、羊肉片、鴨胸、鴨腿、鮭魚、鮪魚、鯖魚、鱈魚、鯛魚、白蝦、草蝦、明蝦、透抽、花枝、章魚、小卷、蛤蜊、牡蠣、干貝
淡菜、蟹肉、魚板、貢丸、魚丸、花枝丸、醬油、薄鹽醬油、醬油膏、蠔油、烏醋、白醋、米醋、巴薩米克醋、蘋果醋、味醂、番茄醬、美乃滋、黃芥末、第戎芥末、芥末籽醬、辣椒醬、是拉差、豆瓣醬、甜麵醬、沙茶醬、花生醬、芝麻醬、橄欖油、初榨橄欖油、沙拉油、葵花油、葡萄籽油、香油、麻油、辣油、鹽、海鹽、玫瑰鹽、黑胡椒
白胡椒、白砂糖、二砂糖、黑糖、冰糖、糖粉、蜂蜜、楓糖、果糖、中筋麵粉、高筋麵粉、低筋麵粉、太白粉、玉米粉、地瓜粉、糯米粉、麵包粉、白米、糙米、糯米、義大利麵、筆管麵、烏龍麵、油麵、米粉、冬粉、泡麵、吐司、法國麵包、漢堡包、可頌、冰塊、碎冰、方冰、球冰、吸管、紙吸管、杯墊、紙巾、擦手紙、衛生紙、垃圾袋大
垃圾袋中、垃圾袋小、保鮮膜、鋁箔紙、手套、口罩、洗碗精、漂白水、酒精、瓦斯桶、二氧化碳鋼瓶
'''.trim().split(RegExp('[、\\n]'));

/// 單子上常見的寫法
final _forms = <String, String Function(String)>{
  '全大寫': (n) => n.toUpperCase(),
  '12入/箱': (n) => '$n 12入/箱',
  '12人/箱': (n) => '$n 12人/箱',
  '(活動)': (n) => '$n(活動)',
  '[B]…(報表) 12入/箱': (n) => '[B]$n(報表) 12入/箱',
  '700ml': (n) => '$n 700ml',
};

void main() {
  ItemFace face(String n, double? price) => ItemFace(n, unit: '瓶', vendor: '甲酒商', price: price);

  test('兩兩比：同廠商、同單位、同價錢（或沒有價錢），換了寫法也不會自動併到別樣', () {
    expect(_names.toSet(), hasLength(_names.length));
    for (final price in [500.0, null]) {
      final plain = [for (final n in _names) face(n, price)];
      for (final MapEntry(key: label, value: form) in {'原本的名字': (String n) => n, ..._forms}.entries) {
        for (final (i, n) in _names.indexed) {
          final f = face(form(n), price);
          for (final (j, other) in plain.indexed) {
            if (i != j && matchItems(f, other) == ItemMatch.yes) fail('$label：${form(n)}｜${_names[j]}');
          }
        }
      }
    }
  });

  // 只有列得出來的寫法差異才自動併。其他的，名字多一個字、少一個字、換一個字都不行（GPT 驗收 PQ27：葡萄柚併到葡萄、酒併到果汁、1.8L 併到 18L）
  test('每一樣的名字多一個字、少一個字、換一個字：都不會自動併', () {
    const words = ['Ten', 'Pink', 'Red', 'Zero', 'Light', 'Lite', 'Free', 'Reserve', 'Syrup', 'Liqueur', 'Wine', 'Beer', 'Ale', 'Rum', 'Gin', 'Vodka', 'Whisky', 'Cream', 'Juice', 'Spritz',
      'XO', 'VS', 'PX', 'CS', 'S', 'L', 'A', 'B', 'II', 'III', 'X', 'A5', 'No.3', '0.0', '0%', '43%', '1998', '(B)', '+', 'ハイボール', '한정판'];
    const chars = ['酒', '醋', '汁', '茶', '粉', '醬', '糖', '柚', '桃', '紅', '白', '大', '小', '無', '雙', '霜', '膏', '乾', '片', '條', 'ー', 'ん'];
    void differ(String a, String b) {
      for (final price in [500.0, null]) {
        for (final unit in ['瓶', '包', '']) {
          final m = matchItems(ItemFace(a, unit: unit, vendor: '甲酒商', price: price), ItemFace(b, unit: unit, vendor: '甲酒商', price: price));
          if (m == ItemMatch.yes) fail('$a｜$b（$unit、$price）');
        }
      }
    }

    // 這幾種差別本來就算同一樣：苦艾酒／苦艾、年份的「年」、「12入」「(活動)」這種記號
    final han = RegExp(r'^[\u4e00-\u9fff]+$'), english = RegExp(r"^[A-Za-z' ]+$");
    for (final n in _names.where(han.hasMatch)) {
      for (var i = 0; i <= n.length; i++) {
        for (final c in chars) {
          differ(n, n.replaceRange(i, i, c));
          if (i < n.length && n[i] != c) differ(n, n.replaceRange(i, i + 1, c));
        }
        if (i < n.length && n.length > 1) differ(n, n.replaceRange(i, i + 1, ''));
      }
    }
    for (final n in _names.where(english.hasMatch)) {
      final w = n.split(' ');
      for (final x in words) {
        final more = x == '+' ? '$n+' : '$n $x';
        differ(n, more);
        differ('示範酒款 $n', '示範酒款 $more');
      }
      if (w.length > 2) {
        for (var i = 1; i < w.length; i++) {
          final less = [...w]..removeAt(i);
          // 「Dry Gin」就是琴酒的一種叫法，不是另一款
          if (!const {'The', 'de', 'La', 'Le', 'di', 'e'}.contains(w[i]) && !(w[i] == 'Dry' && w.last == 'Gin')) differ(n, less.join(' '));
        }
      }
    }
  });

  test('兩個英文字連在一起寫的（ChocolateMint）：不是「Chocolate」裁剩的', () {
    const tails = ['Mint', 'Cream', 'Berry', 'Nut', 'Fruit', 'Light', 'Zero', 'Gold', 'Rose', 'Latte', 'Tea', 'Milk', 'Juice', 'Cake', 'Smoke', 'Flower', 'Honey', 'Plus',
      'Macchiato', 'Blossom', 'Truffle', 'Brulee']; // 最後四個沒有列在程式裡
    for (final n in _names.where(RegExp(r"^[A-Za-z' ]+[A-Za-z]{3}$").hasMatch)) {
      for (final (i, x) in tails.indexed) {
        for (final price in [500.0, null]) {
          for (final head in ['示範糖漿 ', '示範經典風味糖漿 ', '示範經典風味天然糖漿七百毫升 ', '']) {
            void differ(String a, String b) {
              if (matchItems(face(a, price), face(b, price)) == ItemMatch.yes) fail('$a｜$b（$price）');
            }
            differ('$head$n', '$head$n$x');
            if (i < tails.length - 4) differ('$head$n'.toUpperCase(), '$head$n$x'.toUpperCase());
          }
        }
      }
    }
  });

  test('差一點點就是另一樣東西的：同廠商、同單位、同價錢，也不自動併', () {
    for (final (a, b) in const [
      // GPT 驗收真的被併在一起的 14 組（2026-12-27）
      ('沙拉油 1.8L', '沙拉油 18L'), ('紅茶 1.2L', '紅茶 12L'), ('大豆油 1.8L', '大豆油 18L'), ('MONIN Grape', 'MONIN Grapefruit'), ('MONIN Lemon', 'MONIN Lemonade'),
      ('Fever-Tree Premium Indian Tonic Water', 'Fever-Tree Premium Indian Tonic Water Light'), ('Jack Daniels Tennessee Whiskey', 'Jack Daniels Tennessee Whiskey Honey'),
      ('Johnnie Walker Black Label 12 Year', 'Johnnie Walker Black Label 12 Year Sherry Finish'), ('Suntory ほろよい もも', 'Suntory ほろよい ぶどう'), ('KIRIN 氷結 レモン', 'KIRIN 氷結 グレープフルーツ'),
      ('Asahi もも', 'Asahi りんご'), ('蜂蜜檸檬', '蜂蜜檸檬酒'), ('桂花烏龍', '桂花烏龍酒'), ('白桃氣泡', '白桃氣泡酒'),
      // GPT 第二輪（2026-12-27）：英文連在一起寫、小數點開頭
      ('巧克力糖漿 Chocolate', '巧克力糖漿 ChocolateMint'), ('莫林糖漿 MONIN VANILLA', '莫林糖漿 MONIN VANILLACREAM'), ('莫林經典風味糖漿 MONIN Caramel', '莫林經典風味糖漿 MONIN CaramelMacchiato'),
      ('莫林經典風味糖漿 MONIN HAZELNUT', '莫林經典風味糖漿 MONIN HAZELNUTLATTE'), ('MONIN 莫林經典風味糖漿 700ML CHOCOLATE', 'MONIN 莫林經典風味糖漿 700ML CHOCOLATEMINT'),
      ('特調糖漿 Chocolate', '特調糖漿 ChocolateMint'), ('風味糖漿 Caramel', '風味糖漿 CaramelApple'), ('檸檬汁 .5L', '檸檬汁 5L'), ('冷泡茶 .5L', '冷泡茶 5L'), ('可樂 １.８L', '可樂 １８L'), ('Cola.5L', 'Cola5L'), ('Cola.5L', 'Cola 5L'), ('Flour.5kg', 'Flour 5kg'), ('Milk.5公升', 'Milk 5公升'),
      ('Heineken', 'Heineken 0.0'), ('Asahi Super Dry', 'Asahi Super Dry Zero'), ('梅乃宿 あらごしみかん', '梅乃宿 あらごしりんご'), ('참이슬 자몽', '참이슬 자두'), ('森永いちごミルク', '森永いちごミルクティー'),
      ('獺祭 純米大吟釀 23', '獺祭 純米大吟釀 39'), ('金萱烏龍無糖', '金萱烏龍微糖'), ('山崎 12年', '山崎 18年'), ('Barolo 2018', 'Barolo 2019'), ('梅酒 1.5L', '梅酒 15L'), ('葡萄果醋', '葡萄果醋酒'),
      ('Giffard Blue Curacao Syrup', 'Giffard Blue Curacao Liqueur'), ('Rémy Martin XO', 'Rémy Martin XO Club'), ('金桔原汁', '金桔原汁濃縮'), ('茉莉氣泡茶 5%', '茉莉氣泡茶 0.5%'), ('Kahlua Original', 'Kahlua Salted Caramel'),
      ('沙拉油 .5L', '沙拉油 5L'), ('可樂.5L', '可樂5L'), ('麵粉 .5kg', '麵粉 5kg'), ('砂糖 ．５公斤', '砂糖 5公斤'), ('可樂 12 .5L', '可樂 12.5L'),
      // 一個是酒、一個不是
      ('莫林薄荷 MONIN MINT', '莫林薄荷酒 MONIN MINT'), ('黑醋栗', '黑醋栗酒'), ('葡萄', '葡萄酒'), ('薑汁汽水', '薑汁汽水酒'), ('荔枝 LYCHEE', '荔枝酒 LYCHEE'),
      ('Monin Blue Curacao', 'Monin Blue Curacao Liqueur'), ('Monin Blue Curacao Syrup', 'Monin Blue Curacao'), ('Ginger Beer', 'Ginger Wine'), ('Ginger Beer', 'Ginger Ale'), ("Stone's Ginger", "Stone's Ginger Wine"),
      ('莫林藍柑橘 MONIN BLUE CURACAO', '莫林藍柑橘 MONIN BLUE CURACAO LIQUEUR'), ('Luxardo Cherry', 'Luxardo Cherry Liqueur'), ('Coffee Liqueur', 'Coffee'), ('Bundaberg', 'Bundaberg Rum'), ("Gordon's", "Gordon's Vodka"),
      ('海尼根 HEINEKEN', '海尼根零酒精 HEINEKEN'), ('海尼根 HEINEKEN', '海尼根 HEINEKEN 0.0'), ('無酒精啤酒', '啤酒'), ("Gordon's Alcohol Free Gin", "Gordon's Gin"),
      // 前半段一樣
      ('Monin Grape Syrup', 'Monin Grapefruit Syrup'), ('MONIN 莫林風味糖漿700毫升 葡萄', 'MONIN 莫林風味糖漿700毫升 葡萄柚'), ('MONIN 莫林經典風味糖漿 蘋果', 'MONIN 莫林經典風味糖漿 蘋果醋'),
      ('法國莫林經典風味天然果露 玫瑰', '法國莫林經典風味天然果露 玫瑰果'), ('小農直送有機無毒栽培新鮮蕃茄', '小農直送有機無毒栽培新鮮蕃茄汁'), ('台灣契作非基改低溫烘焙咖啡', '台灣契作非基改低溫烘焙咖啡豆'),
      ('MONIN 莫林風味糖漿 700ML GRAPE', 'MONIN 莫林風味糖漿 700ML GRAPEFRUIT'), ('莫林糖漿 MONIN COCO', '莫林糖漿 MONIN COCONUT'), ('莫林糖漿 MONIN COLA', '莫林糖漿 MONIN COLADA'), ('百富門 RESERVE PORT', '百富門 RESERVE PORTER'),
      ('路易十三 LOUIS VII', '路易十三 LOUIS VIII'), ('LOUIS THE VERY OLD COGNAC XII', 'LOUIS THE VERY OLD COGNAC XIII'),
      // 英文剩一兩個字，後面可能沒有了、也可能還有：只有「ST.」這種一定還有字的才靠中文認
      ('莫林經典風味天然糖漿七百毫升 GR', '莫林經典風味天然糖漿七百毫升 GREEN MINT'), ('莫林經典風味天然糖漿七百毫升 RED', '莫林經典風味天然糖漿七百毫升 RED BERRY'),
      ('軒尼詩干邑白蘭地特級珍藏禮盒 XO', '軒尼詩干邑白蘭地特級珍藏禮盒 XO GOLD'),
      // 剩下的太短，看不出是哪一個字裁掉的（CARAMEL、CARDAMOM）
      ('莫林糖漿 MONIN CAR', '莫林糖漿 MONIN CARAMEL'), ('莫林糖漿 MONIN CHOC', '莫林糖漿 MONIN CHOCOLATE'), ('MONIN 莫林風味糖漿700毫升 CAR', 'MONIN 莫林風味糖漿700毫升 CARDAMOM'),
      // 容量、編號、等級
      ('Coke .5L', 'Coke 5L'), ('Campari 0.7L', 'Campari 0.75L'), ('苦精 118ml', '苦精 118.3ml'), ('苦精 29.5ml', '苦精 30ml'), ('可樂 1.25公升', '可樂 1.5公升'), ('Milk 7.5dl', 'Milk 75dl'),
      ('V8', 'A8'), ('T10 琴酒', 'S10 琴酒'), ('Wagyu A5', 'Wagyu B5'), ('Aroma Bitters A1', 'Aroma Bitters B1'), ('和牛 A+', '和牛 A'), ('和牛', '和牛(B)'), ('手套 M', '手套 L'), ('可頌 3人份', '可頌 5人份'),
      ('3M 無粉乳膠檢診手套 100入/盒 尺寸 L', '3M 無粉乳膠檢診手套 100入/盒 尺寸 M'), ('GLENALLACHIE 10 YEARS OLD PX', 'GLENALLACHIE 10 YEARS OLD'), ('GLENALLACHIE 10 YEARS OLD PX', 'GLENALLACHIE 10 YEARS OLD CS'),
      ('格蘭艾樂奇10年單一麥芽 GLENALLACHIE PX', '格蘭艾樂奇10年單一麥芽 GLENALLACHIE'), ('可口可樂 6入', '可口可樂 24入'),
      // 日文、韓文
      ('ポッキー', 'プリッツ'), ('カルピス', 'カルピスソーダ'), ('참이슬', '처음처럼'), ('角瓶 ハイボール', '角瓶 ウイスキー'), ('麒麟 レモン', '麒麟 ライム'), ('咖啡豆①', '咖啡豆②'),
      // 讀單的 AI 註記裡猜了是哪一樣
      ('TANQUERAY（疑似 TEN）', 'TANQUERAY'), ('坦奎利琴酒（看不清楚，像是10號）', '坦奎利琴酒'), ('柳橙（模糊，疑似血橙）', '柳橙'),
    ]) {
      for (final price in [500.0, null]) {
        for (final (x, y) in [(a, b), (b, a)]) {
          expect(matchItems(face(x, price), face(y, price)), isNot(ItemMatch.yes), reason: '$x｜$y（$price）');
        }
      }
      // 記在同一個鍵底下的話，根本不會走到上面的比對
      expect(quoteKey(a, '瓶'), isNot(quoteKey(b, '瓶')), reason: '報價的鍵 $a｜$b');
      expect(normalizedStockName(a), isNot(normalizedStockName(b)), reason: '庫存的鍵 $a｜$b');
      // 入庫頁「以前入過的」一打開就打勾，靠的是這個鍵。論瓶進的，後面的「12入」只是一箱幾瓶
      expect(StockReceiveHistory.keyOf(a, null), isNot(StockReceiveHistory.keyOf(b, null)), reason: '以前入過的鍵 $a｜$b');
    }
  });

  test('同一樣貨換個寫法（GPT 第二輪的 10 組）：認得回來，不會多問', () {
    for (final (a, b) in const [
      ('Aperol 700ml', 'APEROL700ML'), ('Perrier', 'Perrier 24入/箱'), ('Cointreau', 'Cointreau（活動）'), ('季之美琴酒', '季之美零酒'), ('Glenlivet 12年', 'Glenlivet 12 YEARS OLD'), ('Grey Goose', '(B) Grey Goose'),
      ('綠色苦艾', '綠色苦艾酒'), ('Beefeater Gin', 'Beefeater London Dry Gin'), ('Disaronno', 'Disaronno（報表）'), ('Chambord 70cl', 'Chambord 700ml'),
      // 小數點開頭、千分位、全形
      ('檸檬汁 .5L', '檸檬汁 0.5L'), ('檸檬汁 .5L', '檸檬汁 500ml'), ('沙拉油 1,800ml', '沙拉油 1.8L'), ('麵粉 5.0kg', '麵粉 5kg'), ('麵粉 .5kg', '麵粉 0.5kg'), ('香氛 No.5', '香氛 NO5'), ('Cola.5L', 'Cola 0.5L'), ('Bitters No.5 700ml', 'Bitters No 5 700ml'), ('可樂 １.８Ｌ', '可樂 1.8L'),
      // 英文大小寫、連在一起寫的還是同一個
      ('DeKuyper Triple Sec', 'DE KUYPER TRIPLE SEC'), ('特調糖漿 ChocolateMint', '特調糖漿 CHOCOLATE MINT'),
    ]) {
      for (final (x, y) in [(a, b), (b, a)]) {
        expect(matchItems(face(x, 500), face(y, 500)), ItemMatch.yes, reason: '$x｜$y');
      }
    }
  });

  test('報價表：一樣一項；換個寫法再進一次，還是回到自己那一項', () {
    QuoteLine line(String name, int i, int day) =>
        QuoteLine(name: name, unit: '瓶', unitPrice: 500, qty: 1, date: DateTime(2026, 11, day), at: DateTime(2026, 11, day, 8, i), vendor: '甲酒商', categoryCode: 'd');
    for (final MapEntry(key: label, value: form) in _forms.entries) {
      final rows = buildQuotes([
        for (final (i, n) in _names.indexed) ...[line(n, i, 1), line(form(n), i, 20)],
      ], const [], (_) => 'drink');
      final home = {for (final q in rows) for (final k in q.keys) k: q};
      expect(rows, hasLength(_names.length), reason: label);
      for (final n in _names) {
        expect(identical(home[quoteKey(n, '瓶')], home[quoteKey(form(n), '瓶')]), isTrue, reason: '$label：$n');
      }
    }
  });

  test('掌燈的入庫頁：庫存裡沒有的，不會先帶成別樣', () {
    final stock = [for (final n in _names) Product(n, n, '酒水', '瓶')];
    for (final n in _names) {
      final plan = planReceive(StockReceiveLine(itemId: n, name: n, qty: 1, unit: '瓶'), [for (final p in stock) if (p.name != n) p], StockReceiveHistory(), category: '酒水');
      expect(plan.fill, anyOf(ReceiveFill.fresh, ReceiveFill.ask), reason: '$n → ${plan.productId}');
    }
  });
}
