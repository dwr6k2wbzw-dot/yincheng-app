"""驗收用的假照片：80 張、每張不一樣、上面有大大的編號（不是真的單據）。用法：python3 photos.py <輸出資料夾>"""
import colorsys
import os
import sys

from PIL import Image, ImageChops, ImageDraw

out = sys.argv[1]
os.makedirs(out, exist_ok=True)
SEG = {0: 'abcdef', 1: 'bc', 2: 'abged', 3: 'abgcd', 4: 'fgbc', 5: 'afgcd', 6: 'afgedc', 7: 'abc', 8: 'abcdefg', 9: 'abcdfg'}


def digit(d, x, y, n, w=260, h=460, t=54):
    box = {'a': (0, 0, w, t), 'g': (0, (h - t) // 2, w, (h + t) // 2), 'd': (0, h - t, w, h), 'f': (0, 0, t, h // 2), 'b': (w - t, 0, w, h // 2),
           'e': (0, h // 2, t, h), 'c': (w - t, h // 2, w, h)}
    for s in SEG[n]:
        a, b, c, e = box[s]
        d.rectangle((x + a, y + b, x + c, y + e), fill=(20, 20, 20))


total = 0
for i in range(1, 81):
    r, g, b = (int(v * 255) for v in colorsys.hsv_to_rgb((i * 0.381) % 1, 0.35, 0.85))
    im = Image.new('RGB', (1200, 1600), (r, g, b))
    noise = Image.effect_noise((1200, 1600), 34).convert('RGB')
    im = ImageChops.add(im, noise, scale=1, offset=-128)
    d = ImageDraw.Draw(im)
    digit(d, 280, 520, i // 10)
    digit(d, 640, 520, i % 10)
    for k in range(6):
        d.rectangle((120, 1120 + k * 70, 1080, 1126 + k * 70), fill=(60, 60, 60))
    p = f'{out}/{i}.jpg'
    im.save(p, 'JPEG', quality=78)
    total += os.path.getsize(p)
print(f'假照片 80 張，平均 {total // 80 // 1024} KB')
