// 拍菜單建菜單（ops 0376，老闆 2026-12-25「拍菜單建菜單也順便一起做」）：讀出來的東西怎麼收、缺什麼、又拍一張怎麼接，加上示範版加進菜單
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yincheng_ops/data/demo_repository.dart';
import 'package:yincheng_ops/data/pos_menu_photo.dart';

PosMenuDraft _d(String cat, String name, int? price, {List<(String, int?)> sizes = const []}) =>
    PosMenuDraft(category: cat, name: name, price: price, sizes: sizes);

void main() {
  test('雲端回的：分類、品名、價錢、大小杯、看不清楚的；格式怪的不會當掉', () {
    final r = PosMenuReading.fromJson({
      'ok': true,
      'categories': [
        {
          'name': '飲料',
          'items': [
            {'name': '紅茶', 'price': 20, 'sizes': [['中杯', 20], ['大杯', 25]], 'note': null, 'unsure': false},
            {'name': '柳橙汁', 'price': null, 'sizes': [], 'note': '現榨', 'unsure': true},
          ]
        },
        {'name': '空的'},
        '壞掉的',
      ],
      'notes': '有加料，到「選項」設定',
    });
    expect([for (final d in r.items) (d.category, d.name, d.price, d.unsure)], [('飲料', '紅茶', 20, false), ('飲料', '柳橙汁', null, true)]);
    expect(r.items.first.sizes, [('中杯', 20), ('大杯', 25)]);
    expect((r.items.last.note, r.notes), ('現榨', '有加料，到「選項」設定'));
    expect(PosMenuReading.fromJson({'ok': true}).items, isEmpty);
  });

  test('還缺什麼：品名、價錢；大小杯每一種都要有價錢。送出去的只有要加的欄位', () {
    expect(_d('蛋餅', '原味蛋餅', 30).problem, isNull);
    expect(_d('蛋餅', '免費試吃', 0).problem, isNull, reason: '0 元可以');
    expect(_d('蛋餅', ' ', 30).problem, '品名沒填');
    expect(_d('蛋餅', '長' * 31, 30).problem, '品名太長（30 個字內）');
    expect(_d('蛋餅', '原味蛋餅', null).problem, '價錢沒填');
    expect(_d('飲料', '紅茶', 20, sizes: [('中杯', 20), ('大杯', null)]).problem, '價錢沒填');
    expect(_d('飲料', '紅茶', 20, sizes: [('中杯', 20), ('大杯', 25)]).problem, isNull);
    expect(_d(' 蛋餅 ', ' 原味蛋餅 ', 30).toJson(), {'cat': '蛋餅', 'name': '原味蛋餅', 'price': 30});
    expect((_d('飲料', '紅茶', 15, sizes: [('中杯', 20), ('大杯', 25)])..note = '無糖').toJson(), {
      'cat': '飲料', 'name': '紅茶', 'price': 20, 'desc': '無糖', 'sizes': [['中杯', 20], ['大杯', 25]],
    });
  });

  test('又拍一張：同一類已經有的不重複，新的接在同一類後面', () {
    final list = [_d('蛋餅', '原味蛋餅', 30), _d('飲料', '紅茶', 20)];
    expect(mergeMenuDrafts(list, [_d('蛋餅', '原味蛋餅', 35), _d('蛋餅', '起司蛋餅', 40), _d('麵', '炒麵', 60), _d('飲料', '原味蛋餅', 1)]), 3);
    expect([for (final d in list) '${d.category} ${d.name} ${d.price}'], ['蛋餅 原味蛋餅 30', '蛋餅 起司蛋餅 40', '飲料 紅茶 20', '飲料 原味蛋餅 1', '麵 炒麵 60'],
        reason: '前面改過的價錢不會被第二張蓋掉');
  });

  test('示範版：新店拍菜單 → 加進去、直接到第 3 步；再加一次同名的不動、不蓋掉改過的價錢', () async {
    SharedPreferences.setMockInitialValues({});
    const s = 'demo-new';
    final r = DemoRepository();
    await r.signIn('new@demo', 'demo');
    await r.signupCreateStore('巷口早餐', '老闆', kind: 'other');
    expect((await r.posMenu(s)).items, isEmpty);
    final read = (await r.readMenuPhoto(s, '')).items;
    expect(read.where((d) => d.problem != null).map((d) => d.name), ['現榨柳橙汁']);
    await expectLater(r.importPosMenu(s, read), throwsA(isA<Exception>()), reason: '有一樣沒價錢：整批都不加');
    expect((await r.posMenu(s)).items, isEmpty);
    read.firstWhere((d) => d.name == '現榨柳橙汁').price = 50;
    final x = await r.importPosMenu(s, read);
    expect(x.added, read.length);
    expect(x.skipped, isEmpty);
    var m = await r.posMenu(s);
    expect([for (final c in m.categories) c.name], ['蛋餅', '漢堡吐司', '鐵板麵', '飲料']);
    expect(m.settings.setupStep, 2, reason: '價錢就是店裡的，不用再走「價錢對一下」');
    final tea = m.items.firstWhere((i) => i.name == '古早味紅茶');
    expect([for (final z in m.sizesOf(tea)) (z.option.name, z.price)], [('中杯', 20), ('大杯', 25)]);
    // 改過價錢之後又拍一次
    final egg = m.items.firstWhere((i) => i.name == '原味蛋餅');
    await r.savePosItem(s, id: egg.id, name: egg.name, price: 35, categoryId: egg.categoryId);
    final y = await r.importPosMenu(s, [_d('蛋餅', '原味蛋餅', 30), _d('蛋餅', '培根蛋餅', 45)]);
    expect(y.added, 1);
    expect(y.skipped, ['原味蛋餅']);
    m = await r.posMenu(s);
    expect(m.items.firstWhere((i) => i.name == '原味蛋餅').price, 35);
    expect(menuItemLike(m, _d('蛋餅', ' 原味蛋餅', 30))?.price, 35);
    expect(menuItemLike(m, _d('飲料', '原味蛋餅', 30)), isNull, reason: '別類的同名不算');
  });
}
