#!/usr/bin/env python3
"""小燈說明書裡「」括起來的按鈕、頁面名稱，抄一份進 test/fixtures/manual_names.txt。

說明書（ops 的 supabase/functions/assistant/knowledge.ts）在另一個 repo，這邊改了按鈕的字，那邊不會知道，
小燈就會教店家按不存在的按鈕（測試報告 2026-12-23 F-02：有 8 處是舊的）。
test/manual_names_test.dart 會檢查名單上的字在 App 裡都找得到；改了說明書就重跑這支：
    python3 tool/manual_names.py ../../yincheng-ops/supabase/functions/assistant/knowledge.ts
"""
import re
import sys


def names(text: str) -> list[str]:
    out: list[str] = []
    for quoted in re.findall(r'「([^「」\n]{1,60})」', text):
        for part in re.split(r'\s*→\s*', quoted):
            part = part.strip()
            if part and part not in out:
                out.append(part)
    return out


if __name__ == '__main__':
    src = open(sys.argv[1], encoding='utf-8').read()
    body = src[src.index('APP_KNOWLEDGE = `') + len('APP_KNOWLEDGE = `'):]
    found = names(body)
    with open('test/fixtures/manual_names.txt', 'w', encoding='utf-8') as f:
        f.write('\n'.join(found) + '\n')
    print(f'{len(found)} 個名字')
