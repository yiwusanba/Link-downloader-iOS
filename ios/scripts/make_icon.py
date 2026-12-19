#!/usr/bin/env python3
"""生成 App 图标（纯 Python，不依赖 Pillow）。

在构建前运行，把各尺寸 PNG 写进 LinkDL/Assets.xcassets/AppIcon.appiconset/。

设计：靛蓝 → 紫罗兰渐变底，中央一块半透明「玻璃」圆角面板，
里面是白色下载箭头 + 托盘，右上角一点暖色星芒（向原项目「星芒落点」致意）。
"""
import json
import math
import os
import struct
import sys
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
ICONSET = os.path.join(HERE, '..', 'LinkDL', 'Assets.xcassets', 'AppIcon.appiconset')

# (idiom, size_pt, scale)
SLOTS = [
    ('iphone', '20x20', '2x'), ('iphone', '20x20', '3x'),
    ('iphone', '29x29', '2x'), ('iphone', '29x29', '3x'),
    ('iphone', '40x40', '2x'), ('iphone', '40x40', '3x'),
    ('iphone', '60x60', '2x'), ('iphone', '60x60', '3x'),
    ('ipad', '20x20', '1x'), ('ipad', '20x20', '2x'),
    ('ipad', '29x29', '1x'), ('ipad', '29x29', '2x'),
    ('ipad', '40x40', '1x'), ('ipad', '40x40', '2x'),
    ('ipad', '76x76', '2x'),
    ('ipad', '83.5x83.5', '2x'),
    ('ios-marketing', '1024x1024', '1x'),
]


def write_png(path, w, h, rgb):
    raw = bytearray()
    stride = w * 3
    for y in range(h):
        raw.append(0)
        raw += rgb[y * stride:(y + 1) * stride]

    def chunk(tag, data):
        return (struct.pack('>I', len(data)) + tag + data
                + struct.pack('>I', zlib.crc32(tag + data) & 0xFFFFFFFF))

    ihdr = struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0)
    png = (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', ihdr)
           + chunk(b'IDAT', zlib.compress(bytes(raw), 9)) + chunk(b'IEND', b''))
    with open(path, 'wb') as f:
        f.write(png)


def clamp(v, lo=0.0, hi=1.0):
    return lo if v < lo else hi if v > hi else v


def smoothstep(e0, e1, x):
    t = clamp((x - e0) / (e1 - e0)) if e1 != e0 else (1.0 if x >= e0 else 0.0)
    return t * t * (3 - 2 * t)


def mix(a, b, t):
    return (a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t)


def sd_round_box(px, py, bx, by, r):
    qx = abs(px) - bx + r
    qy = abs(py) - by + r
    ox = qx if qx > 0 else 0.0
    oy = qy if qy > 0 else 0.0
    return math.hypot(ox, oy) + min(max(qx, qy), 0.0) - r


def sd_segment(px, py, ax, ay, bx, by):
    pax, pay = px - ax, py - ay
    bax, bay = bx - ax, by - ay
    denom = bax * bax + bay * bay
    h = clamp((pax * bax + pay * bay) / denom) if denom else 0.0
    return math.hypot(pax - bax * h, pay - bay * h)


def sd_star(px, py, cx, cy, r):
    """四角星：|x|^0.62 + |y|^0.62 = r^0.62 的近似 SDF。"""
    x, y = abs(px - cx), abs(py - cy)
    k = 0.62
    v = (x ** k + y ** k) ** (1.0 / k)
    return v - r


def sample(x, y, aa):
    """返回 (r, g, b)，坐标 x/y 在 [-1, 1]。aa 是 1 像素对应的坐标宽度。"""
    # ---------- 背景渐变 ----------
    t = clamp((x * 0.55 + y * 0.85 + 1.0) * 0.5)
    c = mix((0.055, 0.065, 0.16), (0.20, 0.12, 0.42), smoothstep(0.0, 0.55, t))
    c = mix(c, (0.42, 0.22, 0.85), smoothstep(0.45, 1.0, t))
    # 左上靛蓝光晕
    g1 = clamp(1.0 - math.hypot(x + 0.55, y + 0.65) / 1.25)
    c = mix(c, (0.39, 0.40, 0.95), (g1 ** 2.2) * 0.55)
    # 右下品红光晕
    g2 = clamp(1.0 - math.hypot(x - 0.85, y - 0.95) / 1.05)
    c = mix(c, (0.93, 0.30, 0.62), (g2 ** 2.4) * 0.50)
    # 细斜纹高光
    sheen = smoothstep(0.0, 1.0, 1.0 - abs((x * 0.72 + y * 0.72) + 0.15) * 2.2)
    c = mix(c, (1.0, 1.0, 1.0), sheen * 0.045)

    # ---------- 玻璃面板 ----------
    panel = sd_round_box(x, y - 0.02, 0.63, 0.63, 0.30)
    pa = 1.0 - smoothstep(-aa, aa, panel)
    if pa > 0:
        c = mix(c, (1.0, 1.0, 1.0), 0.075 * pa)
        # 面板顶部淡淡的亮边
        top = clamp(1.0 - (y + 0.63) / 0.5)
        c = mix(c, (1.0, 1.0, 1.0), 0.05 * pa * top * top)
        border = 1.0 - smoothstep(-aa, aa, abs(panel + 0.022) - 0.012)
        c = mix(c, (1.0, 1.0, 1.0), 0.16 * border)

    # ---------- 下载箭头 + 托盘 ----------
    half = 0.070
    d = sd_segment(x, y, 0.0, -0.34, 0.0, 0.16)
    d = min(d, sd_segment(x, y, -0.235, 0.02, 0.0, 0.255))
    d = min(d, sd_segment(x, y, 0.235, 0.02, 0.0, 0.255))
    glyph = d - half

    # 托盘（U 形）
    tray_w = 0.060
    ty = 0.50
    d2 = sd_segment(x, y, -0.37, 0.36, -0.37, ty)
    d2 = min(d2, sd_segment(x, y, -0.37, ty, 0.37, ty))
    d2 = min(d2, sd_segment(x, y, 0.37, ty, 0.37, 0.36))
    tray = d2 - tray_w

    # 箭头 / 托盘的柔和投影（贴着图形外缘的一圈暗边，让白色图形更立体）
    shadow = min(glyph, tray)
    c = mix(c, (0.02, 0.02, 0.08), (1.0 - smoothstep(0.0, 0.085, shadow)) * 0.20)

    ga = 1.0 - smoothstep(-aa, aa, glyph)
    if ga > 0:
        gt = clamp((y + 0.40) / 0.85)
        glow = mix((1.0, 1.0, 1.0), (0.83, 0.87, 1.0), smoothstep(0.35, 0.95, gt))
        c = mix(c, glow, ga)

    ta = 1.0 - smoothstep(-aa, aa, tray)
    if ta > 0:
        c = mix(c, (0.90, 0.92, 1.0), ta * 0.96)

    # ---------- 星芒 ----------
    star = sd_star(x, y, 0.455, -0.44, 0.105)
    sa = 1.0 - smoothstep(-aa * 1.4, aa * 1.4, star)
    if sa > 0:
        c = mix(c, (1.0, 0.90, 0.55), sa)
        c = mix(c, (1.0, 0.97, 0.82), sa * sa * 0.6)
    # 星芒周围一点柔光
    sg = clamp(1.0 - math.hypot(x - 0.455, y + 0.44) / 0.32)
    c = mix(c, (1.0, 0.85, 0.5), (sg ** 2.5) * 0.16)

    return c


def render(size):
    rgb = bytearray(size * size * 3)
    aa = 2.0 / size
    inv = 2.0 / (size - 1) if size > 1 else 0.0
    idx = 0
    for j in range(size):
        y = j * inv - 1.0
        for i in range(size):
            x = i * inv - 1.0
            r, g, b = sample(x, y, aa)
            rgb[idx] = int(clamp(r) * 255.0 + 0.5)
            rgb[idx + 1] = int(clamp(g) * 255.0 + 0.5)
            rgb[idx + 2] = int(clamp(b) * 255.0 + 0.5)
            idx += 3
    return rgb


def main():
    os.makedirs(ICONSET, exist_ok=True)
    images = []
    rendered = {}
    for idiom, size_pt, scale in SLOTS:
        px = int(round(float(size_pt.split('x')[0]) * int(scale[:-1])))
        name = f'icon-{px}.png'
        if px not in rendered:
            rendered[px] = True
            write_png(os.path.join(ICONSET, name), px, px, render(px))
            print(f'icon {px}x{px} -> {name}', flush=True)
        images.append({
            'filename': name,
            'idiom': idiom,
            'scale': scale,
            'size': size_pt,
        })
    contents = {'images': images, 'info': {'author': 'xcode', 'version': 1}}
    with open(os.path.join(ICONSET, 'Contents.json'), 'w', encoding='utf-8') as f:
        json.dump(contents, f, ensure_ascii=False, indent=2)
    print('AppIcon.appiconset ready:', ICONSET)


if __name__ == '__main__':
    main()
