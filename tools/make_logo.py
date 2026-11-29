#!/usr/bin/env python3
"""Draw the SB3 logo: navy badge, orange border, basketball, speed streaks,
heavy italic SB3 wordmark. Writes assets/logo.png (+ .ico for the exe)."""
from PIL import Image, ImageDraw, ImageFont
import os

S = 1024
NAVY = (16, 34, 78, 255)
NAVY_D = (7, 16, 40, 255)
ORANGE = (242, 106, 27, 255)
WHITE = (245, 247, 250, 255)
BALL = (228, 114, 36, 255)
SEAM = (40, 24, 12, 255)
FONT = "/usr/share/fonts/truetype/dejavu/DejaVuSans-BoldOblique.ttf"

img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
d = ImageDraw.Draw(img)

# ---------------------------------------------------------------- badge
badge = (70, 250, 954, 774)
d.rounded_rectangle(badge, radius=64, fill=NAVY, outline=ORANGE, width=18)
inner = (badge[0] + 24, badge[1] + 24, badge[2] - 24, badge[3] - 24)
d.rounded_rectangle(inner, radius=44, outline=(255, 255, 255, 55), width=4)

# ---------------------------------------------------------------- streaks
def streak(x0, x1, y, h, col):
    dx = int(h * 1.1)          # italic lean
    d.polygon([(x0 + dx, y), (x1 + dx, y), (x1, y + h), (x0, y + h)], fill=col)

streak(120, 330, 356, 30, ORANGE)
streak(100, 270, 430, 22, (255, 255, 255, 220))
streak(140, 300, 640, 24, (255, 255, 255, 150))
streak(110, 250, 700, 18, ORANGE)

# ---------------------------------------------------------------- ball
bc = (748, 500)
br = 170
# contact shadow on the badge
sh = Image.new("RGBA", (S, S), (0, 0, 0, 0))
sd = ImageDraw.Draw(sh)
sd.ellipse([bc[0] - br + 16, bc[1] - br + 26, bc[0] + br + 16, bc[1] + br + 26],
           fill=(0, 0, 0, 110))
img = Image.alpha_composite(img, sh)

ball = Image.new("RGBA", (S, S), (0, 0, 0, 0))
bd = ImageDraw.Draw(ball)
bd.ellipse([bc[0] - br, bc[1] - br, bc[0] + br, bc[1] + br], fill=BALL)
# top-left highlight
hl = Image.new("RGBA", (S, S), (0, 0, 0, 0))
hd = ImageDraw.Draw(hl)
hd.ellipse([bc[0] - br + 16, bc[1] - br + 12, bc[0] + br * 0.25, bc[1] + br * 0.25],
           fill=(255, 190, 120, 80))
ball = Image.alpha_composite(ball, hl)
bd = ImageDraw.Draw(ball)
bw = 10
bd.line([(bc[0], bc[1] - br), (bc[0], bc[1] + br)], fill=SEAM, width=bw)
bd.line([(bc[0] - br, bc[1]), (bc[0] + br, bc[1])], fill=SEAM, width=bw)
bb = [bc[0] - br * 0.62, bc[1] - br, bc[0] + br * 0.62, bc[1] + br]
bd.arc(bb, start=90, end=270, fill=SEAM, width=bw)   # left curve
bd.arc(bb, start=270, end=90, fill=SEAM, width=bw)   # right curve
img = Image.alpha_composite(img, ball)

# ---------------------------------------------------------------- wordmark
d = ImageDraw.Draw(img)
font = ImageFont.truetype(FONT, 330)
text = "SB3"
cx, cy = 430, 505
# hard orange drop shadow
d.text((cx + 11, cy + 14), text, font=font, fill=ORANGE, anchor="mm")
# white letters with a deep navy keyline
d.text((cx, cy), text, font=font, fill=WHITE, anchor="mm",
       stroke_width=24, stroke_fill=NAVY_D)

# ---------------------------------------------------------------- crop + save
bbox = img.getbbox()
pad = 24
bbox = (max(0, bbox[0] - pad), max(0, bbox[1] - pad),
        min(S, bbox[2] + pad), min(S, bbox[3] + pad))
out = img.crop(bbox)

here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))  # project root
png = os.path.join(here, "assets", "logo.png")
os.makedirs(os.path.dirname(png), exist_ok=True)
out.save(png)
print("wrote", png, out.size)

ico = os.path.join(here, "assets", "logo.ico")
out.save(ico, format="ICO", sizes=[(16, 16), (24, 24), (32, 32),
                                   (48, 48), (64, 64), (128, 128), (256, 256)])
print("wrote", ico)
