#!/usr/bin/env python3
"""日期預演：把 App 的時鐘撥到別天，跑一次 PR 檢查裡的每一項測試（程式碼檢查 2026-12-25 第 1 件）。

起因：有兩項測試把日期寫死，到了 2027 年 1 月整個月都會失敗，App 一整個月上不了新版；每月 1 號前後也有幾項會自己失敗。
每個月 20 號由 .github/workflows/date-check.yml 用下個月的日子先跑一次，失敗了還有時間改。

做法：在 CI 的工作目錄裡把 lib、test 的 DateTime.now() 換成 zgNow()（加上位移的現在），測試照 pr-check.yml 裡寫的那幾行跑。
只改工作目錄，不會送回 repo；在自己電腦上不要跑（會改到你的檔案），要跑加 --here。

用法：python3 tool/date_check/run.py 2027-01-01T12:00:00+08:00 [--here]
      python3 tool/date_check/run.py --dates [YYYY-MM]   # 印出要預演的日子（JSON，給 workflow 用；沒給月份＝下個月）
"""
import datetime as dt
import json
import os
import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
CLOCK = """const _zg = String.fromEnvironment('ZG_NOW');
final Duration _off = _zg.isEmpty ? Duration.zero : DateTime.parse(_zg).difference(DateTime.now());
DateTime zgNow() => DateTime.now().add(_off);
"""


def dates(month=None):
    """下個月最容易出事的四個時間：1 號半夜（日曆換月了、還沒換日）、1 號中午（這個月還沒有資料）、月中、最後一天半夜前"""
    if month:
        y, m = map(int, month.split('-'))
    else:
        t = dt.datetime.now(dt.timezone(dt.timedelta(hours=8)))
        y, m = (t.year + 1, 1) if t.month == 12 else (t.year, t.month + 1)
    last = (dt.date(y + m // 12, m % 12 + 1, 1) - dt.timedelta(days=1)).day
    return [f'{y}-{m:02d}-{d:02d}T{h}:00+08:00' for d, h in ((1, '00:30'), (1, '12:00'), (15, '20:00'), (last, '23:30'))]


def patch():
    n, need = 0, set()
    (ROOT / 'lib/zg_now.dart').write_text(CLOCK, encoding='utf-8')
    for f in [*ROOT.glob('lib/**/*.dart'), *ROOT.glob('test/**/*.dart')]:
        s = f.read_text(encoding='utf-8')
        if 'DateTime.now()' not in s or f.name == 'zg_now.dart':
            continue
        f.write_text(s.replace('DateTime.now()', 'zgNow()'), encoding='utf-8')
        # part 檔自己不能寫 import，加在它的主檔（Codex P1）
        part = re.search(r"^part of\s+'([^']+)';", s, re.M)
        need.add((f.parent / part.group(1)).resolve() if part else f)
        n += 1
    for f in need:
        s = f.read_text(encoding='utf-8')
        # 接在最後一個 import 後面；沒有 import 的放在 library 或檔案最前面
        at = [m.end() for m in re.finditer(r"^import\s[^;]*;[^\n]*\n", s, re.M)]
        lib = re.search(r'^library[^;]*;\n', s, re.M)
        pos = at[-1] if at else lib.end() if lib else 0
        f.write_text(s[:pos] + "import 'package:yincheng_ops/zg_now.dart';\n" + s[pos:], encoding='utf-8')
    print(f'換了 {n} 個檔案的時鐘')


def commands():
    """pr-check.yml 裡的 flutter test 那幾行（單元測試只跑台北時區那一次）"""
    text = (ROOT / '.github/workflows/pr-check.yml').read_text(encoding='utf-8')
    out = []
    for m in re.finditer(r'^\s*(?:run:\s*)?(TZ=\S+\s+)?flutter test(.*)$', text, re.M):
        if m.group(1) and 'Taipei' not in m.group(1):
            continue
        out.append(m.group(2).split())
    if len(out) < 4:
        sys.exit(f'pr-check.yml 只找到 {len(out)} 行測試，寫法是不是改了？')
    return out


def main():
    a = sys.argv[1:]
    if a and a[0] == '--dates':
        return print(json.dumps(dates(a[1] if len(a) > 1 and a[1] else None)))
    when = a[0]
    dt.datetime.fromisoformat(when)
    if not os.environ.get('CI') and '--here' not in a:
        sys.exit('這支會改到工作目錄的檔案，只在 CI 跑；真的要在這裡跑，加 --here')
    patch()
    env = {**os.environ, 'TZ': 'Asia/Taipei'}
    bad = 0
    for args in commands():
        name = ('公版・' if 'SELF_SIGNUP' in ' '.join(args) else '') + ('瀏覽器' if '--platform' in args else '單元')
        r = subprocess.run(['flutter', 'test', '-r', 'expanded', f'--dart-define=ZG_NOW={when}', *args],
                           cwd=ROOT, env=env, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        lines = r.stdout.splitlines()
        print('\n'.join(lines[-3:]))
        if r.returncode == 0:
            print(f'::notice title={when} {name}::{lines[-1][:120]}')
            continue
        bad += 1
        fails = sorted({re.sub(r'^[0-9:]+ \+\d+( ~\d+)?( -\d+)?: ', '', l).replace(f'{ROOT}/test/', '')[:200] for l in lines if l.endswith('[E]')})
        # 每一段「The following … was thrown」連同後面幾行（原因寫在那裡）
        why, left = [], 0
        for l in lines:
            left = 7 if l.startswith('The following') else left
            if left and l.strip():
                why.append(l.strip()[:200])
                left -= 1
        print('\n'.join(l for l in lines if l.strip())[-20000:])
        msg = '\n'.join([*(fails or ['（沒有列出是哪一項，看紀錄）']), '', *why[:80]])
        print(f'::error title={when} {name} 有 {len(fails)} 項失敗::' + msg.replace('%', '%25').replace('\n', '%0A'))
    sys.exit(1 if bad else 0)


if __name__ == '__main__':
    main()
