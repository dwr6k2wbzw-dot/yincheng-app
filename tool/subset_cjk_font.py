"""重新產生內建中文字型（老闆 2026-10-29：現代黑體）。

App 介面新增中文字時跑一次（需要 fonttools 與思源黑體可變字型 NotoSansTC[wght].ttf，
來源 https://github.com/google/fonts/tree/main/ofl/notosanstc ，SIL OFL 授權）：

    pip install fonttools
    python3 tool/subset_cjk_font.py <NotoSansTC[wght].ttf 的路徑>

會掃 lib/ 程式裡（註解除外）用到的中文字和符號，產生 assets/fonts/NotoSansTC-{Regular,Medium,Bold}.ttf。
沒收進來的字（例如資料裡的品名）App 仍會由瀏覽器補下載，只是按鈕這類元件寬度可能量不準。
"""
import glob
import subprocess
import sys
import tempfile
import unicodedata

from fontTools.ttLib import TTFont
from fontTools.varLib import instancer

EXTRA = '，。、；：？！「」『』（）《》〈〉【】…—～・／＋－×÷＝％＄＃＆＊＠　'


def _code_only(line: str) -> str:
    """拿掉行尾的 // 註解。引號還沒關就是字串裡的 //（網址），留著：寧可多收幾個字，不要漏掉。"""
    i = line.find('//')
    while i >= 0:
        if line[:i].count("'") % 2 == 0 and line[:i].count('"') % 2 == 0:
            return line[:i]
        i = line.find('//', i + 2)
    return line


def ui_chars() -> str:
    """介面用到的中文字與符號（⋯ › ○ ▲ ✓ 這類 Geist 沒有的也要收）。

    2026-12-22 改：原本用正規式抓引號裡的字，字串裡又有引號時（'${a ? '甲' : '乙'}'）會錯位，
    漏掉二十幾個字也檢查不出來。程式碼本身都是英數，註解拿掉後剩下的非英數字就是介面上的字。"""
    chars = set(EXTRA)
    for f in glob.glob('lib/**/*.dart', recursive=True):
        for line in open(f, encoding='utf-8'):
            chars.update(c for c in _code_only(line) if ord(c) > 0x7f)
    return ''.join(sorted(c for c in chars if unicodedata.category(c)[0] not in 'CZ' or c == '　'))


def _missing(font_cmap) -> set:
    """內建兩套字型（Geist 英數、思源黑體中文）都沒有的字"""
    geist = TTFont('assets/fonts/Geist-Regular.ttf').getBestCmap()
    return {c for c in ui_chars() if ord(c) not in font_cmap and ord(c) not in geist and c not in NOT_IN_SOURCE}


def main(src: str) -> None:
    text = ui_chars()
    with tempfile.TemporaryDirectory() as tmp:
        open(f'{tmp}/sub.txt', 'w', encoding='utf-8').write(text)
        for weight, name in [(400, 'Regular'), (500, 'Medium'), (700, 'Bold')]:
            inst = instancer.instantiateVariableFont(TTFont(src), {'wght': weight})
            inst.save(f'{tmp}/{name}.ttf')
            subprocess.run(['pyftsubset', f'{tmp}/{name}.ttf', f'--text-file={tmp}/sub.txt', '--layout-features=*',
                            '--no-hinting', f'--output-file=assets/fonts/NotoSansTC-{name}.ttf'], check=True)
    print(f'{len(text)} 個字')


# 這幾個字思源黑體（繁中）本身沒有（日文的「様営毎」、選單的「⋮」），只能由瀏覽器補下載
NOT_IN_SOURCE = set('様営毎⋮')


def check() -> None:
    """PR 檢查用：App 介面的字有沒有都在內建字型裡（沒有的字剛打開會先變方框，等瀏覽器補下載；
    公版試用報告 2026-12-02）。只提醒、不擋：少字時照上面的說明重新產生一次。"""
    missing = []
    for name in ['Regular', 'Medium', 'Bold']:
        missing += _missing(TTFont(f'assets/fonts/NotoSansTC-{name}.ttf').getBestCmap())
    if missing:
        chars = ''.join(sorted(set(missing)))
        print(f'::warning title=內建中文字型少了 {len(set(missing))} 個字::{chars}（照 tool/subset_cjk_font.py 的說明重新產生，不然剛打開會先出現方框）')
    else:
        print('內建中文字型：介面用到的字都有')


if __name__ == '__main__':
    if sys.argv[1:] == ['--check']:
        check()
    else:
        main(sys.argv[1])
