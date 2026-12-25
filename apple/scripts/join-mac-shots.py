"""Joins the parts drawn by MacTour into pictures of whole windows: join-mac-shots.py <folder> <output folder> light|dark. Needs Pillow."""
import pathlib, sys
from PIL import Image, ImageChops, ImageDraw

source, output, look = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]), sys.argv[3]
output.mkdir(parents=True, exist_ok=True)

def rounded(image, radius):
    mask = Image.new("L", image.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, image.width - 1, image.height - 1), radius, fill=255)
    image.putalpha(mask)
    return image

for page in sorted(source.glob("*-page.png")):
    name = page.name.removesuffix("-page.png")
    image = Image.open(page).convert("RGB")
    bar = Image.open(source / f"{name}-bar.png").convert("RGB").resize(image.size)
    top = (0, 0, image.width, 104)
    join = ImageChops.lighter if look == "dark" else ImageChops.darker
    sheet = source / f"{name}-sheet.png"
    if sheet.exists(): image = Image.blend(image, Image.new("RGB", image.size, "black"), 0.2)
    image.paste(join(image.crop(top), bar.crop(top)), top)
    if sheet.exists():
        card = rounded(Image.open(sheet).convert("RGB"), 40)
        image.paste(card, ((image.width - card.width) // 2, (image.height - card.height) // 2), card)
    rounded(image, 32).save(output / f"{name}.png")
