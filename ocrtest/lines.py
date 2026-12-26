import json, os, subprocess, difflib
from PIL import Image, ImageOps, ImageFilter
ws = os.environ['GITHUB_WORKSPACE'] + '/ocrtest'
truth = ['۲ عدد سردنده ۱ جوشی گازی', '۱ عدد مهره ماسوره ۱ مارک توپی گازی', '۵ عدد تفلون صورتی',
         '۱ عدد تبدیل ۱ به ۱/۲ گازی دنده ای', '۱ عدد مغزی ۱/۲ گازی', '۱۵ نخ سیم جوش MT12 سایز ۲.۵']
ys = [(10,180),(200,325),(355,470),(515,670),(715,870),(885,1015)]
im = Image.open(ws + '/sample.jpg').convert('L')
out = {}
for mode in ['plain', 'strong']:
    rows = []
    for i, (a, b) in enumerate(ys):
        c = im.crop((0, a, 1365, b))
        if mode == 'strong':
            c = ImageOps.autocontrast(c, cutoff=(2, 0)).point(lambda v: int(255 * (v / 255) ** 2.2)).filter(ImageFilter.UnsharpMask(3, 180))
        c = ImageOps.expand(c, 30, fill=c.getpixel((2, 2)))
        c.convert('RGB').save('/tmp/l.png')
        subprocess.run(['python', 'run_ocr.py', '--device', 'cpu', '--policy', 'original', '--image', '/tmp/l.png', '--output', '/tmp/r.json'])
        try:
            t = json.load(open('/tmp/r.json'))['text'].strip().replace('\n', ' ')
            os.remove('/tmp/r.json')
        except Exception as e:
            t = ''
        rows.append([t, round(100 * difflib.SequenceMatcher(None, truth[i], t).ratio())])
    out[mode] = rows
    json.dump(out, open(ws + '/lines.json', 'w'), ensure_ascii=False)
