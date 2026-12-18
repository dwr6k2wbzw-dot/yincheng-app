// 凌晨時段寫客人真的要來的那一天（GPT CR-BK-05）：YC.arrival 照這家店的換日時間算。
// 用法：node tool/book_check/arrival_check.cjs（不用瀏覽器）
const fs = require('fs');
const vm = require('vm');
const ctx = { window: {}, document: { getElementById: () => null }, location: { search: '', hostname: 'x' }, console };
ctx.window = ctx;
vm.createContext(ctx);
vm.runInContext(fs.readFileSync(__dirname + '/../book/common.js', 'utf8') + '\n;this.__YC = YC;', ctx);
const YC = ctx.__YC;
let pass = 0, fail = 0;
const check = (name, got, want) => { if (got === want) pass++; else { fail++; console.log('FAIL', name, 'got=' + got, 'want=' + want); } };
check('換日 06:00、00:30＝隔天', YC.arrival('2026-12-17', '00:30', '06:00'), '2026-12-18');
check('沒給換日時間照 06:00', YC.arrival('2026-12-17', '05:59', undefined), '2026-12-18');
check('晚上照當天', YC.arrival('2026-12-17', '19:00', '06:00'), '2026-12-17');
check('換日 03:00、04:00 是當天', YC.arrival('2026-12-19', '04:00', '03:00'), '2026-12-19');
check('跨年', YC.arrival('2026-12-31', '01:00', '06:00'), '2027-01-01');
console.log(pass + ' pass / ' + fail + ' fail');
process.exit(fail ? 1 : 0);
