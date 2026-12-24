"""Draws the temporary icon: a speech bubble with two eyes. Usage: python3 make-icon.py OUTPUT_DIR"""
import json, sys
from pathlib import Path
from PIL import Image, ImageDraw

S = 4096
def draw(top, bottom, body, line):
    img = Image.new("RGB", (1, S))
    for y in range(S):
        img.putpixel((0, y), tuple(round(a + (b - a) * y / S) for a, b in zip(top, bottom)))
    img = img.resize((S, S))
    d = ImageDraw.Draw(img)
    def bubble(grow, fill):
        d.rounded_rectangle((820 - grow, 900 - grow, 3276 + grow, 2900 + grow), 900 + grow, fill=fill)
    w = 130
    tail = [(1250, 2700), (1180, 3420), (2050, 2800)]
    bubble(w, line)
    d.polygon(tail, fill=line); d.line(tail + tail[:2], fill=line, width=w * 2, joint="curve")
    for p in tail: d.ellipse((p[0] - w, p[1] - w, p[0] + w, p[1] + w), fill=line)
    bubble(0, body)
    d.polygon(tail, fill=body)
    for x in (1640, 2456):
        d.rounded_rectangle((x - 125, 1580, x + 125, 2180), 125, fill=line)
    return img.resize((1024, 1024), Image.LANCZOS)

out = Path(sys.argv[1])
draw((232, 240, 254), (205, 222, 252), (255, 255, 255), (27, 33, 48)).save(out / "light.png")
draw((38, 42, 54), (22, 24, 32), (44, 49, 63), (232, 238, 250)).save(out / "dark.png")
size = {"idiom": "universal", "platform": "ios", "size": "1024x1024"}
(out / "Contents.json").write_text(json.dumps({
    "images": [{**size, "filename": "light.png"},
               {**size, "filename": "dark.png", "appearances": [{"appearance": "luminosity", "value": "dark"}]}],
    "info": {"author": "xcode", "version": 1}}, indent=2))
