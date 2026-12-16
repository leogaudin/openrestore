"""Checks model.py against the reference: python -I verify.py <dir holding kandinsky_image_sr/> <weights dir>
1. transformer and VAE against diffusers on CPU, 2. dequantized 4-bit weights against the BF16 originals."""
import json
import os
import struct
import sys
import urllib.request

import numpy as np

sys.path[:0] = [os.path.dirname(os.path.abspath(__file__)), sys.argv[1]]
import mlx.core as mx
import torch
from diffusers import AutoencoderKL
from kandinsky_image_sr.baked_transformer import KandinskyImageSRBakedTransformer3DModel

from model import VAE, Transformer, hadamard

WEIGHTS = sys.argv[2]
torch.manual_seed(0)


def to_mx(t):
    return mx.array(t.detach().float().numpy())


def report(name, mine, ref, limit):
    err = float(np.abs(mine - ref).max() / np.abs(ref).max())
    print(f"{name}: max error {err:.2e} of the reference's range", "OK" if err < limit else "FAIL")


# Tiny random transformer, same code paths.
ref = KandinskyImageSRBakedTransformer3DModel(model_dim=256, ff_dim=512, time_dim=64, num_visual_blocks=3,
                                              axes_dims=(16, 24, 24), baked_timesteps=(0.1, 0.2),
                                              baked_latent_size=16).eval()
with torch.no_grad():
    for p in ref.parameters():
        p.copy_(torch.randn_like(p) * 0.05)
    for b in ref.buffers():
        if b.dtype.is_floating_point and b.ndim == 2:
            b.copy_(torch.randn_like(b.float()) * 0.05)
    ref.float()
    w = {k: to_mx(v) for k, v in ref.state_dict().items()}
    for i, block in enumerate(ref.visual_transformer_blocks):
        attention, _, ff = block.visual_modulation(ref.time_embed_table).chunk(3, dim=-1)
        w[f"visual_transformer_blocks.{i}.visual_modulation_table"] = to_mx(torch.cat((attention, ff), -1))
    x = torch.randn(1, 1, 16, 16, 16)
    pos = (torch.arange(1), torch.arange(8), torch.arange(8))
    # apply_rotary in diffusers casts to bfloat16, so the reference itself is only that precise.
    want = ref(x, None, torch.tensor([200.0]), None, pos, None, return_dict=False)[:, 0].numpy()
got = Transformer(w, blocks=3, head_dim=64, axes=(16, 24, 24))(to_mx(x[:, 0]), 1, mx.float32)
report("transformer", np.array(got), want, 2e-2)

# The VAE, with its real weights.
raw = mx.load(os.path.join(WEIGHTS, "flux1-schnell-vae.safetensors"))
vae = AutoencoderKL(block_out_channels=(128, 256, 512, 512), down_block_types=("DownEncoderBlock2D",) * 4,
                    up_block_types=("UpDecoderBlock2D",) * 4, latent_channels=16, layers_per_block=2,
                    use_quant_conv=False, use_post_quant_conv=False).eval()
vae.load_state_dict({k: torch.from_numpy(np.array(v.astype(mx.float32))) for k, v in raw.items()})
mine = VAE({k: v.astype(mx.float32) for k, v in raw.items()})
with torch.no_grad():
    px = torch.rand(1, 3, 128, 128) * 2 - 1
    z = vae.encode(px).latent_dist.mode()
    out = vae.decode(z).sample
report("VAE encode", np.array(mine.encode(to_mx(px.permute(0, 2, 3, 1)))), z.permute(0, 2, 3, 1).numpy(), 1e-3)
report("VAE decode", np.array(mine.decode(to_mx(z.permute(0, 2, 3, 1)))), out.permute(0, 2, 3, 1).numpy(), 1e-3)

# A few weights, fetched one by one from the BF16 original.
URL = "https://huggingface.co/kandinskylab/Kandinsky-ImageSR-2.0/resolve/main/transformer/diffusion_pytorch_model.safetensors"


def fetch(a, b):
    return urllib.request.urlopen(urllib.request.Request(URL, headers={"Range": f"bytes={a}-{b}"})).read()


n = struct.unpack("<Q", fetch(0, 7))[0]
header = json.loads(fetch(8, 7 + n))
q4 = mx.load(os.path.join(WEIGHTS, "transformer-mlx-q4-convrot.safetensors"))
h = hadamard()
for name in ("visual_transformer_blocks.0.self_attention.to_query", "visual_transformer_blocks.25.self_attention.out_layer",
             "visual_transformer_blocks.49.feed_forward.in_layer"):
    info = header[name + ".weight"]
    a, b = info["data_offsets"]
    data = bytearray(fetch(8 + n + a, 8 + n + b - 1))
    want = torch.frombuffer(data, dtype=torch.bfloat16).reshape(info["shape"]).float().numpy()
    rotated = mx.dequantize(q4[name + ".weight"], q4[name + ".scales"], q4[name + ".biases"], group_size=64, bits=4)
    for label, got in (("unrotated", rotated.astype(mx.float32).reshape(want.shape[0], -1, 256) @ h),
                       ("as stored", rotated)):
        got = np.array(got.astype(mx.float32)).reshape(want.shape)
        print(f"{name} {label}: relative error {np.linalg.norm(got - want) / np.linalg.norm(want):.3f}")
