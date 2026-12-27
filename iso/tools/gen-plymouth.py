#!/usr/bin/env python3
"""Thème Plymouth « omint-logo » (module two-step) : pastille qui respire sur fond vert très sombre.
Usage : gen-plymouth.py omint-mark.png DOSSIER_SORTIE"""
import math, sys
from pathlib import Path
from PIL import Image

mark = Image.open(sys.argv[1]).convert("RGBA")
out = Path(sys.argv[2]); out.mkdir(parents=True, exist_ok=True)
SIZE, N = 256, 30
mark.thumbnail((SIZE, SIZE), Image.LANCZOS)
for i in range(N):
    t = i / N
    k = 0.5 - 0.5 * math.cos(2 * math.pi * t)          # 0 -> 1 -> 0
    scale = 0.93 + 0.07 * k
    m = mark.resize((round(mark.width * scale), round(mark.height * scale)), Image.LANCZOS)
    a = m.getchannel("A").point(lambda v: round(v * (0.55 + 0.45 * k)))
    m.putalpha(a)
    frame = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    frame.alpha_composite(m, ((SIZE - m.width) // 2, (SIZE - m.height) // 2))
    frame.save(out / f"throbber-{i + 1:04d}.png")
(out / "omint-logo.plymouth").write_text("""[Plymouth Theme]
Name=Omint Logo
Description=Logo Omint anime au demarrage.
ModuleName=two-step

[two-step]
Font=Cantarell 12
TitleFont=Cantarell Light 30
ImageDir=/usr/share/plymouth/themes/omint-logo
DialogHorizontalAlignment=.5
DialogVerticalAlignment=.65
TitleHorizontalAlignment=.5
TitleVerticalAlignment=.382
HorizontalAlignment=.5
VerticalAlignment=.5
WatermarkHorizontalAlignment=.5
WatermarkVerticalAlignment=.5
Transition=none
TransitionDuration=0.0
BackgroundStartColor=0x0f2118
BackgroundEndColor=0x050b08
ProgressBarBackgroundColor=0x1f3d2c
ProgressBarForegroundColor=0x2fe27f
MessageBelowAnimation=true

[boot-up]
UseEndAnimation=false

[shutdown]
UseEndAnimation=false

[reboot]
UseEndAnimation=false

[updates]
SuppressMessages=true
ProgressBarShowPercentComplete=true
UseProgressBar=true
Title=Installing Updates...
SubTitle=Do not turn off your computer

[system-upgrade]
SuppressMessages=true
ProgressBarShowPercentComplete=true
UseProgressBar=true
Title=Upgrading System...
SubTitle=Do not turn off your computer

[firmware-upgrade]
SuppressMessages=true
ProgressBarShowPercentComplete=true
UseProgressBar=true
Title=Upgrading Firmware...
SubTitle=Do not turn off your computer
""")
