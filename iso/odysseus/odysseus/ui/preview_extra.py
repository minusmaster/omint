"""Aperçus supplémentaires du panneau (préparés hors du fil principal) : contenu des archives, tableaux CSV,
Markdown, coloration du code (Pygments), polices, maillages 3D (STL, OBJ), dessins DXF, miniatures FreeCAD et 3MF.
Tout est rendu en local, sans composant externe (Cairo, Pillow, Pygments, déjà là)."""

from __future__ import annotations

import csv
import io
import math
import os
import re
import struct
import zipfile

from gi.repository import Gdk, GdkPixbuf, GLib, Gtk, Pango

from ..backend.engine import human_size
from ..i18n import tr

ARCHIVE_LINES = 300
TABLE_ROWS = 100
TABLE_COLS = 12
MESH_DRAW = 20000
MESH_LOAD = 400000
FILE_CAP = 60 * 1024 * 1024
FONT_EXTS = {".ttf", ".otf", ".ttc", ".otc"}
THUMB_ZIPS = {".fcstd": "thumbnails/Thumbnail.png", ".3mf": "Metadata/thumbnail.png"}


def _texture_from_surface(surf) -> Gdk.Texture:
    surf.flush()
    return Gdk.MemoryTexture.new(surf.get_width(), surf.get_height(), Gdk.MemoryFormat.B8G8R8A8_PREMULTIPLIED,
                                 GLib.Bytes.new(bytes(surf.get_data())), surf.get_stride())


# --- archives -----------------------------------------------------------------------------------------------

def _archive(out: dict, path: str):
    from ..backend import archive, formats
    if not formats.is_archive(path):
        return
    lst = archive.list_archive(path)
    ents = [e for e in lst.entries if not e.implicit]
    files = [e for e in ents if not e.is_dir]
    lines = [(e.path + "/") if e.is_dir else (e.path + ("   " + human_size(e.size) if e.size is not None else ""))
             for e in ents[:ARCHIVE_LINES]]
    if len(ents) > ARCHIVE_LINES:
        lines.append("…")
    out["text"] = "\n".join(lines)
    out["rows"].append((tr("Fichiers"), str(len(files))))
    total = sum(e.size or 0 for e in files)
    if total:
        out["rows"].append((tr("Taille des fichiers"), human_size(total)))


# --- polices ------------------------------------------------------------------------------------------------

def _font(out: dict, path: str):
    from PIL import Image, ImageDraw, ImageFont
    f = ImageFont.truetype(path, 40)
    try:
        fam, style = f.getname()
        out["rows"].append((tr("Police"), f"{fam} {style}".strip()))
    except Exception:  # noqa: BLE001
        pass
    img = Image.new("RGB", (640, 330), "white")
    d = ImageDraw.Draw(img)
    y = 8
    for size, txt in ((40, "Aa Bb Cc Dd Ee 0123456789"), (26, "The quick brown fox jumps over the lazy dog"),
                      (20, "Portez ce vieux whisky au juge blond qui fume"),
                      (14, "ABCDEFGHIJKLMNOPQRSTUVWXYZ abcdefghijklmnopqrstuvwxyz")):
        d.text((12, y), txt, font=f.font_variant(size=size), fill="black")
        y += size + 22
    pb = GdkPixbuf.Pixbuf.new_from_bytes(GLib.Bytes.new(img.tobytes()), GdkPixbuf.Colorspace.RGB, False, 8,
                                         img.width, img.height, img.width * 3)
    out["texture"] = Gdk.Texture.new_for_pixbuf(pb)


# --- maillages 3D ---------------------------------------------------------------------------------------------

def _stl(path: str) -> list:
    if os.path.getsize(path) > FILE_CAP:
        raise ValueError(tr("Fichier trop gros pour l'aperçu"))
    with open(path, "rb") as fh:
        data = fh.read()
    n = struct.unpack("<I", data[80:84])[0] if len(data) >= 84 else -1
    if n >= 0 and 84 + 50 * n == len(data):
        step = max(1, n // MESH_LOAD)
        return [rec[3:12] for i, rec in enumerate(struct.iter_unpack("<12fH", data[84:])) if i % step == 0]
    pts = [tuple(float(c) for c in v) for v in re.findall(rb"vertex\s+(\S+)\s+(\S+)\s+(\S+)", data)]
    return [pts[i] + pts[i + 1] + pts[i + 2] for i in range(0, len(pts) - 2, 3)][:MESH_LOAD]


def _obj(path: str) -> list:
    if os.path.getsize(path) > FILE_CAP:
        raise ValueError(tr("Fichier trop gros pour l'aperçu"))
    verts, tris = [], []
    with open(path, encoding="utf-8", errors="replace") as fh:
        for line in fh:
            if line.startswith("v "):
                verts.append(tuple(float(c) for c in line.split()[1:4]))
            elif line.startswith("f "):
                idx = []
                for tok in line.split()[1:]:
                    i = int(tok.split("/")[0])
                    idx.append(i - 1 if i > 0 else len(verts) + i)
                for k in range(1, len(idx) - 1):
                    tris.append(verts[idx[0]] + verts[idx[k]] + verts[idx[k + 1]])
                if len(tris) >= MESH_LOAD:
                    break
    return tris


def _draw_mesh(ctx, w: int, h: int, tris: list, lo, hi, yaw: float, pit: float, zoom: float = 1.0, step: int = 1):
    """Dessine le maillage (peintre : triangles du fond vers l'avant, ombrage plat) ; échelle fixe selon la
    sphère englobante, pour que le modèle ne saute pas quand on le tourne."""
    import cairo
    c = [(lo[i] + hi[i]) / 2 for i in range(3)]
    rad = math.sqrt(sum((hi[i] - lo[i]) ** 2 for i in range(3))) / 2 or 1.0
    s = zoom * (min(w, h) / 2 - 14) / rad
    cyw, syw, cp, sp = math.cos(yaw), math.sin(yaw), math.cos(pit), math.sin(pit)

    def rot(x, y, z):   # z vers le haut ; tourné autour de z
        x, y, z = x - c[0], y - c[1], z - c[2]
        return (x * cyw - y * syw, x * syw + y * cyw, z)

    items = []
    for t in tris[::step]:
        a, b, d = rot(*t[0:3]), rot(*t[3:6]), rot(*t[6:9])
        u = (b[0] - a[0], b[1] - a[1], b[2] - a[2])
        v = (d[0] - a[0], d[1] - a[1], d[2] - a[2])
        n = (u[1] * v[2] - u[2] * v[1], u[2] * v[0] - u[0] * v[2], u[0] * v[1] - u[1] * v[0])
        ln = math.sqrt(n[0] ** 2 + n[1] ** 2 + n[2] ** 2) or 1.0
        shade = abs((-n[1] * cp + n[2] * sp) / ln)   # n . direction de l'observateur (0, -cp, sp)
        items.append((sum(-p[1] * cp + p[2] * sp for p in (a, b, d)), shade,
                      [(p[0], p[1] * sp + p[2] * cp) for p in (a, b, d)]))
    items.sort(key=lambda it: it[0])
    ox, oy = w / 2, h / 2
    ctx.set_line_width(0.6)
    ctx.set_line_join(cairo.LINE_JOIN_ROUND)
    for _, shade, pts in items:
        k = 0.28 + 0.72 * shade
        ctx.set_source_rgb(0.36 * k + 0.05, 0.62 * k + 0.05, 0.92 * k + 0.03)
        ctx.move_to(ox + s * pts[0][0], oy - s * pts[0][1])
        ctx.line_to(ox + s * pts[1][0], oy - s * pts[1][1])
        ctx.line_to(ox + s * pts[2][0], oy - s * pts[2][1])
        ctx.close_path()
        ctx.fill_preserve()
        ctx.stroke()


class MeshView(Gtk.DrawingArea):
    """Maillage 3D que l'on tourne à la souris (glisser) et que l'on zoome (molette) ; allégé pendant le geste."""

    def __init__(self, tris: list, box):
        super().__init__(hexpand=True, height_request=340, css_classes=["card"], cursor=Gdk.Cursor.new_from_name("grab"),
                         tooltip_text=tr("Glisser pour tourner, molette pour zoomer"))
        self.tris, self.lo, self.hi = tris, box[0], box[1]
        self.yaw, self.pit, self.zoom, self.moving = math.radians(35), math.radians(28), 1.0, False
        self.set_draw_func(self._draw)
        drag = Gtk.GestureDrag()
        drag.connect("drag-begin", lambda g, x, y: setattr(self, "_start", (self.yaw, self.pit)) or setattr(self, "moving", True))
        drag.connect("drag-update", self._drag)
        drag.connect("drag-end", lambda g, dx, dy: (setattr(self, "moving", False), self.queue_draw()))
        self.add_controller(drag)
        scroll = Gtk.EventControllerScroll(flags=Gtk.EventControllerScrollFlags.VERTICAL)
        scroll.connect("scroll", self._scroll)
        self.add_controller(scroll)

    def _drag(self, g, dx, dy):
        y0, p0 = self._start
        self.yaw = y0 - dx * 0.012
        self.pit = max(-1.55, min(1.55, p0 + dy * 0.012))
        self.queue_draw()

    def _scroll(self, ctl, dx, dy):
        self.zoom = max(0.3, min(6.0, self.zoom * (0.9 if dy > 0 else 1.1)))
        self.queue_draw()
        return True

    def _draw(self, area, ctx, w, h):
        step = max(1, len(self.tris) // 3000) if self.moving else 1
        _draw_mesh(ctx, w, h, self.tris, self.lo, self.hi, self.yaw, self.pit, self.zoom, step)


def _mesh(out: dict, path: str, ext: str):
    tris = _stl(path) if ext == ".stl" else _obj(path)
    if not tris:
        return
    lo = tuple(min(t[i] for t in tris for i in (k, k + 3, k + 6)) for k in range(3))
    hi = tuple(max(t[i] for t in tris for i in (k, k + 3, k + 6)) for k in range(3))
    out["mesh"] = tris[::max(1, len(tris) // MESH_DRAW)]
    out["mesh_box"] = (lo, hi)
    out["rows"].append((tr("Triangles"), f"{len(tris):,}".replace(",", " ")))
    out["rows"].append((tr("Dimensions"), " × ".join(f"{hi[i] - lo[i]:.4g}" for i in range(3))))


# --- dessins DXF ----------------------------------------------------------------------------------------------

def _dxf_entities(path: str) -> list:
    if os.path.getsize(path) > FILE_CAP:
        raise ValueError(tr("Fichier trop gros pour l'aperçu"))
    with open(path, encoding="utf-8", errors="replace") as fh:
        lines = fh.read().splitlines()
    pairs = []
    for i in range(0, len(lines) - 1, 2):
        try:
            pairs.append((int(lines[i].strip()), lines[i + 1].strip()))
        except ValueError:
            return []   # DXF binaire ou fichier abîmé
    ents, cur, inside = [], None, False
    for i, (code, val) in enumerate(pairs):
        if code == 0:
            if cur is not None:
                ents.append(cur)
                cur = None
            if val == "SECTION" and i + 1 < len(pairs) and pairs[i + 1] == (2, "ENTITIES"):
                inside = True
            elif val == "ENDSEC":
                inside = False
            elif inside:
                cur = (val, [])
        elif cur is not None:
            cur[1].append((code, val))
    return ents


def _f(vals, code, default=0.0):
    for c, v in vals:
        if c == code:
            try:
                return float(v)
            except ValueError:
                return default
    return default


def _dxf_shapes(ents: list) -> list:
    shapes, poly = [], None
    for kind, vals in ents:
        if kind == "LINE":
            shapes.append(("poly", [(_f(vals, 10), _f(vals, 20)), (_f(vals, 11), _f(vals, 21))], False))
        elif kind == "CIRCLE":
            shapes.append(("arc", (_f(vals, 10), _f(vals, 20), _f(vals, 40), 0.0, 360.0)))
        elif kind == "ARC":
            shapes.append(("arc", (_f(vals, 10), _f(vals, 20), _f(vals, 40), _f(vals, 50), _f(vals, 51))))
        elif kind == "LWPOLYLINE":
            xs = [float(v) for c, v in vals if c == 10]
            ys = [float(v) for c, v in vals if c == 20]
            shapes.append(("poly", list(zip(xs, ys)), bool(int(_f(vals, 70)) & 1)))
        elif kind == "POLYLINE":
            poly = [[], bool(int(_f(vals, 70)) & 1)]
        elif kind == "VERTEX" and poly is not None:
            poly[0].append((_f(vals, 10), _f(vals, 20)))
        elif kind == "SEQEND" and poly is not None:
            shapes.append(("poly", poly[0], poly[1]))
            poly = None
    return shapes


def _dxf(out: dict, path: str, w: int = 640, h: int = 480):
    import cairo
    shapes = _dxf_shapes(_dxf_entities(path))
    xs, ys = [], []
    for sh in shapes:
        if sh[0] == "poly":
            xs += [p[0] for p in sh[1]]
            ys += [p[1] for p in sh[1]]
        else:
            x, y, r = sh[1][:3]
            xs += [x - r, x + r]
            ys += [y - r, y + r]
    if not xs:
        return
    x0, x1, y0, y1 = min(xs), max(xs), min(ys), max(ys)
    pad = 16
    s = min((w - 2 * pad) / max(x1 - x0, 1e-9), (h - 2 * pad) / max(y1 - y0, 1e-9))
    surf = cairo.ImageSurface(cairo.FORMAT_ARGB32, w, h)
    ctx = cairo.Context(surf)
    ctx.set_source_rgb(0.96, 0.96, 0.96)
    ctx.paint()
    ctx.translate((w - s * (x1 - x0)) / 2 - s * x0, (h + s * (y1 - y0)) / 2 + s * y0)
    ctx.scale(s, -s)
    ctx.set_line_width(1.3 / s)
    ctx.set_source_rgb(0.12, 0.2, 0.35)
    for sh in shapes:
        if sh[0] == "poly":
            if len(sh[1]) < 2:
                continue
            ctx.move_to(*sh[1][0])
            for p in sh[1][1:]:
                ctx.line_to(*p)
            if sh[2]:
                ctx.close_path()
        else:
            x, y, r, a0, a1 = sh[1]
            if a1 <= a0:
                a1 += 360.0
            ctx.new_sub_path()
            ctx.arc(x, y, r, math.radians(a0), math.radians(a1))
        ctx.stroke()
    out["texture"] = _texture_from_surface(surf)
    out["rows"].append((tr("Éléments"), str(len(shapes))))
    out["rows"].append((tr("Dimensions"), f"{x1 - x0:.4g} × {y1 - y0:.4g}"))


# --- miniature incluse (FreeCAD, 3MF) ---------------------------------------------------------------------------

def _zip_thumb(out: dict, path: str, member: str) -> bool:
    try:
        with zipfile.ZipFile(path) as zf:
            if zf.getinfo(member).file_size > 8 * 1024 * 1024:
                return False
            data = zf.read(member)
        out["texture"] = Gdk.Texture.new_from_bytes(GLib.Bytes.new(data))
    except (KeyError, OSError, zipfile.BadZipFile, GLib.Error):
        return False
    return True


# --- coloration du code ---------------------------------------------------------------------------------------

def _tokens(text: str, name: str):
    try:
        from pygments.lexers import get_lexer_for_filename
        from pygments.token import Token
        from pygments.util import ClassNotFound
    except ImportError:
        return None
    try:
        lexer = get_lexer_for_filename(name)
    except ClassNotFound:
        return None
    if lexer.name == "Text only":
        return None
    res = []
    for tt, val in lexer.get_tokens(text):
        if tt in Token.Comment:
            cat = "cm"
        elif tt in Token.Literal.String:
            cat = "str"
        elif tt in Token.Literal.Number:
            cat = "num"
        elif tt in Token.Keyword or tt in Token.Name.Builtin:
            cat = "kw"
        elif tt in Token.Name.Function or tt in Token.Name.Class or tt in Token.Name.Decorator:
            cat = "fn"
        else:
            cat = None
        if res and res[-1][1] == cat:
            res[-1] = (res[-1][0] + val, cat)
        else:
            res.append((val, cat))
    return res


PALETTES = {
    True: {"kw": "#c678dd", "fn": "#61afef", "str": "#98c379", "cm": "#7f848e", "num": "#d19a66"},
    False: {"kw": "#a626a4", "fn": "#4078f2", "str": "#50a14f", "cm": "#8a8b90", "num": "#986801"},
}


def _dark() -> bool:
    try:
        from gi.repository import Adw
        return Adw.StyleManager.get_default().get_dark()
    except Exception:  # noqa: BLE001
        return True


def fill_highlighted(buf: Gtk.TextBuffer, tokens: list):
    for name, col in PALETTES[_dark()].items():
        buf.create_tag(name, foreground=col)
    for val, cat in tokens:
        start = buf.get_end_iter().get_offset()
        buf.insert(buf.get_end_iter(), val)
        if cat:
            buf.apply_tag_by_name(cat, buf.get_iter_at_offset(start), buf.get_end_iter())


# --- tableau CSV ----------------------------------------------------------------------------------------------

def _table(text: str, ext: str):
    try:
        dialect = csv.Sniffer().sniff(text[:4096], delimiters=",;\t|")
    except csv.Error:
        dialect = csv.excel_tab if ext == ".tsv" else csv.excel
    rows = []
    for row in csv.reader(io.StringIO(text), dialect):
        rows.append(row[:TABLE_COLS])
        if len(rows) >= TABLE_ROWS:
            break
    return rows if len(rows) > 1 or (rows and len(rows[0]) > 1) else None


def table_widget(rows: list) -> Gtk.Widget:
    grid = Gtk.Grid(column_spacing=14, row_spacing=3, margin_top=6, margin_bottom=6, margin_start=8, margin_end=8)
    for i, row in enumerate(rows):
        for j, cell in enumerate(row):
            lab = Gtk.Label(label=cell[:40] + ("…" if len(cell) > 40 else ""), xalign=0, selectable=True,
                            css_classes=["heading"] if i == 0 else [])
            grid.attach(lab, j, i, 1, 1)
    return Gtk.ScrolledWindow(child=grid, height_request=320, css_classes=["card"])


# --- Markdown -------------------------------------------------------------------------------------------------

_INLINE = re.compile(r"(\*\*[^*]+\*\*|`[^`]+`|\*[^*\n]+\*)")


def markdown_widget(text: str) -> Gtk.Widget:
    tv = Gtk.TextView(editable=False, cursor_visible=False, wrap_mode=Gtk.WrapMode.WORD_CHAR, top_margin=8,
                      bottom_margin=8, left_margin=10, right_margin=10)
    buf = tv.get_buffer()
    buf.create_tag("h1", scale=1.5, weight=700)
    buf.create_tag("h2", scale=1.3, weight=700)
    buf.create_tag("h3", scale=1.15, weight=700)
    buf.create_tag("b", weight=700)
    buf.create_tag("i", style=Pango.Style.ITALIC)
    buf.create_tag("code", family="monospace", background="#80808040")
    buf.create_tag("quote", foreground="#888888", left_margin=24)

    def add(txt, *tags):
        start = buf.get_end_iter().get_offset()
        buf.insert(buf.get_end_iter(), txt)
        for t in tags:
            buf.apply_tag_by_name(t, buf.get_iter_at_offset(start), buf.get_end_iter())

    fence = False
    for line in text.splitlines():
        if line.strip().startswith("```"):
            fence = not fence
            continue
        if fence:
            add(line + "\n", "code")
            continue
        m = re.match(r"^(#{1,6})\s+(.*)", line)
        if m:
            add(m.group(2) + "\n", "h%d" % min(len(m.group(1)), 3))
            continue
        tags = ()
        if line.startswith(">"):
            line, tags = line.lstrip("> "), ("quote",)
        else:
            line = re.sub(r"^(\s*)[-*+]\s+", r"\1• ", line)
        for part in _INLINE.split(line):
            if part.startswith("**") and part.endswith("**") and len(part) > 4:
                add(part[2:-2], "b", *tags)
            elif part.startswith("`") and part.endswith("`") and len(part) > 2:
                add(part[1:-1], "code", *tags)
            elif part.startswith("*") and part.endswith("*") and len(part) > 2:
                add(part[1:-1], "i", *tags)
            else:
                add(part, *tags)
        add("\n")
    return Gtk.ScrolledWindow(child=tv, height_request=320, css_classes=["card"])


# --- point d'entrée ---------------------------------------------------------------------------------------------

def extend(out: dict, path: str, ext: str, office: bool):
    """Complète le dict de build_preview (texture, text, rows) ; une erreur ici ne casse pas l'aperçu."""
    try:
        if out["texture"] is None and not out.get("mesh"):
            if ext in FONT_EXTS:
                _font(out, path)
            elif ext in (".stl", ".obj"):
                _mesh(out, path, ext)
            elif ext == ".dxf":
                _dxf(out, path)
            elif ext in THUMB_ZIPS and _zip_thumb(out, path, THUMB_ZIPS[ext]):
                pass
            elif out["text"] is None and not office:
                _archive(out, path)
        if out["text"] and out["texture"] is None:
            name = os.path.basename(path)
            if ext in (".csv", ".tsv"):
                out["table"] = _table(out["text"], ext)
            elif ext in (".md", ".markdown"):
                out["markdown"] = out["text"]
            else:
                out["tokens"] = _tokens(out["text"], name)
    except Exception as e:  # noqa: BLE001
        out["rows"].append((tr("Aperçu"), str(e)))
