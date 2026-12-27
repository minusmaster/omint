#!/usr/bin/env python3
"""Variantes du logo à partir de logo-omint-trans.png (déjà détouré) : texte sombre, texte clair, pastille seule.
Usage : logo-variants.py logo-omint-trans.png DOSSIER"""
import sys
import numpy as np
from PIL import Image

src, out = sys.argv[1], sys.argv[2]
im = np.asarray(Image.open(src).convert("RGBA")).copy()
TEXT_Y = 670                      # la pastille finit à y=647, le texte commence à y=685
Image.fromarray(im).save(f"{out}/omint-logo.png")
light = im.copy()
light[TEXT_Y:, :, :3] = (238, 240, 245)
Image.fromarray(light).save(f"{out}/omint-logo-light.png")
mark = im.copy()
mark[TEXT_Y:, :, 3] = 0
mark[..., 3][mark[..., 3] < 24] = 0     # poussières quasi invisibles : elles faussent le cadrage
ys, xs = np.nonzero(mark[..., 3] > 0)
pad = 8
box = (xs.min() - pad, ys.min() - pad, xs.max() + pad + 1, ys.max() + pad + 1)
Image.fromarray(mark).crop(box).save(f"{out}/omint-mark.png")
