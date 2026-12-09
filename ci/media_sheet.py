"""Labelled contact sheet of the fake trip (photos and first video frames), so the app's
keep/reject decisions can be checked by eye. Usage: media_sheet.py <media dir> <out.jpg>"""
import os
import subprocess
import sys
import tempfile

from PIL import Image, ImageDraw

src, dest = sys.argv[1], sys.argv[2]
files = sorted(f for f in os.listdir(src) if f.lower().endswith((".jpg", ".mp4")))
cell = 200
cols = 8
rows = (len(files) + cols - 1) // cols
sheet = Image.new("RGB", (cols * cell, rows * (cell + 18)), "black")
draw = ImageDraw.Draw(sheet)
tmp = tempfile.mkdtemp()
for n, name in enumerate(files):
    path = os.path.join(src, name)
    when = ""
    if name.endswith(".jpg"):
        try:
            when = Image.open(path).getexif().get_ifd(0x8769).get(0x9003, "")[5:16]
        except Exception:
            pass
    else:
        probe = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format_tags=creation_time",
                                "-of", "csv=p=0", path], capture_output=True, text=True)
        when = probe.stdout.strip()[5:16]
    if name.endswith(".mp4"):
        frame = os.path.join(tmp, name + ".jpg")
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-ss", "1", "-i", path, "-frames:v", "1", frame], check=False)
        path = frame
    try:
        im = Image.open(path).convert("RGB")
    except Exception:
        continue
    im.thumbnail((cell, cell))
    x, y = (n % cols) * cell, (n // cols) * (cell + 18)
    sheet.paste(im, (x + (cell - im.width) // 2, y + (cell - im.height) // 2))
    draw.text((x + 4, y + cell + 2), f"{name} {when}", fill="white")
sheet.save(dest, quality=85)
