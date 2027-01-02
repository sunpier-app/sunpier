"""Run simulated versions of all three cameras, for the app's tests and screenshots.

They reuse the strict fakes behind the laptop tests, with generated pictures as photos.
Needs Pillow. Ports: X30 55740-55742, D5300 15740, 1 V3 15741, GX8 8054.
Port 15742 is a D5300 that hangs up twice during downloads.
"""

import io
import math
import os
import random
import re
import struct
import sys
import threading
from http.server import ThreadingHTTPServer
from pathlib import Path
from xml.sax.saxutils import escape

from PIL import Image, ImageDraw, ImageFilter, ImageOps
from PIL.TiffImagePlugin import IFDRational

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "camera-tests"))
import test_d5300_test  # noqa: E402
import test_gx8_test  # noqa: E402
import test_x30_test  # noqa: E402

PALETTES = [
    ((250, 190, 130), (120, 90, 150), (45, 40, 80)),
    ((190, 225, 245), (90, 150, 170), (25, 70, 75)),
    ((255, 220, 160), (215, 120, 80), (90, 45, 45)),
    ((60, 75, 130), (35, 45, 90), (12, 16, 40)),
    ((225, 235, 225), (130, 165, 130), (40, 75, 55)),
    ((245, 205, 215), (180, 120, 150), (80, 50, 90)),
]


def orientation(seed):
    """Some photos are taken with the camera on its side."""
    return 8 if seed % 5 == 4 else 1


# Real photos in place of the drawings, for screenshots: a folder with JPEGs.
PHOTOS = sorted(Path(os.environ["PHOTOS"]).glob("*.[jJ][pP][gG]")) if os.environ.get("PHOTOS") else []


def real(seed, size):
    """One of the real photos. When they run out, a closer part of each, so that none looks repeated."""
    image = ImageOps.exif_transpose(Image.open(PHOTOS[seed % len(PHOTOS)])).convert("RGB")
    part = 1 / (1 + 0.6 * (seed // len(PHOTOS)))
    side = (0.2, 0.8, 0.5)[seed // len(PHOTOS) % 3]
    shape = (size[1], size[0]) if orientation(seed) == 8 else size
    image = image.crop([int(length * at) for at, length in zip(
        (side * (1 - part), side * (1 - part), side * (1 - part) + part, side * (1 - part) + part), image.size * 2)])
    image = ImageOps.fit(image, shape)
    return image.rotate(90, expand=True) if orientation(seed) == 8 else image


def picture(seed, size=(1800, 1200)):
    """A made-up landscape: a sky, a sun and some hills."""
    if PHOTOS:
        out = io.BytesIO()
        real(seed, size).save(out, "JPEG", quality=90)
        return out.getvalue()
    rand = random.Random(seed)
    sky, middle, front = PALETTES[seed % len(PALETTES)]
    width, height = 900, 600
    image = Image.new("RGB", (width, height))
    draw = ImageDraw.Draw(image)
    for y in range(height):
        draw.line((0, y, width, y), tuple(int(s + (255 - s) * y / height * 0.6) for s in sky))
    x, y, r = rand.randint(150, 750), rand.randint(100, 260), rand.randint(28, 60)
    draw.ellipse((x - r, y - r, x + r, y + r), (255, 246, 220))
    image = image.filter(ImageFilter.GaussianBlur(3))
    draw = ImageDraw.Draw(image)
    for layer in range(5):
        mix = layer / 4
        colour = tuple(int(m + (f - m) * mix) for m, f in zip(middle, front))
        waves = [(rand.uniform(0.003, 0.02), rand.uniform(0, 6), rand.uniform(8, 38)) for _ in range(3)]
        top = 300 + layer * 60
        ridge = [(x, top + sum(a * math.sin(f * x + p) for f, p, a in waves)) for x in range(0, width + 1, 4)]
        draw.polygon([*ridge, (width, height), (0, height)], colour)
    if orientation(seed) == 8:
        # Stored on its side, like a real camera does.
        image = image.crop((250, 0, 650, 600)).rotate(-90, expand=True)
    out = io.BytesIO()
    image.resize(size).save(out, "JPEG", quality=88)
    return out.getvalue()


# Nikon only names the lens in its own part of the file: 18-140 mm f/3.5-5.6.
NIKON_NOTES = b"Nikon\0\x02\x11\0\0II*\0" + struct.pack(
    "<IHHHIII8I", 8, 1, 0x84, 5, 4, 26, 0, 180, 10, 1400, 10, 35, 10, 56, 10
)


# Film simulation Astia and dynamic range 200, in Fujifilm's own part of the file.
FUJIFILM_NOTES = b"FUJIFILM\x0c\0\0\0" + struct.pack("<HHHIHHHHIHHI", 2, 0x1401, 3, 1, 0x120, 0, 0x140B, 3, 1, 200, 0, 0)


def exif(seed, make, model, held=None):
    """How the photo was taken, as cameras write it at the start of a file."""
    tags = Image.Exif()
    tags.endian = "<"
    tags[0x10F], tags[0x110], tags[0x112] = make, model, held or orientation(seed)
    photo = tags.get_ifd(0x8769)
    photo[0x829A] = IFDRational(1, [60, 125, 250, 500][seed % 4])
    photo[0x829D] = IFDRational([28, 40, 56, 80][seed % 4], 10)
    photo[0x8827] = [200, 400, 800, 1600][seed % 4]
    photo[0x9204] = IFDRational([0, 0, -2, 3][seed % 4], 3)
    photo[0x920A] = IFDRational([71, 180, 500, 350][seed % 4], 10)
    if "NIKON" in make:
        photo[0x927C] = NIKON_NOTES
    if model == "NIKON 1 V3":
        photo[0xA434] = "1 NIKKOR 18.5mm f/1.8"
    if make == "FUJIFILM":
        photo[0x927C] = FUJIFILM_NOTES
    photo[0x8822], photo[0x9207], photo[0x9209] = 3, 5, 25 if seed % 4 == 1 else 16
    return tags.tobytes()


def tagged(jpeg, tags):
    return jpeg[:2] + b"\xff\xe1" + struct.pack(">H", len(tags) + 2) + tags + jpeg[2:]


def raw(tags, jpeg, tag):
    """A RAW file with a JPEG inside, where the camera keeps it: 0x14A on Nikons and 0x2E on Panasonics."""
    content = bytearray(tags[6:])
    start = struct.unpack_from("<I", content, 4)[0]
    count = struct.unpack_from("<H", content, start)[0]
    entries = [bytes(content[start + 2 + 12 * i :][:12]) for i in range(count)]
    # Nikons keep it further in than the app reads at first.
    place = 70_000
    if tag == 0x14A:
        extra = struct.pack("<HHII", tag, 4, 1, place)
        inside = struct.pack("<HHHIIHHIIHHII4x", 3, 0x100, 4, 1, 1800, 0x201, 4, 1, place + 100, 0x202, 4, 1, len(jpeg))
    else:
        extra, inside = struct.pack("<HHII", tag, 7, len(jpeg), place + 100), b""
    content += bytes(len(content) % 2)
    struct.pack_into("<I", content, 4, len(content))
    content += struct.pack("<H", count + 1) + b"".join(sorted([*entries, extra], key=lambda entry: entry[:2][::-1])) + bytes(4)
    content += bytes(place - len(content)) + inside
    return bytes(content) + bytes(place + 100 - len(content)) + jpeg + b"r" * 1_000_000


FULL = [picture(seed) for seed in range(24)]
SMALL = [picture(seed, (320, 214)) for seed in range(24)]
FUJIFILM, D5300, V3, PANASONIC = (
    [exif(seed, *names) for seed in range(24)]
    for names in (("FUJIFILM", "X30"), ("NIKON CORPORATION", "NIKON D5300"), ("NIKON CORPORATION", "NIKON 1 V3"), ("Panasonic", "DMC-GX8"))
)
# A real three-second clip, so that Photos accepts it, padded to need several requests.
CLIP = (Path(__file__).parent / "clip.mov").read_bytes() + struct.pack(">I4s", 1_500_008, b"free") + bytes(1_500_000)


# Smaller copies that wrongly say they are upright, the hardest case for the app.
MEDIUM = [tagged(picture(seed, (1200, 800)), exif(seed, "FUJIFILM", "X30", held=1)) for seed in range(24)]
VIEW = [tagged(picture(seed, (1440, 960)), exif(seed, "Panasonic", "DMC-GX8", held=1)) for seed in range(24)]


def taken(index):
    """Newest first: a few photos a day, going back in time."""
    return f"202612{28 - index // 7:02}T{18 - index % 7:02}{(index * 17) % 60:02}00"


class X30(test_x30_test.FakeCamera):
    def __init__(self):
        files = [(f"DSCF{2350 - i}.JPG", 0x3801, tagged(FULL[i], FUJIFILM[i]), taken(i)) for i in range(24)]
        files[5] = ("DSCF2345.MOV", 0x300D, CLIP, taken(5))
        self.originals = files
        self.copies = [
            (name, kind, content if name.endswith("MOV") else MEDIUM[i], date)
            for i, (name, kind, content, date) in enumerate(files)
        ]
        # A slow computer can read two packets as one, although the app sent them apart.
        strict = "SLOW_COMPUTER" not in os.environ
        super().__init__(files=files, ports=(55740, 55741, 55742), strict=strict)
        self.properties[0xD226] = 0

    def answer(self, code, params, sent):
        self.files = self.copies if self.properties[0xD226] == 1 else self.originals
        result, data = super().answer(code, params, sent)
        if code == 0x1008 and data:
            data += test_x30_test.text(f"Orientation:{orientation(params[0] - 1)}")
        return result, SMALL[params[0] - 1] if code == 0x100A and self.ready else data


class Nikon(test_d5300_test.FakeCamera):
    def __init__(self, port, newest, tags):
        items, self.pictures = {0x111A0000: test_d5300_test.FOLDER}, {}
        for i in reversed(range(24)):
            number, seed = newest - i, (i * 5 + 2) % 24
            self.pictures |= {0x291A0000 + number: seed, 0x091A0000 + number: seed}
            if i == 4:
                items[0x091A0000 + number] = (0x300D, f"DSC_{number:04}.MOV", CLIP, taken(i))
                continue
            # Every third photo is RAW only, as on the owner's card.
            if i % 3 != 2:
                items[0x291A0000 + number] = (0x3801, f"DSC_{number:04}.JPG", tagged(FULL[seed], tags[seed]), taken(i))
            items[0x091A0000 + number] = (0x3000, f"DSC_{number:04}.NEF", raw(tags[seed], FULL[seed], 0x14A), taken(i))
        super().__init__(items=items, port=port)
        threading.Thread(target=self.keep_serving, daemon=True).start()

    def keep_serving(self):
        """The original fake stops after one connection."""
        while True:
            self.thread.join()
            self.codes, self.closed = [], False
            self.thread = threading.Thread(target=self.serve, daemon=True)
            self.thread.start()

    def look_up(self, code, params):
        result, data = super().look_up(code, params)
        if code in (0x100A, 0x90C4):
            data = SMALL[self.pictures[params[0]]]
        return result, data


class FlakyNikon(Nikon):
    large, drops = 0, 0

    def look_up(self, code, params):
        if code == 0x101B and params[2] > 100_000 and self.drops < 2:
            self.large += 1
            if self.large % 3 == 2:
                self.drops += 1
                print("hung up", flush=True)
                raise ConnectionError
        return super().look_up(code, params)


# Long enough for a screenshot of the app asking to accept on the camera.
PENDING = 6 if "SLOW_COMPUTER" in os.environ else 1


class GX8(test_gx8_test.FakeCamera):
    # Oldest first. The last one has no JPEG, and the camera calls its RAW file .RAW.
    COUNT = 60

    def do_GET(self):
        if match := re.fullmatch(r"/D([TLO])(\d{4})\.JPG", self.path):
            seed = int(match[2]) % 24
            return self.reply({"T": SMALL, "L": VIEW}[match[1]][seed] if match[1] != "O" else tagged(FULL[seed], PANASONIC[seed]))
        if self.path.endswith((".RW2", ".RAW")):
            seed = int(self.path[3:7]) % 24
            return self.reply(b"IIU\0" + raw(PANASONIC[seed], FULL[seed], 0x2E)[4:])
        if self.path.endswith(".MP4"):
            # Like the GX800, with the size only in its own header.
            self.send_response(200)
            self.send_header("X-FILE_SIZE", str(len(CLIP)))
            self.end_headers()
            self.wfile.write(CLIP)
            return
        answered = "accctrl" in self.path and not self.server.pending
        super().do_GET()
        if answered:
            # The next connection has to be accepted again, also when several tests share these cameras.
            self.server.pending = PENDING

    def do_POST(self):
        body = self.rfile.read(int(self.headers["Content-Length"])).decode()
        start, count = (
            int(re.search(rf"<{name}>(\d+)<", body)[1]) for name in ("StartingIndex", "RequestedCount")
        )
        base = f"http://{self.headers['Host']}"
        items, size = "", f' size="{len(CLIP)}"'
        for number in range(self.COUNT)[start : start + min(count, 50)]:
            names = [f"DT{number:04}.JPG", f"DL{number:04}.JPG"]
            if number == self.COUNT - 1:
                names.append(f"DO{number:04}.RAW")
            elif number == self.COUNT - 4:
                # As listed by a GX800. Not checked on the real GX8.
                names = [f"DT{number:04}.JPG", f"DO{number:04}.MP4"]
            elif number == self.COUNT - 5:
                # An AVCHD video on a GX800: a photo that isn't there.
                names = ["DO193986560001.JPG"]
            else:
                names += [f"DO{number:04}.JPG", f"DO{number:04}.RW2"]
            links = "".join(
                f'<res protocolInfo="http-get:*:x:*"{size if name.endswith("MP4") else ""}>{base}/{name}</res>'
                for name in names
            )
            items += f'<item id="{number}">{links}</item>'
        didl = f'<DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/">{items}</DIDL-Lite>'
        self.reply(
            f"<Envelope><Result>{escape(didl)}</Result><TotalMatches>{self.COUNT}</TotalMatches></Envelope>".encode()
        )


# The real one's. The computer needs it first: sudo ifconfig lo0 alias 192.168.54.1
GX8_ADDRESS = "192.168.54.1"


def main():
    X30()
    Nikon(15740, 776, D5300)
    Nikon(15741, 279, V3)
    FlakyNikon(15742, 776, D5300)
    server = ThreadingHTTPServer((GX8_ADDRESS, 8054), GX8)
    server.commands, server.function = [], "remote"
    server.pending = PENDING
    server.has_raw = server.list_raw = server.raw_only = True
    server.truncate = False
    print("ready", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
