#!/usr/bin/env python3
"""PR 檢查的測試沒過時，把是哪一項、為什麼寫成註記：GitHub 的整份紀錄要另外下載才看得到，註記在 PR 上直接看得到。
測試那幾行加 `--file-reporter json:<檔名>.json`，沒過時最後一步跑：python3 tool/test_fail_notes.py <檔名>.json ...
瀏覽器跑的測試，原因只印在畫面上、不在 json 裡，所以那幾行另外 `| tee <檔名>.log`。
"""
import json
import pathlib
import sys


def thrown(lines):
    """畫面上每一段「The following … was thrown」連同後面幾行（原因寫在那裡），照印出來的順序"""
    out, left = [], 0
    for l in lines:
        left = 7 if l.strip().startswith('The following') else left
        if left and l.strip():
            out.append(l.strip()[:200])
            left -= 1
    return out


def fails(path):
    """[(測試檔, 測試名稱, 原因)]；開始了沒有結束的（卡住、被中斷）也算"""
    suites, tests, why, done = {}, {}, {}, set()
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
        elif kind == 'error':
            why.setdefault(e['testID'], []).append(e['error'])
        elif kind == 'testDone':
            done.add(e['testID'])
            if e['result'] != 'success':
                yield (*tests[e['testID']], why.get(e['testID'], ['']))
    for i, t in tests.items():
        if i not in done:
            yield (*t, ['沒有跑完（卡住或被中斷）'])


def note(title, lines):
    print(f'::error title={title}::' + '\n'.join(lines).replace('%', '%25').replace('\r', '').replace('\n', '%0A'))


def main():
    for name in sys.argv[1:]:
        p = pathlib.Path(name)
        for file, test, why in fails(p) if p.exists() else ():
            note(f'沒過：{file}', [test, *[l.strip() for l in '\n'.join(why).splitlines() if l.strip()][:14]])
        log = p.with_suffix('.log')
        if log.exists() and (why := thrown(log.read_text(encoding='utf-8', errors='replace').splitlines())):
            note(f'{p.stem} 沒過的原因（照印出來的順序）', why[:80])


if __name__ == '__main__':
    main()
