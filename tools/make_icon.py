"""Make the NgcDestroyer textures from the NgcFarm logo: python tools/make_icon.py <NgcFarm>/curseforge/logo.png
Media/destroyer.tga (64 px: Modules list icon) and Media/destroyer_logo.tga (128 px: page header) =
the original logo (paw, gold ring) with a small red X in the bottom-right corner, overlapping the ring
like the envelope of the Mailer icon. Transparent background, 32-bit TGA (what the WoW client reads)."""
import pathlib
import sys
from PIL import Image, ImageDraw

src = Image.open(sys.argv[1]).convert('RGBA')
S = 512
base = src.resize((S, S), Image.LANCZOS)
d = ImageDraw.Draw(base)
# badge: dark round plate with a thin gold edge (the NgcFarm border style), red X on it
r = 114                      # badge radius: large enough to read at 16 px
cx, cy = S - r - 10, S - r - 10
d.ellipse((cx - r, cy - r, cx + r, cy + r), fill=(18, 18, 20, 255))
d.ellipse((cx - r + 10, cy - r + 10, cx + r - 10, cy + r - 10), outline=(217, 161, 107, 255), width=10)
a = int(r * 0.50)            # half length of a stroke
for width, color in ((64, (18, 18, 20, 255)), (46, (232, 36, 36, 255))):
    d.line([(cx - a, cy - a), (cx + a, cy + a)], fill=color, width=width)
    d.line([(cx - a, cy + a), (cx + a, cy - a)], fill=color, width=width)
for px, py in ((cx - a, cy - a), (cx + a, cy + a), (cx - a, cy + a), (cx + a, cy - a)):
    d.ellipse((px - 23, py - 23, px + 23, py + 23), fill=(232, 36, 36, 255))   # round stroke ends
ROOT = pathlib.Path(__file__).resolve().parent.parent
(ROOT / 'Media').mkdir(exist_ok=True)
for size, out in ((64, 'destroyer.tga'), (128, 'destroyer_logo.tga')):
    base.resize((size, size), Image.LANCZOS).save(ROOT / 'Media' / out)
if len(sys.argv) > 2:        # optional preview sheet (16, 32, 64, 128 px on the NgcFarm background)
    sheet = Image.new('RGBA', (16 + 32 + 64 + 128 + 50, 140), (14, 14, 15, 255))
    x = 10
    for size in (16, 32, 64, 128):
        sheet.alpha_composite(base.resize((size, size), Image.LANCZOS), (x, 6))
        x += size + 10
    sheet.save(sys.argv[2])
