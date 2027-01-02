# Draws the pictures Windows asks of a Store app from Sheaf's icon: python3 windows/store/pictures.py
from pathlib import Path
from PIL import Image
here = Path(__file__).parent
icon = Image.open(here.parents[1] / "scripts" / "AppIcon-1024.png").convert("RGBA")
icon = icon.crop(icon.getchannel("A").point(lambda a: 255 if a > 40 else 0).getbbox())
def draw(name, w, h, share):
    side = max(1, round(min(w, h) * share)); page = Image.new("RGBA", (w, h))
    small = icon.resize((side, side), Image.LANCZOS); page.paste(small, ((w - side) // 2, (h - side) // 2), small)
    page.save(here / "Assets" / f"{name}.png", optimize=True)
for scale in 100, 125, 150, 200, 400:
    of = lambda n: round(n * scale / 100)
    draw(f"Square44x44Logo.scale-{scale}", of(44), of(44), .9)
    draw(f"Square150x150Logo.scale-{scale}", of(150), of(150), .6)
    draw(f"Wide310x150Logo.scale-{scale}", of(310), of(150), .6)
    draw(f"StoreLogo.scale-{scale}", of(50), of(50), .92)
for size in 16, 20, 24, 32, 40, 48, 64, 256:
    for form in "", "_altform-unplated", "_altform-lightunplated":
        draw(f"Square44x44Logo.targetsize-{size}{form}", size, size, 1)
