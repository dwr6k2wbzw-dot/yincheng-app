#!/usr/bin/env python3
"""PR 檢查的測試沒過時，把是哪一項、為什麼寫成註記：GitHub 的整份紀錄要另外下載才看得到，註記在 PR 上直接看得到。
測試那幾行加 `--file-reporter json:<檔名>`，沒過時最後一步跑：python3 tool/test_fail_notes.py <檔名>...
"""
import json
import pathlib
import sys


def fails(path):
    """[(測試檔, 測試名稱, 原因)]；開始了沒有結束的（卡住、被中斷）也算"""
    suites, tests, why, done, caught = {}, {}, {}, set(), set()
    for line in path.read_text(encoding='utf-8').splitlines():
        try:
            e = json.loads(line)
        except ValueError:
            continue
        kind = e.get('type') if isinstance(e, dict) else None
        if kind == 'suite':
            suites[e['suite']['id']] = pathlib.Path(e['suite'].get('path') or '').name
        elif kind == 'testStart':
            tests[e['test']['id']] = (suites.get(e['test']['suiteID'], ''), e['test']['name'])
        elif kind == 'print':
            # 瀏覽器跑的測試一行印一次：從「EXCEPTION CAUGHT」那一行開始收，到收尾的橫線為止
            i, m = e['testID'], e.get('message', '')
            if 'EXCEPTION CAUGHT' in m or i in caught:
                why.setdefault(i, []).append(m)
                caught.add(i)
                if m.rstrip().endswith('═' * 20) and 'EXCEPTION CAUGHT' not in m.splitlines()[-1]:
                    caught.discard(i)
        elif kind == 'error':
            why.setdefault(e['testID'], []).append(e['error'])
        elif kind == 'testDone':
            done.add(e['testID'])
            if e['result'] != 'success':
                yield (*tests[e['testID']], why.get(e['testID'], ['']))
    for i, t in tests.items():
        if i not in done:
            yield (*t, ['沒有跑完（卡住或被中斷）'])


def main():
    for name in sys.argv[1:]:
        p = pathlib.Path(name)
        for file, test, why in fails(p) if p.exists() else ():
            lines = [l.strip() for l in '\n'.join(why).splitlines() if l.strip() and not l.startswith(('══', '──'))]
            # 前面幾行是原因；堆疊只留測試檔自己的那幾行（錯在第幾行）
            cut = next((n for n, l in enumerate(lines) if l.startswith('When the exception was thrown')), len(lines))
            msg = '\n'.join([test, *lines[:min(cut, 14)], *[l for l in lines[cut:] if '_test.dart' in l][:3]])
            print(f'::error title=沒過：{file}::' + msg.replace('%', '%25').replace('\r', '').replace('\n', '%0A'))


if __name__ == '__main__':
    main()
