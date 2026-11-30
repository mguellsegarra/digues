#!/usr/bin/env python3
"""Regenerates fixtures/ with ffmpeg and macOS `say`."""

import os
import subprocess
import tempfile
from pathlib import Path

OUT = Path(__file__).resolve().parent / "fixtures"
FFMPEG = os.environ.get("FFMPEG", "/opt/homebrew/bin/ffmpeg")


def ffmpeg(*args):
    subprocess.run([FFMPEG, "-hide_banner", "-loglevel", "error", "-y", *map(str, args)], check=True)


def pdf(path, lines):
    text = " ".join(f"({line}) Tj 0 -28 Td" for line in lines)
    stream = f"BT /F1 18 Tf 72 760 Td {text} ET"
    objects = [
        "<< /Type /Catalog /Pages 2 0 R >>",
        "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Contents 4 0 R "
        "/Resources << /Font << /F1 5 0 R >> >> >>",
        f"<< /Length {len(stream)} >>\nstream\n{stream}\nendstream",
        "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
    ]
    data = "%PDF-1.4\n"
    offsets = []
    for number, body in enumerate(objects, 1):
        offsets.append(len(data))
        data += f"{number} 0 obj\n{body}\nendobj\n"
    xref = len(data)
    data += f"xref\n0 {len(objects) + 1}\n0000000000 65535 f \n"
    data += "".join(f"{offset:010d} 00000 n \n" for offset in offsets)
    data += f"trailer\n<< /Size {len(objects) + 1} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n"
    path.write_bytes(data.encode("ascii"))


def main():
    OUT.mkdir(exist_ok=True)
    # A sunset over two hill ridges with a little grain: compresses like a photo.
    ridge1 = "820+90*sin(X/230)+40*sin(X/71)"
    ridge2 = "960+70*sin(X/310+2)+25*sin(X/53)"
    sun = "lt(hypot(X-1130,Y-560),120)"

    def channel(sky, hill1, hill2, sun_value):
        return f"if(gt(Y,{ridge2}),{hill2},if(gt(Y,{ridge1}),{hill1},if({sun},{sun_value},{sky})))"

    geq = "geq=r='{}':g='{}':b='{}'".format(
        channel("40+210*Y/900", 70, 28, 255),
        channel("70+100*Y/900", 62, 34, 220),
        channel("150-40*Y/900", 98, 52, 150),
    )
    ffmpeg("-f", "lavfi", "-i", "color=s=1600x1200", "-vf", f"format=rgb24,{geq},noise=alls=6",
           "-frames:v", 1, "-q:v", 4, OUT / "photo.jpg")
    ffmpeg("-f", "lavfi", "-i", "testsrc2=s=320x240:r=12:d=2",
           "-vf", "split[a][b];[a]palettegen=max_colors=64[p];[b][p]paletteuse", "-loop", 0, OUT / "anim.gif")
    ffmpeg("-f", "lavfi", "-i", "testsrc2=s=640x360:r=30:d=5", "-f", "lavfi", "-i", "sine=f=440:b=4:d=5",
           "-c:v", "libx264", "-pix_fmt", "yuv420p", "-crf", 30, "-c:a", "aac", "-b:a", "64k",
           "-shortest", "-movflags", "+faststart", OUT / "video.mp4")
    ffmpeg("-f", "lavfi", "-i", "aevalsrc=0.3*sin(2*PI*t*(330+110*floor(mod(t*2\\,4)))):d=8",
           "-c:a", "libmp3lame", "-b:a", "96k", "-metadata", "title=Test Tune",
           "-metadata", "artist=Test Peer", OUT / "audio.mp3")
    with tempfile.TemporaryDirectory() as tmp:
        speech = Path(tmp) / "speech.aiff"
        subprocess.run(["say", "-o", speech, "This is a test voice message from the test peer. "
                        "One, two, three, four, five. Over and out."], check=True)
        # AAC in m4a, like Delta Chat iOS records: AVFoundation plays it natively.
        ffmpeg("-i", speech, "-ac", 1, "-ar", 44100, "-c:a", "aac", "-b:a", "48k", OUT / "voice.m4a")
    pdf(OUT / "document.pdf", ["Digues test document", "Sent by the test peer."])

    files = sorted(OUT.iterdir())
    for f in files:
        print(f"{f.stat().st_size:>9} {f.name}")
    total = sum(f.stat().st_size for f in files)
    assert all(f.stat().st_size for f in files) and total < 3_000_000, f"bad fixtures, total {total}"


if __name__ == "__main__":
    main()
