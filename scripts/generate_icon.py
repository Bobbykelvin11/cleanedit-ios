"""Draws the CleanEdit app icon (photo card + sparkle eraser) -> AppIcon-1024.png."""
import os
from PIL import Image, ImageDraw, ImageFilter

OUT = os.path.join(os.path.dirname(__file__), "..", "CleanEdit", "Assets.xcassets", "AppIcon.appiconset", "AppIcon-1024.png")
S = 2048
top, bot = (90, 150, 255), (40, 70, 200)
grad = Image.linear_gradient("L").resize((S, S))
img = Image.composite(Image.new("RGB", (S, S), bot), Image.new("RGB", (S, S), top), grad).convert("RGBA")
glow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
ImageDraw.Draw(glow).ellipse([S * .05, 0, S * .85, S * .6], fill=(255, 255, 255, 60))
img = Image.alpha_composite(img, glow.filter(ImageFilter.GaussianBlur(200)))
shadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
card = [S * .2, S * .24, S * .8, S * .76]
ImageDraw.Draw(shadow).rounded_rectangle([card[0], card[1] + S * .03, card[2], card[3] + S * .03], int(S * .07), fill=(10, 20, 80, 120))
img = Image.alpha_composite(img, shadow.filter(ImageFilter.GaussianBlur(50)))
d = ImageDraw.Draw(img)
d.rounded_rectangle(card, int(S * .07), fill=(255, 255, 255, 255))
# mountains + sun
d.polygon([(S * .26, S * .68), (S * .42, S * .46), (S * .56, S * .68)], fill=(120, 160, 255, 255))
d.polygon([(S * .44, S * .68), (S * .58, S * .52), (S * .74, S * .68)], fill=(70, 110, 230, 255))
d.ellipse([S * .6, S * .3, S * .7, S * .4], fill=(255, 200, 70, 255))
# check badge
cx, cy, r = S * .74, S * .74, S * .13
d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=(30, 200, 120, 255), outline=(255, 255, 255, 255), width=int(S * .02))
d.line([(cx - r * .5, cy), (cx - r * .1, cy + r * .4), (cx + r * .55, cy - r * .4)], fill=(255, 255, 255, 255), width=int(S * .035), joint="curve")
img = img.convert("RGB").resize((1024, 1024), Image.LANCZOS)
os.makedirs(os.path.dirname(OUT), exist_ok=True)
img.save(OUT, "PNG")
print("wrote", OUT)
