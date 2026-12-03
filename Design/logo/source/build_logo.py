#!/usr/bin/env python3
"""Cyano Voice Typing 标志母版生成脚本。

所有几何都在这里用数值定义，重新运行即可得到同一套 SVG：
    python build_logo.py --fonts <Source Sans 3 字体目录> --out <Design/logo 目录>

依赖：fonttools、uharfbuzz（只在生成文字标时需要）。
字体：Source Sans 3 Semibold / Regular（SIL Open Font License）。
"""
import argparse
import json
import math
import os

# ---------------------------------------------------------------- 配色
INK_GREEN = "#2D5350"       # 墨绿：亮色底上的 C 形托架
INK_GREEN_LIGHT = "#87B5AF"  # 浅墨绿：暗色底上的 C 形托架
LABEL_GREY = "#687277"      # 标签灰：亮色底上的麦克风头
AUX_GREY = "#788084"        # 辅助灰：暗色底上的麦克风头
TITLE_GREY = "#303638"      # 标题灰：文字标、单色版
DARK_TEXT = "#E8ECEC"       # 暗色底上的文字标
BG_LIGHT = "#F3F4F4"
BG_DARK = "#1E2324"

# 配色方案：(托架, 麦克风头, 文字)
SCHEMES = {
    "color": (INK_GREEN, LABEL_GREY, TITLE_GREY),
    "color-on-dark": (INK_GREEN_LIGHT, AUX_GREY, DARK_TEXT),
    "ink": (TITLE_GREY, TITLE_GREY, TITLE_GREY),
    "green": (INK_GREEN, INK_GREEN, INK_GREEN),
    "black": ("#000000", "#000000", "#000000"),
    "white": ("#FFFFFF", "#FFFFFF", "#FFFFFF"),
}


def f(v):
    s = f"{v:.2f}".rstrip("0").rstrip(".")
    return "0" if s == "-0" else s


# ---------------------------------------------------------------- 几何原件
def arc_band(cx, cy, r, w, a0, a1):
    """圆头圆弧带：圆心 (cx,cy)，中线半径 r，半宽 w，从 a0 顺时针扫到 a1（屏幕坐标，度）。"""
    ro, ri = r + w, r - w
    large = 1 if (a1 - a0) % 360 > 180 else 0

    def p(rad, deg):
        t = math.radians(deg)
        return f(cx + rad * math.cos(t)), f(cy + rad * math.sin(t))

    x0, y0 = p(ro, a0)
    x1, y1 = p(ro, a1)
    x2, y2 = p(ri, a1)
    x3, y3 = p(ri, a0)
    return (f"M{x0} {y0}A{f(ro)} {f(ro)} 0 {large} 1 {x1} {y1}"
            f"A{f(w)} {f(w)} 0 0 1 {x2} {y2}"
            f"A{f(ri)} {f(ri)} 0 {large} 0 {x3} {y3}"
            f"A{f(w)} {f(w)} 0 0 1 {x0} {y0}Z")


def rrect(x, y, w, h, r=0.0, ccw=False):
    """圆角矩形；ccw=True 时逆时针绕行，作镂空用。"""
    if r == 0:
        if ccw:
            return f"M{f(x)} {f(y)}V{f(y + h)}H{f(x + w)}V{f(y)}Z"
        return f"M{f(x)} {f(y)}H{f(x + w)}V{f(y + h)}H{f(x)}Z"
    if ccw:
        return (f"M{f(x + r)} {f(y)}A{f(r)} {f(r)} 0 0 0 {f(x)} {f(y + r)}V{f(y + h - r)}"
                f"A{f(r)} {f(r)} 0 0 0 {f(x + r)} {f(y + h)}H{f(x + w - r)}"
                f"A{f(r)} {f(r)} 0 0 0 {f(x + w)} {f(y + h - r)}V{f(y + r)}"
                f"A{f(r)} {f(r)} 0 0 0 {f(x + w - r)} {f(y)}Z")
    return (f"M{f(x + r)} {f(y)}H{f(x + w - r)}A{f(r)} {f(r)} 0 0 1 {f(x + w)} {f(y + r)}"
            f"V{f(y + h - r)}A{f(r)} {f(r)} 0 0 1 {f(x + w - r)} {f(y + h)}H{f(x + r)}"
            f"A{f(r)} {f(r)} 0 0 1 {f(x)} {f(y + h - r)}V{f(y + r)}"
            f"A{f(r)} {f(r)} 0 0 1 {f(x + r)} {f(y)}Z")


# ---------------------------------------------------------------- 标志图形
# 256 × 256 画布。C 形托架是麦克风头（胶囊）向外等距偏移得到的轮廓：
# 上下两段半圆与麦克风头的两端同心，左侧是直边，所以托架和麦克风头之间的空隙处处等宽。
FULL = dict(
    cx=138, cy=114,          # 麦克风头中心（左右按外框居中）
    head_w=92, head_h=124,   # 麦克风头（胶囊）：两端半圆半径 46，中段直边 32
    gap=14,                  # 麦克风头与托架之间的空隙，处处相等
    half=13,                 # 托架半线宽（线宽 26）
    open=42,                 # 开口：两端半圆上，从水平线往上、往下各 42°
    line_h=14, line_x=-28, line_pitch=26, lines=(50, 28, 40),  # 网罩文字线
    stem_w=26, stem_bottom=242,
)

# 小尺寸版：在 16 × 16 像素网格上画（1 像素 = 16 单位），去掉网罩线，边缘尽量落在整像素上。
# 麦克风头 4 × 6 像素，空隙 1.5 像素，托架线宽 2 像素。
SMALL = dict(
    cx=144, cy=112, head_w=64, head_h=96, gap=24, half=16, open=45, lines=(),
    stem_w=32, stem_bottom=256,
)

# 菜单栏版：18 pt 画布，线宽约 1.5 pt，与系统菜单栏图标的笔画粗细一致。
MENUBAR = dict(
    cx=138, cy=110, head_w=68, head_h=100, gap=22, half=11, open=45, lines=(),
    stem_w=22, stem_bottom=250,
)


def stadium_c(cx, cy, a, s, ri, ro, open_deg):
    """胶囊形 C：两端半圆圆心 (cx, cy∓s)，内外半径 ri/ro，右侧开口，两端全圆头。"""
    w = (ro - ri) / 2
    tc, bc = cy - s, cy + s

    def p(c, rad, deg):
        t = math.radians(deg)
        return f(cx + rad * math.cos(t)), f(c + rad * math.sin(t))

    a_top, a_bot = 360 - open_deg, open_deg
    x0, y0 = p(tc, ro, a_top)
    x1, y1 = p(bc, ro, a_bot)
    x2, y2 = p(bc, ri, a_bot)
    x3, y3 = p(tc, ri, a_top)
    return (f"M{x0} {y0}A{f(ro)} {f(ro)} 0 0 0 {f(cx - ro)} {f(tc)}V{f(bc)}"
            f"A{f(ro)} {f(ro)} 0 0 0 {x1} {y1}"
            f"A{f(w)} {f(w)} 0 0 0 {x2} {y2}"
            f"A{f(ri)} {f(ri)} 0 0 1 {f(cx - ri)} {f(bc)}V{f(tc)}"
            f"A{f(ri)} {f(ri)} 0 0 1 {x3} {y3}"
            f"A{f(w)} {f(w)} 0 0 0 {x0} {y0}Z")


def _metrics(g):
    a = g["head_w"] / 2               # 麦克风头半圆半径
    s = g["head_h"] / 2 - a           # 半圆圆心到中心的距离
    ri = a + g["gap"]                 # 托架内半径
    ro = ri + 2 * g["half"]           # 托架外半径
    return a, s, ri, ro


def symbol_parts(g, thin=0.0):
    """返回 (托架路径, 麦克风头路径)。thin>0 时整体减细，用于深色底上的白色反白版。"""
    cx, cy = g["cx"], g["cy"]
    a, s, ri, ro = _metrics(g)
    cradle = stadium_c(cx, cy, a, s, ri + thin, ro - thin, g["open"])
    stem_w = g["stem_w"] - 2 * thin
    stem_top = cy + s + ro - 2 * g["half"] * 0.25  # 与托架底部重叠，保证相连无缝
    # 立柱与托架绕行方向一致（都逆时针），重叠处不会被非零填充规则抵消成空洞
    cradle += rrect(cx - stem_w / 2, stem_top, stem_w, g["stem_bottom"] - stem_top, ccw=True)
    hw, hh = g["head_w"] - 2 * thin, g["head_h"] - 2 * thin
    head = rrect(cx - hw / 2, cy - hh / 2, hw, hh, hw / 2)
    if g.get("lines"):
        lh = g["line_h"] + 2 * thin
        n = len(g["lines"])
        for i, length in enumerate(g["lines"]):
            y = cy + (i - (n - 1) / 2) * g["line_pitch"]
            head += rrect(cx + g["line_x"] - thin, y - lh / 2, length + 2 * thin, lh, lh / 2, ccw=True)
    return cradle, head


def symbol_bbox(g):
    cx, cy = g["cx"], g["cy"]
    a, s, ri, ro = _metrics(g)
    rm, half = (ri + ro) / 2, (ro - ri) / 2
    right = cx + rm * math.cos(math.radians(g["open"])) + half
    return (cx - ro, cy - s - ro, right, g["stem_bottom"])


def svg_doc(w, h, body, title):
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {f(w)} {f(h)}" width="{f(w)}" height="{f(h)}" '
            f'role="img" aria-labelledby="title"><title id="title">{title}</title>{body}</svg>\n')


def symbol_group(g, scheme, dx=0.0, dy=0.0, s=1.0, thin=0.0):
    cradle_c, head_c, _ = SCHEMES[scheme]
    cradle, head = symbol_parts(g, thin)
    tr = f' transform="translate({f(dx)} {f(dy)}) scale({s:.6f})"' if (dx or dy or s != 1) else ""
    return (f'<g id="symbol"{tr}><path id="cradle" fill="{cradle_c}" d="{cradle}"/>'
            f'<path id="head" fill="{head_c}" fill-rule="evenodd" d="{head}"/></g>')


# ---------------------------------------------------------------- 文字标
class Wordmark:
    """用 harfbuzz 排版（含字偶距），用 fonttools 取字形轮廓。"""

    def __init__(self, font_dir):
        from fontTools.ttLib import TTFont
        import uharfbuzz as hb
        self.hb = hb
        self.fonts = {}
        for key, name in (("semibold", "SourceSans3-Semibold.ttf"), ("regular", "SourceSans3-Regular.ttf")):
            path = os.path.join(font_dir, name)
            blob = hb.Blob.from_file_path(path)
            face = hb.Face(blob)
            tt = TTFont(path)
            self.fonts[key] = (hb.Font(face), tt, tt.getGlyphSet(), tt.getGlyphOrder())
        self.upem = self.fonts["regular"][1]["head"].unitsPerEm
        self.cap = self.fonts["regular"][1]["OS/2"].sCapHeight

    def _run(self, text, key, x0):
        from fontTools.pens.svgPathPen import SVGPathPen
        from fontTools.pens.transformPen import TransformPen
        font, tt, gs, order = self.fonts[key]
        buf = self.hb.Buffer()
        buf.add_str(text)
        buf.guess_segment_properties()
        self.hb.shape(font, buf, {"kern": True, "liga": True})
        x = x0
        d = ""
        for info, pos in zip(buf.glyph_infos, buf.glyph_positions):
            name = order[info.codepoint]
            pen = SVGPathPen(gs)
            # 字体坐标 y 向上，翻转为 SVG 坐标；基线在 y=0
            gs[name].draw(TransformPen(pen, (1, 0, 0, -1, x + pos.x_offset, -pos.y_offset)))
            d += pen.getCommands()
            x += pos.x_advance
        return d, x

    def path(self, tracking=0):
        """返回 (路径, 总宽)，单位为字体单位，基线 y=0。“Cyano”半粗，“Voice Typing”常规。"""
        d1, x = self._run("Cyano", "semibold", 0)
        space = self.fonts["regular"][2]["space"].width
        d2, x = self._run("Voice Typing", "regular", x + space)
        return d1 + d2, x

    def bounds(self, d):
        from fontTools.svgLib.path import parse_path
        from fontTools.pens.boundsPen import BoundsPen
        pen = BoundsPen(None)
        parse_path(d, pen)
        return pen.bounds  # xmin, ymin, xmax, ymax（SVG 方向）


def text_group(d, color, x, baseline, scale):
    return (f'<g id="wordmark" transform="translate({f(x)} {f(baseline)}) scale({scale:.6f})">'
            f'<path fill="{color}" d="{d}"/></g>')


# ---------------------------------------------------------------- 输出
def build(font_dir, out):
    logo = os.path.join(out, "01-logo")
    os.makedirs(logo, exist_ok=True)
    name = "cyano-voice-typing"
    bb = symbol_bbox(FULL)

    # 图形：完整版与小尺寸版
    for scheme in SCHEMES:
        thin = 0.75 if scheme == "white" else 0.0
        body = symbol_group(FULL, scheme, thin=thin)
        open(os.path.join(logo, f"{name}-symbol-{scheme}.svg"), "w").write(
            svg_doc(256, 256, body, "Cyano Voice Typing"))
        if scheme in ("color", "color-on-dark", "ink", "black", "white"):
            body = symbol_group(SMALL, scheme)
            open(os.path.join(logo, f"{name}-symbol-small-{scheme}.svg"), "w").write(
                svg_doc(256, 256, body, "Cyano Voice Typing（小尺寸版）"))

    # 文字标与组合
    wm = Wordmark(font_dir)
    d, adv = wm.path()
    tb = wm.bounds(d)  # 字体单位

    # 横版：文字大写高 80，大写字母的中线对齐 C 的圆心
    cap_h = 80.0
    s = cap_h / wm.cap
    gap = 62.0
    x_text = bb[2] + gap - tb[0] * s
    baseline = FULL["cy"] + cap_h / 2
    margin = bb[0]
    width = round(x_text + tb[2] * s + margin)  # 画布取整数
    layouts = {"horizontal": (width, 256)}

    # 竖版：图形在上，文字一行在下，大写高 50
    cap_v = 50.0
    sv = cap_v / wm.cap
    text_w = (tb[2] - tb[0]) * sv
    vmargin = 26.0
    width_v = round(max(text_w, 256) + 2 * vmargin)
    sym_dx = (width_v - (bb[0] + bb[2])) / 2  # 图形按外框水平居中
    top_pad = vmargin - bb[1]
    sym_bottom = bb[3] + top_pad
    baseline_v = sym_bottom + 34 + cap_v
    height_v = round(baseline_v + tb[3] * sv + vmargin)
    x_text_v = (width_v - text_w) / 2 - tb[0] * sv

    for scheme in ("color", "color-on-dark", "ink", "black", "white"):
        thin = 0.75 if scheme == "white" else 0.0
        tc = SCHEMES[scheme][2]
        body = symbol_group(FULL, scheme, thin=thin) + text_group(d, tc, x_text, baseline, s)
        open(os.path.join(logo, f"{name}-horizontal-{scheme}.svg"), "w").write(
            svg_doc(width, 256, body, "Cyano Voice Typing"))
        body = (symbol_group(FULL, scheme, dx=sym_dx, dy=top_pad, thin=thin)
                + text_group(d, tc, x_text_v, baseline_v, sv))
        open(os.path.join(logo, f"{name}-stacked-{scheme}.svg"), "w").write(
            svg_doc(width_v, height_v, body, "Cyano Voice Typing"))

    # 纯文字标
    wpad = 16.0
    ww = round((tb[2] - tb[0]) * s + 2 * wpad)
    wh = round((tb[3] - tb[1]) * s + 2 * wpad)
    for scheme in ("ink", "black", "white", "color-on-dark"):
        tc = SCHEMES[scheme][2]
        sfx = "on-dark" if scheme == "color-on-dark" else scheme
        body = text_group(d, tc, (ww - (tb[2] - tb[0]) * s) / 2 - tb[0] * s, (wh - (tb[3] - tb[1]) * s) / 2 - tb[1] * s, s)
        open(os.path.join(logo, f"{name}-wordmark-{sfx}.svg"), "w").write(
            svg_doc(ww, wh, body, "Cyano Voice Typing"))

    build_app_icon(out, name)
    build_menubar(out)
    json.dump({"full": FULL, "small": SMALL, "menubar": MENUBAR, "horizontal": {"cap_height": cap_h, "gap": gap, "width": round(width, 2)},
               "stacked": {"cap_height": cap_v, "width": round(width_v, 2), "height": round(height_v, 2)}},
              open(os.path.join(out, "source", "geometry.json"), "w"), ensure_ascii=False, indent=2)


def app_icon_body(scheme_bg, mark_scheme, g, size=1024, scale=2.5, tile=None):
    """1024 画布上的 App 图标。tile=None 为满版方形（交给系统加圆角）；否则在圆角方块里。"""
    bb = symbol_bbox(g)
    top, bottom = scheme_bg
    grad = (f'<defs><linearGradient id="bg" x1="0" y1="0" x2="0" y2="1">'
            f'<stop offset="0" stop-color="{top}"/><stop offset="1" stop-color="{bottom}"/></linearGradient></defs>')
    if tile is None:
        bg = f'<rect width="{size}" height="{size}" fill="url(#bg)"/>'
        area_x, area_y, area = 0, 0, size
    else:
        x, w, rad = tile
        bg = f'<path fill="url(#bg)" d="{rrect(x, x, w, w, rad)}"/>'
        area_x, area_y, area = x, x, w
    # 以外框中心居中，再上移画面的 1%，作视觉居中
    cxm, cym = (bb[0] + bb[2]) / 2, (bb[1] + bb[3]) / 2
    dx = area_x + area / 2 - cxm * scale
    dy = area_y + area / 2 - cym * scale - area * 0.01
    return grad + bg + symbol_group(g, mark_scheme, dx=dx, dy=dy, s=scale)


def build_app_icon(out, name):
    d = os.path.join(out, "02-app-icon")
    layers = os.path.join(d, "icon-composer-layers")
    os.makedirs(layers, exist_ok=True)
    light_bg, dark_bg = ("#FFFFFF", "#E6EAEA"), ("#2C3234", "#191D1E")
    # 满版方形：给 Icon Composer / macOS 26 以后的系统圆角遮罩用
    for mode, bg, scheme in (("light", light_bg, "color"), ("dark", dark_bg, "color-on-dark")):
        open(os.path.join(d, f"AppIcon-{mode}.svg"), "w").write(
            svg_doc(1024, 1024, app_icon_body(bg, scheme, FULL), "Cyano Voice Typing App 图标"))
        # 传统 macOS 图标：824 圆角方块居中，四周留 100
        for size_name, g in (("full", FULL), ("small", SMALL)):
            body = app_icon_body(bg, scheme, g, tile=(100, 824, 185), scale=2.5 * 824 / 1024 * (1.06 if g is SMALL else 1))
            open(os.path.join(d, f"AppIcon-{mode}-tile-{size_name}.svg"), "w").write(
                svg_doc(1024, 1024, body, "Cyano Voice Typing App 图标"))
        # 分层素材：背景、托架、麦克风头
        cradle_c, head_c, _ = SCHEMES[scheme]
        bb = symbol_bbox(FULL)
        s = 2.5
        dx = 512 - (bb[0] + bb[2]) / 2 * s
        dy = 512 - (bb[1] + bb[3]) / 2 * s - 10.24
        cradle, head = symbol_parts(FULL)
        tr = f' transform="translate({f(dx)} {f(dy)}) scale({s})"'
        grad = (f'<defs><linearGradient id="bg" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="{bg[0]}"/>'
                f'<stop offset="1" stop-color="{bg[1]}"/></linearGradient></defs><rect width="1024" height="1024" fill="url(#bg)"/>')
        open(os.path.join(layers, f"0-background-{mode}.svg"), "w").write(svg_doc(1024, 1024, grad, "背景"))
        open(os.path.join(layers, f"1-cradle-{mode}.svg"), "w").write(
            svg_doc(1024, 1024, f'<path fill="{cradle_c}"{tr} d="{cradle}"/>', "C 形托架"))
        open(os.path.join(layers, f"2-head-{mode}.svg"), "w").write(
            svg_doc(1024, 1024, f'<path fill="{head_c}" fill-rule="evenodd"{tr} d="{head}"/>', "麦克风头"))


def build_menubar(out):
    """菜单栏模板图标：纯黑加透明，由系统按菜单栏明暗着色。"""
    d = os.path.join(out, "03-menubar")
    iset = os.path.join(d, "MenuBarIcon.imageset")
    os.makedirs(iset, exist_ok=True)
    cradle, head = symbol_parts(MENUBAR)
    body = f'<path fill="#000000" d="{cradle}"/><path fill="#000000" fill-rule="evenodd" d="{head}"/>'
    svg = svg_doc(256, 256, body, "Cyano Voice Typing 菜单栏图标").replace(
        'width="256" height="256"', 'width="18" height="18"')
    open(os.path.join(d, "menubar-template.svg"), "w").write(svg)
    open(os.path.join(iset, "MenuBarIcon.svg"), "w").write(svg)
    json.dump({"images": [{"filename": "MenuBarIcon.svg", "idiom": "universal"}],
               "info": {"author": "xcode", "version": 1},
               "properties": {"preserves-vector-representation": True, "template-rendering-intent": "template"}},
              open(os.path.join(iset, "Contents.json"), "w"), indent=2)


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--fonts", required=True, help="含 SourceSans3-Semibold.ttf 与 SourceSans3-Regular.ttf 的目录")
    ap.add_argument("--out", default=os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    a = ap.parse_args()
    build(a.fonts, a.out)
    print("done")
