"""Builds a fake 3-day trip for the simulator test run: real photos from picsum.photos
(with EXIF dates), a few deliberately bad shots (blurry, dark, duplicate) and short
videos made from photos with ffmpeg."""
import datetime as dt
import os
import random
import subprocess
import sys
import urllib.request

from PIL import Image, ImageFilter, ImageEnhance

out = sys.argv[1]
os.makedirs(out, exist_ok=True)
random.seed(7)

landscapes = [10, 11, 15, 16, 17, 28, 29, 43, 47, 54, 57, 110, 128, 141, 152, 167, 184, 191,
              200, 215, 235, 241, 248, 253, 274, 287, 299, 315, 326, 357]
people = [64, 91, 338, 1005, 1011, 1027]
start = dt.datetime(2026, 5, 1, 8, 0, 0)


def fetch(pid, w, h):
    path = os.path.join(out, f"src_{pid}_{w}x{h}.jpg")
    if not os.path.exists(path):
        url = f"https://picsum.photos/id/{pid}/{w}/{h}"
        req = urllib.request.Request(url, headers={"User-Agent": "tripreel-ci"})
        with urllib.request.urlopen(req, timeout=60) as r, open(path, "wb") as f:
            f.write(r.read())
    return path


def save(img, name, when):
    exif = Image.Exif()
    stamp = when.strftime("%Y:%m:%d %H:%M:%S")
    exif[0x0132] = stamp            # DateTime
    ifd = exif.get_ifd(0x8769)
    ifd[0x9003] = stamp             # DateTimeOriginal
    ifd[0x9004] = stamp             # DateTimeDigitized
    img.convert("RGB").save(os.path.join(out, name), "JPEG", quality=92, exif=exif)


photos = []
ids = landscapes + people
for n, pid in enumerate(ids):
    portrait = pid in people or n % 3 == 0
    w, h = (1200, 1600) if portrait else (1600, 1200)
    try:
        src = fetch(pid, w, h)
    except Exception as e:  # keep going if one image is missing
        print("skip", pid, e)
        continue
    day = n % 3
    when = start + dt.timedelta(days=day, hours=random.randint(0, 9), minutes=random.randint(0, 59))
    img = Image.open(src)
    save(img, f"p{n:02d}.jpg", when)
    photos.append((src, when))

# Bad shots the app should leave out.
if len(photos) > 6:
    src, when = photos[2]
    save(Image.open(src).filter(ImageFilter.GaussianBlur(9)), "bad_blur1.jpg", when + dt.timedelta(minutes=2))
    src, when = photos[5]
    save(Image.open(src).filter(ImageFilter.GaussianBlur(12)), "bad_blur2.jpg", when + dt.timedelta(minutes=3))
    src, when = photos[3]
    save(ImageEnhance.Brightness(Image.open(src)).enhance(0.05), "bad_dark.jpg", when + dt.timedelta(minutes=4))
    src, when = photos[4]
    im = Image.open(src)
    save(im.crop((20, 20, im.width - 20, im.height - 20)), "dup_1.jpg", when + dt.timedelta(seconds=20))
    src, when = photos[7]
    im = Image.open(src)
    save(ImageEnhance.Brightness(im).enhance(1.05), "dup_2.jpg", when + dt.timedelta(seconds=40))


def video(src, name, when, size, motion, seconds, fps=30):
    w, h = size
    if motion == "zoom":
        vf = (f"scale=-2:{h * 2},crop={w * 2}:{h * 2},"
              f"zoompan=z='min(1.0+0.0015*on,1.4)':x='iw/2-(iw/zoom/2)':y='ih/2-(ih/zoom/2)':d={seconds * fps}:s={w}x{h}:fps={fps}")
    else:
        vf = f"scale={int(w * 1.5)}:-2,crop={w}:{h}:x='(iw-{w})*t/{seconds}':y='(ih-{h})/2'"
    stamp = when.strftime("%Y-%m-%dT%H:%M:%SZ")
    loop = ["-loop", "1"] if motion == "pan" else []
    cmd = ["ffmpeg", "-y", "-loglevel", "error"] + loop + ["-i", src, "-vf", vf, "-t", str(seconds),
           "-r", str(fps), "-c:v", "libx264", "-pix_fmt", "yuv420p", "-movflags", "use_metadata_tags",
           "-metadata", f"creation_time={stamp}",
           "-metadata", f"com.apple.quicktime.creationdate={stamp}",
           os.path.join(out, name)]
    subprocess.run(cmd, check=True)


picks = [p for p in photos]
if len(picks) >= 8:
    video(picks[0][0], "v0.mp4", picks[0][1] + dt.timedelta(minutes=10), (1080, 1920), "zoom", 6)
    video(picks[6][0], "v1.mp4", picks[6][1] + dt.timedelta(minutes=10), (1080, 1920), "zoom", 5, fps=60)
    video(picks[-1][0], "v2.mp4", picks[-1][1] + dt.timedelta(minutes=10), (1080, 1920), "zoom", 7)
    video(picks[10][0], "v3.mp4", picks[10][1] + dt.timedelta(minutes=10), (1920, 1080), "pan", 6)
    video(picks[-3][0], "v4.mp4", picks[-3][1] + dt.timedelta(minutes=10), (1080, 1920), "zoom", 5)

for f in os.listdir(out):
    if f.startswith("src_"):
        os.remove(os.path.join(out, f))
print("media:", sorted(os.listdir(out)))
