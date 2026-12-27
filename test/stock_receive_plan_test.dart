// 入庫頁先帶好什麼（老闆 2026-12-27）：以前入過的帶好打勾、讀法不同也認得、新品照這張單的類別放、不入庫存會記得；
// 名字很像但不同的（Tanqueray、Tanqueray Ten）不會帶錯。廠商、品名都是市售商品，沒有金額。
import 'package:flutter_test/flutter_test.dart';
import 'package:yincheng_ops/data/models.dart';
import 'package:yincheng_ops/data/quote_match.dart';
import 'package:yincheng_ops/data/stock_receive_history.dart';
import 'package:yincheng_ops/data/stock_receive_plan.dart';

Product _p(String id, String name, {String unit = '瓶', String category = '酒水'}) => Product(id, name, category, unit);
StockReceiveLine _l(String name, {double qty = 1, String? unit = '瓶'}) => StockReceiveLine(itemId: name, name: name, qty: qty, unit: unit);

/// 一行先帶好的樣子：known 坦奎利10號… 1、fresh 六號日本琴酒…・酒水 1、ask
String _show(ReceivePlan p, List<Product> stock) {
  final name = p.productId == null ? null : stock.firstWhere((x) => x.id == p.productId).name;
  return [
    p.fill.name,
    if (name != null) name,
    if (p.draft case final d?) '新 ${d.name}/${d.category}/${d.unit}',
    if (p.qty case final q?) q == q.roundToDouble() ? '${q.toInt()}' : '$q',
    if (p.most case final m?) '以前最多 ${m.toInt()}',
    if (p.rate case final r?) '1 算 ${r.toInt()}',
    if (p.usual case final u?) '以前 1 入 ${u.toInt()}',
    if (p.candidates.isNotEmpty) '像 ${p.candidates.map((x) => x.name).join('、')}',
  ].join(' ');
}

void main() {
  final t10 = _p('t10', '坦奎利10號琴酒 TANQUERAY TEN T10');
  final rose = _p('rose', '玫瑰波本 700ML FOUR ROSE');
  final cointreau = _p('co', '君度橙酒 COINTREAU 700ML');
  final tonic = _p('tonic', '通寧水 200ml', unit: '罐');
  final stock = [t10, rose, cointreau, tonic, _p('mb', 'MB 白可可 MARIE BRIZARD'), _p('luck', '勒薩多-櫻桃 LUXARDO MARASCHINO')];
  final history = StockReceiveHistory()
    ..add('坦奎利10號琴酒 TANQUERAY TEN T10', '瓶', 't10', qty: 2, rate: 1)
    ..add('玫瑰波本 700ML 6人/箱 FOUR ROSE', '瓶', 'rose', qty: 1, rate: 1)
    ..add('通寧水 200ml', '箱', 'tonic', qty: 48, rate: 24)
    ..add('宅配運費', '式', null);
  String plan(String name, {double qty = 1, String? unit = '瓶', String? category = '酒水', StockReceiveHistory? h, List<Product>? products, String? hint, double? hintQty}) =>
      _show(planReceive(_l(name, qty: qty, unit: unit), products ?? stock, h ?? history, category: category, hintProductId: hint, hintQty: hintQty), products ?? stock);

  test('同一家以前入過的：帶好、直接打勾；人和入讀錯、btl 寫法不同也算同一個', () {
    expect(plan('坦奎利10號琴酒 TANQUERAY TEN T10'), 'known 坦奎利10號琴酒 TANQUERAY TEN T10 1');
    expect(plan('玫瑰波本 700ML 6入/箱 FOUR ROSE', qty: 2), 'known 玫瑰波本 700ML FOUR ROSE 2');
    expect(plan('坦奎利10號琴酒 TANQUERAY TEN T10', unit: 'btl'), 'known 坦奎利10號琴酒 TANQUERAY TEN T10 1');
  });

  test('這次讀錯字、或別家買過庫存有的：帶好，但要點一下', () {
    expect(plan('坦奎利10號零酒 TANQUERAY TEN T10'), 'guess 坦奎利10號琴酒 TANQUERAY TEN T10 1');
    expect(plan('君度橙酒 COINTREAU'), 'guess 君度橙酒 COINTREAU 700ML 1');
    expect(plan('君度橙酒 COINTREAU 700ML'), 'guess 君度橙酒 COINTREAU 700ML 1');
  });

  test('名字很像但不同的酒：不會帶成同一個，也不用問是不是同一樣', () {
    expect(plan('坦奎利琴酒 TANQUERAY'), 'fresh 新 坦奎利琴酒 TANQUERAY/酒水/瓶 1');
    expect(plan('MB 茉莉香 500ML MARIE BRIZARD'), 'fresh 新 MB 茉莉香 500ML MARIE BRIZARD/酒水/瓶 1');
    expect(plan('勒薩多-杏桃 LUXARDO APRICOT'), 'fresh 新 勒薩多-杏桃 LUXARDO APRICOT/酒水/瓶 1');
    final plain = [_p('t', 'Tanqueray')];
    expect(plan('Tanqueray Ten', products: plain), 'fresh 新 Tanqueray Ten/酒水/瓶 1');
    expect(plan('Tanqueray', products: [_p('t', 'Tanqueray Ten')]), 'fresh 新 Tanqueray/酒水/瓶 1');
    expect(plan("GORDON'S PINK GIN", products: [_p('g', "Gordon's Gin")]), "fresh 新 GORDON'S PINK GIN/酒水/瓶 1");
  });

  test('以前入過 700ml 的，這次 1000ml：不會因為庫存只寫「Campari」就帶成同一個', () {
    final products = [_p('c', 'Campari')];
    final h = StockReceiveHistory()
      ..add('Campari', '瓶', 'c', qty: 2, rate: 1)
      ..add('Campari 700ml', '瓶', 'c', qty: 2, rate: 1);
    expect(plan('Campari 1000ml', products: products, h: h), 'ask 像 Campari');
    expect(plan('CAMPARI 700ML 12入/箱', products: products, h: h), 'known Campari 1');
    expect(plan('Campari 1000ml', products: products, h: StockReceiveHistory()..add('Campari', '瓶', 'c', qty: 2, rate: 1)), 'guess Campari 1', reason: '以前沒寫過容量，看不出來不同');
  });

  test('新品：照這張單的類別放，名字拿掉「6人/」「(B)」這些', () {
    expect(plan('(B)六號日本琴酒 ROKU 700ML 6人/'), 'fresh 新 六號日本琴酒 ROKU 700ML/酒水/瓶 1');
    expect(plan('有機檸檬', qty: 3, unit: '公斤', category: '餐食'), 'fresh 新 有機檸檬/餐食/公斤 3');
  });

  test('沒寫單位的「手套 100入」：新品的名字照留，不會跟 200入的變成同一項；論瓶進的「12入/箱」照樣拿掉（GPT 第三輪）', () {
    String made(String name, String? unit) => newStockProduct(_l(name, unit: unit), '雜項').name;
    expect([made('手套 100入', null), made('手套 100入', '盒'), made('金巴利 CAMPARI 12入/箱', '瓶')], ['手套 100入', '手套 100入', '金巴利 CAMPARI']);
    final gloves = [_p('g', '手套 100入', unit: '盒', category: '雜項')];
    final h = StockReceiveHistory()..add('手套 100入', null, 'g', qty: 1, rate: 1);
    expect(plan('手套 200入', unit: null, h: h, products: gloves, category: '雜項'), isNot(contains('加')), reason: '另一種');
    expect(plan('手套 200入', unit: null, h: h, products: gloves, category: '雜項'), startsWith('ask'));
    expect(plan('手套 100入', unit: null, h: h, products: gloves, category: '雜項'), 'known 手套 100入 1');
  });

  test('看不出來是不是同一樣的才問', () {
    expect(plan('白桃汁', products: [_p('w', '白桃果汁')]), 'ask 像 白桃果汁');
    expect(plan('亨利爵士 HENDRICKS', products: [_p('h', "Hendrick's Gin")]), "ask 像 Hendrick's Gin");
    expect(plan('坦奎利10號琴酒 TANQUERAY TEN T10', products: [_p('t', 'Tanqueray Ten')], h: StockReceiveHistory()), 'ask 像 Tanqueray Ten'); // T10 是編號，不是多一個字
    // 讀單的時候認出來的（中文、英文對不上字）：列出來問，不直接當新品
    expect(plan('亨利爵士琴酒', products: [_p('h', "Hendrick's Gin")], hint: 'h', hintQty: 1), "ask 像 Hendrick's Gin");
    expect(plan('坦奎利琴酒 TANQUERAY', hint: 't10', hintQty: 1), 'fresh 新 坦奎利琴酒 TANQUERAY/酒水/瓶 1', reason: '明顯不同的，讀單說是也不聽');
  });

  test('單位要換算：以前 1 箱算 24 罐就照算；第一次、或以前每次不一樣要人填', () {
    expect(plan('通寧水 200ml', qty: 3, unit: '箱'), 'known 通寧水 200ml 72 1 算 24');
    expect(plan('通寧水 200ml', qty: 3, unit: '箱', h: StockReceiveHistory()), 'ask 通寧水 200ml');
    final mixed = StockReceiveHistory()
      ..add('通寧水 200ml', '箱', 'tonic', qty: 24, rate: 24)
      ..add('通寧水 200ml', '箱', 'tonic', qty: 12, rate: 12);
    expect(plan('通寧水 200ml', unit: '箱', h: mixed), 'ask 通寧水 200ml');
    expect(plan('通寧水 200ml', qty: 3, unit: '箱', hint: 'tonic', hintQty: 36), 'known 通寧水 200ml 72 1 算 24', reason: '店裡自己算過的比讀單猜的準');
  });

  test('單據寫的單位跟庫存不同、以前 1 個算 1 個（支、瓶）：帶好但不先打勾，庫存單位可能後來改過', () {
    final h = StockReceiveHistory()..add('君度橙酒 COINTREAU 700ML', '支', 'co', qty: 3, rate: 1);
    expect(plan('君度橙酒 COINTREAU 700ML', qty: 2, unit: '支', h: h), 'guess 君度橙酒 COINTREAU 700ML 2');
  });

  test('單據、庫存都寫瓶，以前 1 瓶卻都入 12 瓶：寫出來讓人看，不先打勾；改過數量、每次不一樣的也不先打勾（Codex #560）', () {
    const name = '君度橙酒 COINTREAU 700ML';
    String past(double? rate) => plan(name, qty: 2, h: StockReceiveHistory()..add(name, '瓶', 'co', qty: 12, rate: rate));
    expect(past(1), 'known $name 2');
    expect(past(12), 'guess $name 2 以前 1 入 12');
    expect(past(null), 'guess $name 2', reason: '以前有時 1 有時 12，看不出這次是哪一種');
    expect(past(2.5), 'guess $name 2', reason: '單據寫 2、實際收 5：那次是改數量，不是換算');
    expect(past(0.5), 'guess $name 2', reason: '以前少收過一次（破掉），這次還是照單據');
  });

  test('單據一直都沒寫單位的（冰塊、超市的東西）：以前入過的一樣先打勾', () {
    final ice = [_p('ice', '冰塊', unit: '包'), _p('cola', '可樂', unit: '罐')];
    final h = StockReceiveHistory()..add('冰塊', null, 'ice', qty: 3, rate: 1)..add('可樂', null, 'cola', qty: 48, rate: 24);
    expect(plan('冰塊', qty: 5, unit: null, h: h, products: ice), 'known 冰塊 5');
    expect(plan('可樂', qty: 1, unit: null, h: h, products: ice), 'known 可樂 24 1 算 24');
    expect(plan('冰塊', qty: 5, unit: null, h: StockReceiveHistory(), products: ice), 'guess 冰塊 5', reason: '第一次還是要看一眼');
  });

  test('瓶裝的跟論顆、論斤的：名字裡有同樣的字也不是同一樣，不用問', () {
    final fruit = [_p('lemon', '檸檬', unit: '顆', category: '餐食'), _p('passion', '百香果', unit: '公斤', category: '餐食')];
    expect(plan('帕里尼檸檬香甜酒 PALLINI LIMONCELLO', products: fruit), 'fresh 新 帕里尼檸檬香甜酒 PALLINI LIMONCELLO/酒水/瓶 1');
    expect(plan('MONIN 百香果糖漿', products: fruit), 'fresh 新 MONIN 百香果糖漿/酒水/瓶 1');
    expect(plan('黃檸檬', unit: '斤', products: fruit), 'ask 像 檸檬');
    expect(plan('芬味樹通寧水', unit: '箱', products: [tonic]), 'ask 像 通寧水 200ml', reason: '整箱的可能拆開算');
  });

  test('整箱的新品、沒寫單位、看不清楚、不知道類別：不能自己決定', () {
    expect(plan('氣泡水 330ml', qty: 2, unit: '箱'), 'ask');
    expect(plan('大紙箱', unit: null), 'ask');
    expect(plan('看不清楚（像是葡萄柚）'), 'ask');
    expect(plan('有機檸檬', unit: '公斤', category: null), 'ask');
  });

  test('註記裡猜了是哪一樣的（疑似 TEN）：不會當成以前入過的打勾，也不直接建新品；看過一次，下次同樣的寫法就認得', () {
    final both = [_p('t', 'Tanqueray'), _p('ten', 'Tanqueray Ten')];
    const doubt = 'Tanqueray（疑似 Ten）';
    final plain = StockReceiveHistory()..add('Tanqueray', '瓶', 't', qty: 1, rate: 1);
    expect(plan(doubt, products: both, h: plain), startsWith('ask 像 Tanqueray'));
    final once = StockReceiveHistory()..add(doubt, '瓶', 'ten', qty: 1, rate: 1);
    expect(plan('Tanqueray', products: both, h: once), isNot(contains('Ten')), reason: '那次是 Ten，不會把原版也帶成 Ten');
    expect(plan(doubt, products: both, h: once), 'known Tanqueray Ten 1');
    expect(plan('柳橙（模糊，疑似血橙）', unit: '顆', products: const []), 'ask');
  });

  test('以前選不入庫存的：記得，點一下就好；後來有入過的照入', () {
    expect(plan('宅配運費', unit: '式'), 'skip');
    final both = StockReceiveHistory()..add('宅配運費', '式', null)..add('宅配運費', '式', 'co', qty: 1, rate: 1);
    expect(plan('宅配運費', unit: '式', h: both), 'guess 君度橙酒 COINTREAU 700ML 1');
  });

  // GPT 驗收 PQ27-06：第一次出現的配送費按「都打勾」就變成一項酒水庫存
  test('第一次出現的運費、服務費、押金：先帶「不入庫存」，不會變成新品', () {
    for (final n in ['配送費', '宅配費', '低溫 運費', '運費(冷藏)', '運費 x1', '宅配費用', '服務費', '押瓶費', '空瓶押金', '優惠折扣', '營業稅', 'SHIPPING', 'Delivery fee']) {
      expect(plan(n, unit: null), 'fee', reason: n);
      expect(plan(n, unit: '式'), 'fee', reason: n);
    }
    for (final n in ['費列羅巧克力', '試飲包（免費）', '試飲包 免費', 'Coffee', '免稅菸酒', '愛文芒果 含運費', '生吐司 免運費', '食用冰塊 含稅', '檸檬原汁 未稅', '【貓咪姐妹】', 'Service Tray']) {
      expect(plan(n), startsWith('fresh'), reason: n);
    }
    // 自己選過要入庫的、庫存真的有這一項的，照他的
    expect(plan('配送費', unit: '式', h: StockReceiveHistory()..add('配送費', '式', 'co', qty: 1, rate: 1)), 'guess 君度橙酒 COINTREAU 700ML 1');
    expect(plan('運費', products: [...stock, _p('ship', '運費', unit: '瓶')]), 'guess 運費 1');
  });

  test('數量突然比以前多很多：不先打勾，寫出以前最多幾個', () {
    expect(plan('坦奎利10號琴酒 TANQUERAY TEN T10', qty: 6), 'known 坦奎利10號琴酒 TANQUERAY TEN T10 6');
    expect(plan('坦奎利10號琴酒 TANQUERAY TEN T10', qty: 7), 'guess 坦奎利10號琴酒 TANQUERAY TEN T10 7 以前最多 2');
    expect(plan('通寧水 200ml', qty: 30, unit: '箱'), 'guess 通寧水 200ml 720 以前最多 48 1 算 24');
  });

  test('讀單猜的數量跟單據不一樣：帶著，但不先打勾', () {
    expect(plan('坦奎利10號琴酒 TANQUERAY TEN T10', qty: 2, hint: 't10', hintQty: 12), 'guess 坦奎利10號琴酒 TANQUERAY TEN T10 12 以前最多 2');
    expect(plan('坦奎利10號琴酒 TANQUERAY TEN T10', qty: 2, hint: 't10', hintQty: 3), 'guess 坦奎利10號琴酒 TANQUERAY TEN T10 3');
  });

  test('退貨：帶好要扣哪一個，不自己打勾，也不會新增品項', () {
    expect(plan('坦奎利10號琴酒 TANQUERAY TEN T10', qty: -1), 'guess 坦奎利10號琴酒 TANQUERAY TEN T10 -1');
    expect(plan('通寧水 200ml', qty: -1, unit: '箱'), 'guess 通寧水 200ml -24 1 算 24');
    expect(plan('沒進過的酒', qty: -1), 'ask');
  });

  test('以前加進兩個不同的品項、品項停用了：讓人重新選', () {
    final two = StockReceiveHistory()..add('君度橙酒', '瓶', 'co', qty: 1, rate: 1)..add('君度橙酒', '瓶', 'rose', qty: 1, rate: 1);
    expect(plan('君度橙酒', h: two), 'ask 像 君度橙酒 COINTREAU 700ML、玫瑰波本 700ML FOUR ROSE');
    final gone = StockReceiveHistory()..add('停用的酒', '瓶', 'x', qty: 1, rate: 1);
    expect(plan('停用的酒', h: gone), 'ask');
  });

  test('要新增的先填好：類別照這張單、單位照單據；看不清楚的名字空著讓人填', () {
    String made(String name, {String? unit = '瓶', String? category = '酒水'}) {
      final p = newStockProduct(_l(name, unit: unit), category);
      return '${p.name}/${p.category}/${p.unit}';
    }
    expect(made('氣泡水 330ml', unit: '箱'), '氣泡水 330ml/酒水/箱');
    expect(made('玫瑰波本 700ML 6人/箱 FOUR ROSE', unit: 'btl'), '玫瑰波本 700ML FOUR ROSE/酒水/瓶');
    expect(made('看不清楚（像是葡萄柚）', unit: null, category: null), '//');
  });

  test('名字清乾淨：瓶裝的拿掉一箱幾瓶，整箱的留著', () {
    expect(cleanItemName('玫瑰波本 700ML 6人/箱 FOUR ROSE', unit: '瓶'), '玫瑰波本 700ML FOUR ROSE');
    expect(cleanItemName('通寧水 200ml 24入/箱', unit: '箱'), '通寧水 200ml 24入/箱');
    expect(cleanItemName('6入/', unit: '瓶'), '6入/', reason: '拿掉就沒有名字了，照原本的');
  });
}
