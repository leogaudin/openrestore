"""Writes a small tile's values after each stage, for the Swift port's tests to compare against.
In 32-bit floats: in bfloat16 the order of operations alone moves results by several percent.

python -I reference.py <weights dir> <photo> <output dir>"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import mlx.core as mx
import numpy as np
from PIL import Image

from model import BAKED, SCALING, TIMESTEPS_X4, VAE, Transformer
from run import bicubic_matrix

weights, photo, out = sys.argv[1:]
os.makedirs(out, exist_ok=True)
tile = np.asarray(Image.open(photo).convert("RGB"), np.float32)[:64, :64] / 255
up = bicubic_matrix(64, 4)
big = np.einsum("ij,jkc,lk->ilc", up, tile, up, optimize=True).clip(0, 1).astype(np.float32)
raw = mx.load(os.path.join(weights, "flux1-schnell-vae.safetensors"))
vae = VAE({k: v.astype(mx.float32) for k, v in raw.items()})
dit = Transformer(mx.load(os.path.join(weights, "transformer-mlx-q4-convrot.safetensors")))
latent = vae.encode(mx.array(big[None] * 2 - 1)) * SCALING
t = TIMESTEPS_X4[0]
prediction = dit(latent, BAKED.index(t), mx.float32)
decoded = vae.decode((latent - t * prediction) / SCALING)
result = (mx.clip(decoded, -1, 1) + 1) * 0.5
for name, value in (("tile", tile), ("bicubic", big), ("latent", latent), ("prediction", prediction),
                    ("result", result)):
    np.asarray(value, np.float32).tofile(os.path.join(out, name + ".f32"))
