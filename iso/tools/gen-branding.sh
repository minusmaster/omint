#!/bin/bash
# Régénère les images de marque Omint à partir de logo-omint-trans.png (déjà détouré) :
# logos, installateur, menus de démarrage, thème, fond d'écran (pastille seule) et animation Plymouth.
set -euo pipefail
R=$(cd "$(dirname "$0")/../.." && pwd); B=$R/iso/branding; T=$B/theme-omint
python3 -I "$R/iso/tools/logo-variants.py" "$R/logo-omint-trans.png" "$B"
L=$B/omint-logo-light.png; M=$B/omint-mark.png
convert "$B/omint-logo.png" -resize 256x256 "$B/omint-logo-256.png"
convert "$L" -resize 1024x1024 "$B/omint-logo-light-1024.png"
convert "$L" -resize 256x256 "$B/omint-logo-light-256.png"
convert -size 448x305 radial-gradient:'#14392c-#08100d' \( "$L" -resize 290x290 \) -gravity center -composite "$B/slide-welcome.png"
convert -size 640x480 radial-gradient:'#14392c-#08100d' \( "$L" -resize 400x400 \) -gravity center -composite "$B/splash.png"
mkdir -p "$T/backgrounds"
# Fonds d'écran : pastille seule, sans texte.
convert -size 2560x1440 radial-gradient:'#2f7a4c-#0e2217' \( -size 1400x1400 radial-gradient:'#aedbbd-none' -channel A -evaluate multiply 0.35 +channel \) -gravity southeast -geometry +60+0 -composite \( "$M" -resize 760x760 \) -gravity center -geometry +0+0 -composite -quality 92 "$T/backgrounds/0-omint.jpg"
convert -size 2560x1440 radial-gradient:'#17402f-#06100b' \( "$M" -resize 760x760 \) -gravity center -geometry +0+0 -composite -quality 92 "$T/backgrounds/1-omint-sombre.jpg"
convert "$T/backgrounds/0-omint.jpg" -resize 1280x720 -quality 88 "$T/preview.png"
cp "$T/preview.png" "$T/preview-unlock.png"
rm -rf "$B/plymouth-omint-logo"
python3 -I "$R/iso/tools/gen-plymouth.py" "$M" "$B/plymouth-omint-logo"
