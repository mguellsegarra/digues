#!/usr/bin/env python3
"""Render framed App Store slides for iPhone 6.7" (1290x2796) and iPhone Duo (2853x2007)."""
import base64
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
SCRIPT_DIR = Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parents[1]
WORK_DIR = Path(os.environ.get("APPSTORE_SHOTS_DIR", REPO_ROOT / "build/appstore-screenshots"))
LOCALES = json.load(open(SCRIPT_DIR / "locales.json", encoding="utf-8"))


def img_data_uri(path: Path) -> str:
    return "data:image/png;base64," + base64.b64encode(path.read_bytes()).decode("ascii")


def iphone_html(theme, line1, line2, subtitle, img_uri):
    if theme == "light":
        bg, h1_c, em_c, sub_c = "linear-gradient(180deg, #f0ebff 0%, #eae2ff 100%)", "#1d122b", "#7c1fc9", "#433457"
    else:
        bg, h1_c, em_c, sub_c = "linear-gradient(180deg, #cbb3fb 0%, #b799f6 100%)", "#1d122b", "#5a149e", "#2b1b42"
    return f"""<!doctype html><html><head><meta charset="utf-8"><style>
  * {{ box-sizing: border-box; margin: 0; padding: 0; }}
  html, body {{ width: 1290px; height: 2796px; overflow: hidden; background: {bg};
    font-family: -apple-system, BlinkMacSystemFont, "SF Pro Display", "Helvetica Neue", sans-serif; -webkit-font-smoothing: antialiased; }}
  .canvas {{ width: 1290px; height: 2796px; display: flex; flex-direction: column; align-items: center; padding-top: 120px; }}
  .copy {{ width: 1120px; text-align: center; margin-bottom: 72px; }}
  h1 {{ font-size: 138px; line-height: 1.04; font-weight: 800; letter-spacing: -0.03em; color: {h1_c}; }}
  h1 em {{ display: block; font-style: normal; color: {em_c}; }}
  p {{ margin-top: 34px; font-size: 46px; line-height: 1.28; font-weight: 500; letter-spacing: -0.01em; color: {sub_c}; }}
  .phone-wrap {{ flex: 1; display: flex; align-items: flex-start; justify-content: center; }}
  .bezel {{ width: 1004px; height: 2100px; background: #141418; border-radius: 156px; padding: 26px;
    box-shadow: 0 42px 90px rgba(24,10,48,0.28), 0 12px 28px rgba(24,10,48,0.16), inset 0 0 0 4px rgba(255,255,255,0.14); }}
  .screen {{ width: 100%; height: 100%; border-radius: 132px; overflow: hidden; background: #000; position: relative; }}
  .screen img {{ width: 100%; height: 100%; object-fit: cover; object-position: top center; display: block; }}
  .island {{ position: absolute; top: 26px; left: 50%; transform: translateX(-50%); width: 264px; height: 76px; background: #000; border-radius: 40px; z-index: 10; }}
</style></head><body><div class="canvas">
  <div class="copy"><h1>{line1}<em>{line2}</em></h1><p>{subtitle}</p></div>
  <div class="phone-wrap"><div class="bezel"><div class="screen"><div class="island"></div><img src="{img_uri}" alt=""></div></div></div>
</div></body></html>"""


def duo_html(theme, line1, line2, subtitle, img_uri):
    if theme == "light":
        bg, h1_c, em_c, sub_c = "linear-gradient(180deg, #f0ebff 0%, #eae2ff 100%)", "#1d122b", "#7c1fc9", "#433457"
    else:
        bg, h1_c, em_c, sub_c = "linear-gradient(180deg, #cbb3fb 0%, #b799f6 100%)", "#1d122b", "#5a149e", "#2b1b42"
    return f"""<!doctype html><html><head><meta charset="utf-8"><style>
  * {{ box-sizing: border-box; margin: 0; padding: 0; }}
  html, body {{ width: 2853px; height: 2007px; overflow: hidden; background: {bg};
    font-family: -apple-system, BlinkMacSystemFont, "SF Pro Display", "Helvetica Neue", sans-serif; -webkit-font-smoothing: antialiased; }}
  .canvas {{ width: 2853px; height: 2007px; display: flex; flex-direction: column; align-items: center; padding-top: 104px; }}
  .copy {{ width: 2450px; text-align: center; margin-bottom: 72px; }}
  h1 {{ font-size: 148px; line-height: 1.06; font-weight: 800; letter-spacing: -0.03em; color: {h1_c}; }}
  h1 em {{ font-style: normal; color: {em_c}; }}
  p {{ margin-top: 28px; font-size: 56px; line-height: 1.25; font-weight: 500; letter-spacing: -0.01em; color: {sub_c}; }}
  .device-wrap {{ flex: 1; display: flex; align-items: flex-start; justify-content: center; }}
  .bezel {{ width: 2046px; height: 1456px; background: #141418; border-radius: 108px; padding: 32px;
    box-shadow: 0 48px 100px rgba(24,10,48,0.28), 0 14px 32px rgba(24,10,48,0.16), inset 0 0 0 4px rgba(255,255,255,0.14); }}
  .screen {{ width: 100%; height: 100%; border-radius: 78px; overflow: hidden; background: #000; }}
  .screen img {{ width: 100%; height: 100%; object-fit: cover; display: block; }}
</style></head><body><div class="canvas">
  <div class="copy"><h1>{line1} <em>{line2}</em></h1><p>{subtitle}</p></div>
  <div class="device-wrap"><div class="bezel"><div class="screen"><img src="{img_uri}" alt=""></div></div></div>
</div></body></html>"""


def render_one(html_str: str, width: int, height: int, out_png: Path):
    out_png.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as td:
        html_path = Path(td) / "slide.html"
        profile_dir = Path(td) / "profile"
        html_path.write_text(html_str, encoding="utf-8")
        cmd = [
            CHROME, "--headless=new", f"--user-data-dir={profile_dir}",
            f"--window-size={width},{height}", "--force-device-scale-factor=1",
            "--hide-scrollbars", f"--screenshot={out_png}", f"file://{html_path}",
        ]
        for attempt in range(3):
            try:
                subprocess.run(cmd, check=True, timeout=25, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                return
            except (subprocess.TimeoutExpired, subprocess.CalledProcessError):
                if attempt == 2:
                    raise


def render_device(device: str, locales: list[str]):
    for locale in locales:
        raw_dir = WORK_DIR / "raw" / device / locale
        out_dir = WORK_DIR / "rendered" / device / locale
        for idx, (fname, theme, l1, l2, sub) in enumerate(LOCALES[locale]["slides"], 1):
            raw_path = raw_dir / fname
            if not raw_path.exists():
                print(f"SKIP missing {raw_path}")
                continue
            uri = img_data_uri(raw_path)
            if device == "iphone":
                html, w, h, out_name = iphone_html(theme, l1, l2, sub, uri), 1290, 2796, f"digues-{locale}-{idx:02d}.png"
            else:
                html, w, h, out_name = duo_html(theme, l1, l2, sub, uri), 2853, 2007, f"duo-{locale}-{idx:02d}.png"
            out_png = out_dir / out_name
            render_one(html, w, h, out_png)
            print(f"OK {out_png}", flush=True)


if __name__ == "__main__":
    if len(sys.argv) < 2 or sys.argv[1] not in ("iphone", "duo"):
        raise SystemExit("Usage: render_slides.py <iphone|duo> [locale ...]")
    render_device(sys.argv[1], sys.argv[2:] or list(LOCALES.keys()))
