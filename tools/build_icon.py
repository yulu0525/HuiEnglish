# -*- coding: utf-8 -*-
"""将融合版图标示意图加工为鸿蒙正式图标资源。

输入: icon-concepts/icon_concept_A_D_merged.png (2048x2048)
输出: huienglish-client 下的 1024 满版图标、分层图标 foreground/background、startIcon
"""
import math
import os
import numpy as np
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "icon-concepts", "icon_concept_A_D_merged.png")
CLIENT = os.path.join(ROOT, "huienglish-client")
APP_MEDIA = os.path.join(CLIENT, "AppScope", "resources", "base", "media")
ENTRY_MEDIA = os.path.join(CLIENT, "entry", "src", "main", "resources", "base", "media")

# 由示意图拟合得到的圆徽章几何
CX, CY, R = 1021.6, 1025.13, 893.29
CREAM = (253, 245, 219)
# 示意图里 AI 多画的珊瑚色杂点中心与清除半径
DOT_CX, DOT_CY, DOT_R = 417.0, 1027.0, 46.0


def png_save_rgba(path, rgba):
    """rgba: float/uint8 (H,W,4)."""
    arr = np.clip(rgba, 0, 255).astype(np.uint8)
    Image.fromarray(arr, mode="RGBA").save(path, optimize=True)


def main():
    im = Image.open(SRC).convert("RGB")
    a = np.array(im).astype(np.float32)
    H, W, _ = a.shape
    Y, X = np.mgrid[0:H, 0:W]
    dist = np.hypot(X - CX, Y - CY)

    # ---------- 1. 清掉左上偏下的珊瑚色杂点 ----------
    dot = np.hypot(X - DOT_CX, Y - DOT_CY) <= DOT_R
    a[dot] = CREAM

    # ---------- 2. 拟合珊瑚背景的径向渐变 ----------
    coral = (a[..., 0] > 200) & (a[..., 1] > 80) & (a[..., 1] < 180) & (a[..., 2] < 120) & (dist > R + 8)
    radii = []
    colors = []
    for r0 in range(int(R) + 8, 1330, 6):
        sel = coral & (dist >= r0) & (dist < r0 + 6)
        if sel.sum() > 200:
            radii.append(r0 + 3.0)
            colors.append(a[sel].mean(axis=0))
    radii = np.array(radii)
    colors = np.array(colors)
    # 缺失区间线性插值，边界外沿用端点值
    rr = dist.ravel()
    prof = np.stack([np.interp(rr, radii, colors[:, c]) for c in range(3)], axis=1).reshape(H, W, 3)

    # ---------- 3. 用径向渐变补掉圆角外的白色区域 ----------
    # 圆外且 B 通道偏高(白/白橙过渡/抗锯齿边)均视为待填补
    outside_white = (dist > R + 8) & (a[..., 2] > 90)
    clean = a.copy()
    clean[outside_white] = prof[outside_white]

    # ---------- 4. 满版 1024 主图标 ----------
    full = Image.fromarray(np.clip(clean, 0, 255).astype(np.uint8), "RGB").resize((1024, 1024), Image.LANCZOS)
    full_rgba = np.dstack([np.array(full), np.full((1024, 1024), 255, np.uint8)])
    for d in (APP_MEDIA, ENTRY_MEDIA):
        png_save_rgba(os.path.join(d, "app_icon.png" if d == APP_MEDIA else "icon.png"), full_rgba)

    # ---------- 5. 分层图标: background ----------
    bg_img = Image.fromarray(np.clip(prof, 0, 255).astype(np.uint8), "RGB").resize((1024, 1024), Image.LANCZOS)
    bg = np.dstack([np.array(bg_img), np.full((1024, 1024), 255, np.uint8)])
    for d in (APP_MEDIA, ENTRY_MEDIA):
        png_save_rgba(os.path.join(d, "background.png"), bg)

    # ---------- 6. 分层图标: foreground（圆徽章 + 慧字 + 星芒，圆外透明） ----------
    alpha = np.clip((R - 1.0 - dist) / 1.6, 0.0, 1.0)
    fg_rgb = clean.copy()
    fg_rgb[alpha <= 0] = CREAM  # 透明区域填奶油色，避免缩放时出现橙边
    fg_rgb[dist > R - 4.0] = CREAM  # 圆缘以内统一用奶油色，去掉原图抗锯齿带里的珊瑚色
    fg = np.dstack([fg_rgb, alpha[..., None] * 255.0])

    # 预乘 alpha 后缩放，再还原，保证边缘干净
    prem = fg.copy()
    prem[..., :3] *= (prem[..., 3:4] / 255.0)
    chans = []
    for c in range(4):
        ch = Image.fromarray(np.clip(prem[..., c], 0, 255).astype(np.uint8), "L").resize((1024, 1024), Image.LANCZOS)
        chans.append(np.array(ch).astype(np.float32))
    out = np.stack(chans, axis=-1)
    a1024 = out[..., 3:4] / 255.0
    out[..., :3] = np.where(a1024 > 1e-4, out[..., :3] / np.maximum(a1024, 1e-4), 0)
    # alpha 极低的边缘像素统一为奶油色，避免残留黑边
    out[out[..., 3] < 16, :3] = CREAM
    fg1024 = np.clip(out, 0, 255)
    for d in (APP_MEDIA, ENTRY_MEDIA):
        png_save_rgba(os.path.join(d, "foreground.png"), fg1024)

    # ---------- 7. startIcon：圆角方形（透明四角）渲染到暖色启动背景上 ----------
    S = 512
    base = np.array(
        Image.fromarray(np.clip(clean, 0, 255).astype(np.uint8), "RGB").resize((S, S), Image.LANCZOS)
    ).astype(np.float32)
    rad = 0.108 * S
    yy, xx = np.mgrid[0:S, 0:S].astype(np.float32) + 0.5
    dx = np.maximum(np.abs(xx - S / 2) - (S / 2 - rad), 0)
    dy = np.maximum(np.abs(yy - S / 2) - (S / 2 - rad), 0)
    d_corner = np.hypot(dx, dy)
    sa = np.clip((rad - d_corner) / 1.2, 0.0, 1.0)
    start_rgba = np.dstack([base, sa[..., None] * 255.0])
    png_save_rgba(os.path.join(ENTRY_MEDIA, "startIcon.png"), start_rgba)

    print("generated:")
    for f in ["app_icon.png", "background.png", "foreground.png", "icon.png", "startIcon.png"]:
        for d in (APP_MEDIA, ENTRY_MEDIA):
            p = os.path.join(d, f)
            if os.path.exists(p):
                print(" ", os.path.relpath(p, CLIENT), os.path.getsize(p))


if __name__ == "__main__":
    main()
