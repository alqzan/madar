#!/usr/bin/env python3
"""Write index.html (RTL contact sheet grouped by room) for a gallery folder made by screen-gallery.sh.
Usage: python3 scripts/screen-gallery-index.py Artifacts/gallery/<stamp>"""
import csv, html, sys
from collections import OrderedDict
from pathlib import Path

ROOMS = {"lobby": "الواجهة", "habits": "العادات", "quran": "القرآن", "diary": "اليوميات", "money": "المال", "mihbara": "المحبرة"}

def main() -> int:
    if len(sys.argv) != 2:
        print(__doc__, file=sys.stderr); return 2
    folder = Path(sys.argv[1])
    rows = []
    manifest = folder / "manifest.tsv"
    if manifest.exists():
        with manifest.open(encoding="utf-8") as f:
            rows = [r for r in csv.reader(f, delimiter="\t") if len(r) == 5]
    groups: "OrderedDict[str, OrderedDict[str, list]]" = OrderedDict()
    for room, state, theme, label, image in rows:
        groups.setdefault(room, OrderedDict()).setdefault((state, label), []).append((theme, image))
    out = ['<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><title>معرض حالات الشاشات</title><style>',
           'body{font-family:-apple-system,"SF Arabic",sans-serif;margin:24px;background:#f4f1ea;color:#222}',
           'h1{font-size:22px}h2{margin-top:32px;border-bottom:1px solid #bbb;padding-bottom:6px}',
           '.row{display:flex;flex-wrap:wrap;gap:20px}figure{margin:0;width:220px}',
           'img{width:220px;aspect-ratio:430/932;object-fit:cover;border-radius:22px;border:1px solid #999;background:#ddd}',
           'figcaption{font-size:13px;margin-top:6px}.pair{display:flex;gap:8px}',
           '@media (prefers-color-scheme:dark){body{background:#1b1a18;color:#eee}}',
           '</style></head><body><h1>معرض حالات الشاشات</h1>',
           f'<p>{html.escape(folder.name)}: {len(rows)} لقطة</p>']
    for room, states in groups.items():
        out.append(f'<h2>{html.escape(ROOMS.get(room, room))}</h2><div class="row">')
        for (state, label), shots in states.items():
            out.append('<figure><div class="pair">')
            for theme, image in shots:
                out.append(f'<a href="{html.escape(image)}"><img loading="lazy" src="{html.escape(image)}" alt="{html.escape(label)} ({theme})"></a>')
            out.append(f'</div><figcaption>{html.escape(label)}<br><small>{html.escape(room)}/{html.escape(state)}</small></figcaption></figure>')
        out.append('</div>')
    out.append('</body></html>')
    (folder / "index.html").write_text("\n".join(out), encoding="utf-8")
    print(f"wrote {folder / 'index.html'}")
    return 0

if __name__ == "__main__":
    sys.exit(main())
