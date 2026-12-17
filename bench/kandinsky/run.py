"""4x upscales with Kandinsky ImageSR 2.0 (4-bit MLX), tiled like the reference pipeline.

python -I run.py <weights dir> <input dir> <output dir> [--creativity 0 2 4] [--names a.png b.png] [--suffix -clean]
With --suffix, reads only <name><suffix>.png inputs and drops the suffix from the output name.
Writes <output dir>/kandinsky-c<N>/<name>.png and skips files already there, so a stopped run resumes."""
import argparse
import math
import os
import shutil
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import mlx.core as mx
import numpy as np
from PIL import Image

from model import BAKED, SCALING, TIMESTEPS_X4, VAE, Transformer

TILE, FACTOR, OVERLAP = 1024, 4, 0.25
MIN_FREE_GB = 12  # stop before swap fills the disk


def positions(length, tile, stride):
    if length <= tile:
        return [0]
    out = list(range(0, length - tile, stride))
    if out[-1] + tile < length:
        out.append(length - tile)
    return out


def bicubic_matrix(n, factor, a=-0.75):
    """torch's bicubic interpolation (align_corners=False) as a matrix."""
    def k(x):
        x = abs(x)
        if x <= 1:
            return (a + 2) * x**3 - (a + 3) * x**2 + 1
        return a * x**3 - 5 * a * x**2 + 8 * a * x - 4 * a if x < 2 else 0.0

    m = np.zeros((n * factor, n), np.float32)
    for i in range(n * factor):
        src = (i + 0.5) / factor - 0.5
        base = math.floor(src)
        for j in range(base - 1, base + 3):
            m[i, min(max(j, 0), n - 1)] += k(src - j)
    return m


def window(top, bottom, left, right):
    def side(first, last):
        w = 0.5 - 0.5 * np.cos(2 * math.pi * np.arange(TILE, dtype=np.float32) / TILE)
        if first:
            w[: TILE // 2] = 1
        if last:
            w[TILE // 2 :] = 1
        return w

    return (side(top, bottom)[:, None] * side(left, right)[None, :]).astype(np.float32)[..., None]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("weights")
    ap.add_argument("inputs")
    ap.add_argument("outputs")
    ap.add_argument("--creativity", type=int, nargs="+", default=[0, 2, 4])
    ap.add_argument("--names", nargs="+")
    ap.add_argument("--suffix", default="")
    ap.add_argument("--transformer", default="transformer-mlx-q4-convrot.safetensors")
    args = ap.parse_args()

    q4 = mx.load(os.path.join(args.weights, args.transformer))
    dit = Transformer(q4)
    vae = VAE(mx.load(os.path.join(args.weights, "flux1-schnell-vae.safetensors")))
    mx.set_cache_limit(512 * 1024 * 1024)
    lq_tile = TILE // FACTOR
    stride = int(lq_tile * (1 - OVERLAP))
    up = bicubic_matrix(lq_tile, FACTOR)

    os.makedirs(args.outputs, exist_ok=True)
    for name in args.names or sorted(f for f in os.listdir(args.inputs) if f.endswith(args.suffix + ".png")):
        todo = {c: os.path.join(args.outputs, f"kandinsky-c{c}", name.replace(args.suffix + ".png", ".png")) for c in args.creativity}
        todo = {c: p for c, p in todo.items() if not os.path.exists(p)}
        if not todo:
            continue
        free = shutil.disk_usage(args.outputs).free / 1e9
        if free < MIN_FREE_GB:
            sys.exit(f"stopping: {free:.0f} GB free")
        start = time.time()
        mx.reset_peak_memory()
        image = np.asarray(Image.open(os.path.join(args.inputs, name)).convert("RGB"), np.float32) / 255
        h, w = image.shape[:2]
        padded = np.pad(image, ((0, max(0, lq_tile - h)), (0, max(0, lq_tile - w)), (0, 0)), mode="edge")
        tops, lefts = positions(padded.shape[0], lq_tile, stride), positions(padded.shape[1], lq_tile, stride)
        size = (padded.shape[0] * FACTOR, padded.shape[1] * FACTOR)
        acc = {c: np.zeros((*size, 3), np.float32) for c in todo}
        weight = np.zeros((*size, 1), np.float32)
        for row, top in enumerate(tops):
            for col, left in enumerate(lefts):
                tile = padded[top : top + lq_tile, left : left + lq_tile]
                big = np.einsum("ij,jkc,lk->ilc", up, tile, up, optimize=True).clip(0, 1)
                lq = vae.encode(mx.array(big[None] * 2 - 1).astype(mx.bfloat16)).astype(mx.float32) * SCALING
                mx.eval(lq)
                win = window(row == 0, row == len(tops) - 1, col == 0, col == len(lefts) - 1)
                y, x = top * FACTOR, left * FACTOR
                weight[y : y + TILE, x : x + TILE] += win
                for c in todo:
                    t = TIMESTEPS_X4[c]
                    pred = dit(lq, BAKED.index(t)).astype(mx.float32)
                    decoded = vae.decode(((lq - t * pred) / SCALING).astype(mx.bfloat16))
                    decoded = (mx.clip(decoded.astype(mx.float32), -1, 1) + 1) * 0.5
                    acc[c][y : y + TILE, x : x + TILE] += np.array(decoded[0]) * win
        for c, path in todo.items():
            out = (acc[c] / np.maximum(weight, 1e-6))[: h * FACTOR, : w * FACTOR]
            os.makedirs(os.path.dirname(path), exist_ok=True)
            Image.fromarray((out * 255).clip(0, 255).astype(np.uint8)).save(path + ".tmp", "PNG")
            os.replace(path + ".tmp", path)
        print(f"{name}: {len(tops) * len(lefts)} tiles, c{list(todo)}, {time.time() - start:.0f} s, "
              f"MLX peak {mx.get_peak_memory() / 1e9:.1f} GB, {free:.0f} GB free", flush=True)


if __name__ == "__main__":
    main()
