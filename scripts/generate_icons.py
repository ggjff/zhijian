#!/usr/bin/env python3
"""生成知简 App 图标三变体（默认 / 深色 / 染色），1024x1024。

设计：知乎旧版官方图标的单字「知」。
- 浅色：白底 + 知乎蓝字
- 深色：黑底 + 知乎蓝字
- 染色：黑底 + 灰阶字
图标已改为行书「知」设计稿并入库；CI 运行本脚本时若 PNG 已存在则跳过，不覆盖。
"""
import glob
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

S = 1024
OUT = Path(__file__).resolve().parent.parent / \
    "Resources/Assets.xcassets/AppIcon.appiconset"
ZHIHU_BLUE = (0, 102, 255)

# 设计稿图标已入库，存在则不重新生成，避免覆盖
if all((OUT / n).exists() for n in
       ("icon-1024.png", "icon-1024-dark.png", "icon-1024-tinted.png")):
    print("icons already present, skip generation")
    raise SystemExit(0)

# macOS runner 上的 CJK 字体候选（PingFang 优先），逐个尝试
FONT_CANDIDATES = [
    "/System/Library/Fonts/PingFang.ttc",
    "/System/Library/Fonts/STHeiti Medium.ttc",
    "/System/Library/Fonts/STHeiti Light.ttc",
    "/System/Library/Fonts/Hiragino Sans GB.ttc",
    "/Library/Fonts/Arial Unicode.ttf",
    "/System/Library/Fonts/Supplemental/Arial Unicode.ttf",
    "/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc",
    "/usr/share/fonts/truetype/noto/NotoSansCJK-Bold.ttc",
]


def load_font(size):
    paths = list(FONT_CANDIDATES)
    for pattern in ("/System/Library/Fonts/*PingFang*",
                    "/System/Library/Fonts/*Heiti*",
                    "/System/Library/Fonts/Supplemental/*",
                    "/usr/share/fonts/**/*CJK*"):
        paths.extend(sorted(glob.glob(pattern, recursive=True)))
    for path in paths:
        try:
            # PingFang.ttc 里 index 0 是 Regular，粗体靠描边加粗
            return ImageFont.truetype(path, size)
        except Exception:
            continue
    raise RuntimeError("no CJK font found on this runner")


def make(bg, fg):
    img = Image.new("RGB", (S, S), bg)
    d = ImageDraw.Draw(img)
    font = load_font(int(S * 0.68))
    # 用 textbbox 精确居中，stroke_width 模拟粗体
    bbox = d.textbbox((0, 0), "知", font=font, stroke_width=10)
    w = bbox[2] - bbox[0]
    h = bbox[3] - bbox[1]
    x = (S - w) / 2 - bbox[0]
    y = (S - h) / 2 - bbox[1]
    d.text((x, y), "知", font=font, fill=fg,
           stroke_width=10, stroke_fill=fg)
    return img


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    make((255, 255, 255), ZHIHU_BLUE).save(OUT / "icon-1024.png")
    make((0, 0, 0), ZHIHU_BLUE).save(OUT / "icon-1024-dark.png")
    make((0, 0, 0), (220, 220, 220)).save(OUT / "icon-1024-tinted.png")
    print("icons generated in", OUT)


if __name__ == "__main__":
    main()

# retrigger: run 54 both matrix jobs cancelled while queued (no runner assigned)
# retrigger: run 55 both matrix jobs cancelled while queued (no runner assigned)
# retrigger: run 56 both matrix jobs cancelled while queued (no runner assigned)
# retrigger: run 57 both matrix jobs cancelled while queued (no runner assigned)
# rerun: run 58 dual-pool queued, no runner acquired (2026-12-16 01:32 CST)
# retrigger: run 59 both matrix jobs cancelled while queued (no runner assigned)
# retrigger: run 60 both matrix jobs cancelled while queued (no runner assigned)
# retrigger: run 61 dual-pool runner not acquired, rerun

# retrigger: run 62 双池排队取消，未分配 runner

# retrigger: run 63 双池排队取消，未分配 runner
# retrigger build (run 64 dual-pool runner not acquired, cancelled)
# retrigger: run 65 dual-pool runner not acquired (2026-12-16)
