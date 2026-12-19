#!/usr/bin/env python3
"""Compare the compiled Kotlin rasterizer with the original native loop from a local checkout."""

import argparse
from hashlib import sha256
import os
from pathlib import Path
import subprocess as sp
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[1]
UPSTREAM_SHA = "398cf6abbd88f2f451f18ef1acc1b39b16b95391aba7b12ff29ae3493b533091"
COLORS = ((0xDBDDBB, 0x6BA587, 0xD5D88D, 0x88B884),
          (0x542B4E, 0x2B1929, 0x3E213A, 0x241522),
          (0x954A86, 0x7A5EEF, 0xD67CFF, 0xF38B58),
          (0x4498B4, 0x8B56B3, 0xED6F57), (0xA9309A, 0xD860C4))

def original(source, folder):
    raw = source.read_bytes()
    if sha256(raw).hexdigest() != UPSTREAM_SHA:
        raise ValueError(f"Unexpected reference revision for {source}")
    code = raw.decode()
    gather = code[code.index("std::vector<std::pair<float, float>> gatherPositions"):code.index("JNIEXPORT", code.index("gatherPositions"))]
    loop = code[code.index("    std::vector<std::pair<float, float>> positions{"):code.index("    env->ReleaseIntArrayElements(colors", code.index("gatherPositions"))]
    loop = loop.replace("auto colorsArray = (uint8_t *) env->GetIntArrayElements(colors, nullptr);", "auto colorsArray = (uint8_t *) colors;")
    cpp = folder / "reference.cpp"
    cpp.write_text("""
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <vector>
""" + gather + """
void render(int32_t *colors, int phase, float progress) {
    constexpr int width = 60, height = 80, stride = width * 4;
    uint8_t pixels[height * stride] = {};
""" + loop + """
    fwrite(pixels, 1, sizeof(pixels), stdout);
}
int main() {
    int32_t colors[4];
    while (fread(colors, sizeof(colors), 1, stdin)) {
        for (int phase = 0; phase < 8; ++phase)
            for (int step = 0; step <= 3; ++step) render(colors, phase, step / 3.f);
    }
}
""")
    binary = folder / "reference"
    sp.run(["clang++", "-std=c++17", "-O2", "-ffp-contract=off", cpp, "-o", binary], check=True)
    data = b""
    for colors in COLORS:
        stops = list(colors) if len(colors) > 2 else [colors[0], colors[0], colors[-1], colors[-1]]
        data += b"".join((color | 0xFF000000).to_bytes(4, "little") for color in stops)
        data += bytes((4 - len(stops)) * 4)
    return sp.check_output([binary], input=data)


def port(folder):
    java = folder / "ReadMesh.java"
    java.write_text("""
import dev.ondori.digues.domain.WallpaperMesh;
import java.io.*;
import java.util.*;

class ReadMesh {
    public static void main(String[] args) throws Exception {
        var out = new DataOutputStream(new BufferedOutputStream(System.out));
        for (var palette : args) {
            var colors = Arrays.stream(palette.split(",")).map(s -> 0xFF000000 | Integer.parseInt(s)).toList();
            for (int phase = 0; phase < 8; ++phase)
                for (int step = 0; step <= 3; ++step)
                    for (int p : WallpaperMesh.INSTANCE.render(colors, phase, step / 3f)) {
                        out.writeByte(p >> 16);
                        out.writeByte(p >> 8);
                        out.writeByte(p);
                        out.writeByte(p >> 24);
                    }
        }
        out.flush();
    }
}
""")
    gradle = Path(os.environ.get("GRADLE_USER_HOME", Path.home() / ".gradle"))
    stdlib = next((gradle / "caches/modules-2/files-2.1/org.jetbrains.kotlin/kotlin-stdlib").glob("2.2.21/*/kotlin-stdlib-2.2.21.jar"))
    classes = ROOT / "app/build/tmp/kotlin-classes/debug"
    return sp.check_output(["java", "--class-path", os.pathsep.join(map(str, (classes, stdlib))), java,
                            *(",".join(map(str, colors)) for colors in COLORS)])


def compare():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("checkout", type=Path)
    args = parser.parse_args()
    with TemporaryDirectory() as working:
        reference = original(args.checkout / "TMessagesProj/jni/image.cpp", Path(working))
        kotlin = port(Path(working))
    count = 8 * 4 * len(COLORS)
    if len(reference) != len(kotlin) or len(kotlin) != count * 60 * 80 * 4:
        raise SystemExit("Unexpected output size")
    different = sum(a != b for a, b in zip(reference, kotlin))
    peak = max(abs(a - b) for a, b in zip(reference, kotlin))
    print(f"{count} frames, {len(kotlin) // 4} RGBA pixels, {different} channel differences, largest error {peak}/255")
    if peak > 1:
        raise SystemExit("Raster mismatch beyond floating point rounding")


if __name__ == "__main__":
    compare()
