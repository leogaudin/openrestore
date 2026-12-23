"""Scores every method on the 18 small pictures against the originals, and writes scores.csv.

    swiftc -O faces.swift -o faces
    python score.py <data folder>      # needs numpy and pillow

Face distance: how far each face is from the real one, by Vision's image feature print. Lower is closer.
SSIM and PSNR: on luma, with the usual 11 x 11 Gaussian window. Higher is better."""
import csv
import subprocess
import sys
from pathlib import Path

import numpy as np
from PIL import Image

HERE = Path(__file__).parent
METHODS = ["plain-enlargement", "upscayl-default", "upscayl-high-fidelity", "gfpgan-1.4", "seedvr2-7b",
           "kandinsky-earlier-build", "kandinsky-1.0.0"]


def blur(x):
    k = np.exp(-(np.arange(11) - 5) ** 2 / (2 * 1.5 ** 2))
    k /= k.sum()
    for axis in (0, 1):
        x = np.apply_along_axis(lambda r: np.convolve(r, k, "valid"), axis, x)
    return x


def ssim(a, b):
    c1, c2 = (0.01 * 255) ** 2, (0.03 * 255) ** 2
    ma, mb = blur(a), blur(b)
    va, vb, cov = blur(a * a) - ma ** 2, blur(b * b) - mb ** 2, blur(a * b) - ma * mb
    return float(((2 * ma * mb + c1) * (2 * cov + c2) / ((ma ** 2 + mb ** 2 + c1) * (va + vb + c2))).mean())


def luma(path, size=None):
    image = Image.open(path).convert("L")
    return np.asarray(image.resize(size, Image.LANCZOS) if size else image, float)


def main(data):
    rows = []
    for kind in ("clean", "compressed"):
        for original in sorted((data / "originals").glob("*.png")):
            results = {m: data / "outputs" / kind / m / original.name for m in METHODS}
            words = subprocess.run([HERE / "faces", "--distance", f"original={original}",
                                    *(f"{m}={p}" for m, p in results.items())],
                                   capture_output=True, text=True, check=True).stdout.split()
            distance = dict(zip(words[::2], words[1::2]))
            truth = luma(original)
            for method, path in results.items():
                image = luma(path, truth.shape[::-1])
                psnr = 10 * np.log10(255 ** 2 / ((truth - image) ** 2).mean())
                rows.append([original.stem, kind, method, distance[method], f"{ssim(truth, image):.3f}", f"{psnr:.2f}"])
    with open(HERE / "scores.csv", "w", newline="") as f:
        csv.writer(f, lineterminator="\n").writerows([["picture", "copy", "method", "face distance", "ssim", "psnr"], *rows])

    print(f"{'':24}{'clean':>8}{'compr.':>8}{'all':>8}{'ssim':>8}{'psnr':>8}")
    for method in METHODS:
        mine = [r for r in rows if r[2] == method]
        mean = lambda column, kind=None: np.mean([float(r[column]) for r in mine if kind in (None, r[1])])
        print(f"{method:24}{mean(3, 'clean'):8.3f}{mean(3, 'compressed'):8.3f}{mean(3):8.3f}{mean(4):8.3f}{mean(5):8.2f}")


main(Path(sys.argv[1]))
