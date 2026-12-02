// 公版登入／註冊的機器人驗證（window.ycCaptcha，tool/patch_index.py）的檢查：Cloudflare 用假的。
// 用法（要有 playwright）：node tool/book_check/auth_captcha_check.cjs（可用 CHROME= 指定瀏覽器）
const { chromium } = require('playwright');
const fs=require('fs');
const src=fs.readFileSync(__dirname+'/../patch_index.py','utf8');
const cap=src.match(/(window\.ycCaptcha = function[\s\S]*?\n\};\n)/)[1];
const FAKE=(mode)=>`(()=>{window.turnstile={render(sel,o){window.opts=o;if('${mode}'==='ok')setTimeout(()=>o.callback('tok-1'),20);if('${mode}'==='err')setTimeout(()=>o['error-callback'](),20);return 'w1';},remove(){window.removed=1;}};const u=new URL(document.currentScript.src);window[u.searchParams.get('onload')]();})();`;
let pass=0,fail=0;const ck=(n,g,w)=>{const y=JSON.stringify(g)===JSON.stringify(w);y?pass++:fail++;console.log((y?'PASS ':'FAIL ')+n+(y?'':' got='+JSON.stringify(g)));};
(async()=>{const b=await chromium.launch(process.env.CHROME?{executablePath:process.env.CHROME,args:['--no-sandbox']}:{});
for (const mode of ['ok','err','cancel','netfail']){
  const p=await b.newPage();
  await p.route('https://challenges.cloudflare.com/**',r=> mode==='netfail'? r.abort(): r.fulfill({contentType:'text/javascript',body:FAKE(mode)}));
  await p.setContent('<html><body></body></html>'); await p.addScriptTag({content:cap});
  const res=p.evaluate(()=>window.ycCaptcha('0x4AAAAAAAkey').then(t=>({t}),e=>({e:e.message})));
  if(mode==='cancel'){await p.waitForSelector('button');await p.click('button');}
  const r=await res;
  ck(mode+' result', r, {ok:{t:'tok-1'},err:{e:'驗證沒有通過，請再試一次'},cancel:{e:'已取消'},netfail:{e:'驗證程式下載失敗，請檢查網路'}}[mode]);
  ck(mode+' overlay removed', await p.evaluate(()=>document.querySelectorAll('#yc-cf').length),0);
  if(mode==='ok') ck('opts', await p.evaluate(()=>[opts.sitekey,opts.action]),['0x4AAAAAAAkey','auth']);
  await p.close();}
await b.close();console.log(pass+' passed, '+fail+' failed');process.exit(fail?1:0);})();
