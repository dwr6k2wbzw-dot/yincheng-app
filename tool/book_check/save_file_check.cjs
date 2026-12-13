// 匯出存檔（window.ycSaveFile，tool/patch_index.py）的檢查：電腦直接下載、手機跳分享選單、不支援分享就下載。
// 用法：node tool/book_check/save_file_check.cjs（不用瀏覽器：用假的 window／navigator 跑）
const fs = require('fs');
const vm = require('vm');
const src = fs.readFileSync(__dirname + '/../patch_index.py', 'utf8');
const desk = src.match(/(window\.ycIsDesktop = function[\s\S]*?\n\};\n)/)[1];
const save = src.match(/(window\.ycSaveFile = async function[\s\S]*?\n\};\n)/)[1];
let pass = 0, fail = 0;
const ck = (n, g, w) => { const y = JSON.stringify(g) === JSON.stringify(w); y ? pass++ : fail++; console.log((y ? 'PASS ' : 'FAIL ') + n + (y ? '' : ' got=' + JSON.stringify(g))); };

function run({ desktop, canShare, shareError, noMatchMedia }) {
  const log = [];
  const ctx = {
    File: class { constructor(parts, name, o) { this.name = name; this.type = o.type; } },
    URL: { createObjectURL: () => 'blob:x', revokeObjectURL: () => {} },
    setTimeout: () => {},
    document: {
      createElement: () => ({ style: {}, click() { log.push('download:' + this.download); }, remove() {} }),
      body: { appendChild() {} },
    },
    navigator: canShare === undefined ? {} : {
      canShare: () => canShare,
      share: async (d) => { if (shareError) { const e = new Error('x'); e.name = shareError; throw e; } log.push('share:' + d.files[0].name); },
    },
  };
  ctx.window = ctx;
  if (!noMatchMedia) ctx.matchMedia = (q) => ({ matches: q === '(hover: hover) and (pointer: fine)' && desktop });
  vm.createContext(ctx);
  vm.runInContext(desk + save, ctx);
  return ctx.ycSaveFile(new Uint8Array([1]), '損益表.xlsx', 'x').then((r) => ({ r, log }));
}

(async () => {
  ck('電腦（支援分享）直接下載', await run({ desktop: true, canShare: true }), { r: 'downloaded', log: ['download:損益表.xlsx'] });
  ck('手機跳分享選單', await run({ desktop: false, canShare: true }), { r: 'shared', log: ['share:損益表.xlsx'] });
  ck('手機按取消', await run({ desktop: false, canShare: true, shareError: 'AbortError' }), { r: 'cancel', log: [] });
  ck('手機分享失敗改下載', await run({ desktop: false, canShare: true, shareError: 'NotAllowedError' }), { r: 'downloaded', log: ['download:損益表.xlsx'] });
  ck('不能分享檔案就下載', await run({ desktop: false, canShare: false }), { r: 'downloaded', log: ['download:損益表.xlsx'] });
  ck('沒有分享功能就下載', await run({ desktop: false }), { r: 'downloaded', log: ['download:損益表.xlsx'] });
  ck('沒有 matchMedia 照手機處理', await run({ noMatchMedia: true, canShare: true }), { r: 'shared', log: ['share:損益表.xlsx'] });
  console.log(pass + ' passed, ' + fail + ' failed');
  process.exit(fail ? 1 : 0);
})();
