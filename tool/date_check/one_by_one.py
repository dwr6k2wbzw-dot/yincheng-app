#!/usr/bin/env python3
"""暫時的：把 pr-check.yml「其他畫面」那幾行的測試一支一支跑，每支最多 200 秒，哪一支、為什麼沒過寫成註記。
用法：python3 tool/date_check/one_by_one.py <第幾份> <共幾份>
"""
import pathlib
import re
import subprocess
import sys

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import run  # noqa: E402

shard, total = int(sys.argv[1]), int(sys.argv[2])
jobs = [([a for a in c if not a.startswith('test/')], f) for c in run.commands()[4:] for f in c if f.startswith('test/')]
bad = 0
for i, (args, f) in enumerate(jobs):
    if i % total != shard:
        continue
    p = subprocess.Popen(['flutter', 'test', '-r', 'expanded', *args, f], cwd=run.ROOT, text=True,
                         stdout=subprocess.PIPE, stderr=subprocess.STDOUT, start_new_session=True)
    try:
        out, _ = p.communicate(timeout=200)
        hung = False
    except subprocess.TimeoutExpired:
        subprocess.run(['pkill', '-9', '-f', 'chrome'])
        subprocess.run(['kill', '-9', f'-{p.pid}'])
        out, _ = p.communicate()
        hung = True
    lines = [l for l in out.splitlines() if l.strip()]
    print('\n'.join(lines[-400:]))
    if p.returncode == 0 and not hung:
        print(f'::notice title=OK {f}::{lines[-1][:100]}')
        continue
    bad += 1
    fails = sorted({re.sub(r'^[0-9:]+ \+\d+( ~\d+)?( -\d+)?: ', '', l)[:200] for l in lines if l.endswith('[E]')})
    why, left = [], 0
    for l in lines:
        if re.search(r'_test\.dart \d+:\d+', l) and not left:
            why.append(l.strip()[:120])
        left = 9 if l.startswith('The following') or l.lstrip().startswith(('Expected:', 'TimeoutException', 'Error:')) else left
        if left:
            why.append(l.strip()[:240])
            left -= 1
    msg = '\n'.join([('卡住：最後一行 ' + (lines[-1][:200] if lines else '（沒有輸出）')) if hung else '沒過', *fails, '', *why[:60]])
    print(f'::error title={"HANG" if hung else "FAIL"} {f}::' + msg.replace('%', '%25').replace('\n', '%0A'))
sys.exit(1 if bad else 0)
