"""Kandinsky ImageSR 2.0 in MLX: the baked transformer and the FLUX VAE.

Follows kandinsky-image-sr 1.1.1 and diffusers' Kandinsky5 modules (both checked by verify.py).
Weights: typealias/Kandinsky-ImageSR-2.0-MLX."""
import math

import mlx.core as mx

TIMESTEPS_X4 = (0.17, 0.1885, 0.207, 0.2255, 0.244, 0.278, 0.312, 0.346, 0.38)  # Creativity 0..8
BAKED = (0.005, 0.01, 0.015, 0.02, 0.025, 0.035, 0.05, 0.07, 0.086, 0.10, 0.118, 0.134, 0.15, 0.17, 0.18,
         0.1885, 0.207, 0.21, 0.2255, 0.244, 0.27, 0.278, 0.30, 0.312, 0.346, 0.38)
SCALING = 0.3611


def hadamard(n=256):
    """The regular Hadamard matrix ConvRot rotates weight rows with: H4 Kronecker itself, orthonormal."""
    h4 = mx.array([[1, 1, 1, -1], [1, 1, -1, 1], [1, -1, 1, 1], [-1, 1, 1, 1]], dtype=mx.float32)
    h = mx.array([[1.0]])
    while h.shape[0] < n:
        size = h.shape[0] * 4
        h = (h[:, None, :, None] * h4[None, :, None, :]).reshape(size, size)
    return h / math.sqrt(n)


def silu(x):
    return x * mx.sigmoid(x)


class Transformer:
    def __init__(self, w, blocks=50, head_dim=128, axes=(32, 48, 48), patch_channels=16):
        self.w, self.blocks, self.head_dim, self.axes, self.channels = w, blocks, head_dim, axes, patch_channels
        self.h = hadamard() if "convrot_groupsize" in w else None

    def linear(self, x, name):
        w = self.w
        weight, dtype = w[name + ".weight"], x.dtype
        if name + ".scales" in w:
            n = self.h.shape[0]
            x = (x.astype(mx.float32).reshape(*x.shape[:-1], -1, n) @ self.h).reshape(x.shape).astype(dtype)
            scales = w[name + ".scales"]
            bits = weight.shape[1] * 32 // (scales.shape[1] * 64)  # 3 or 4, from the packed width
            y = mx.quantized_matmul(x, weight, scales, w[name + ".biases"], group_size=64, bits=bits)
        else:
            y = x @ weight.T.astype(dtype)
        if name + ".bias" in w:
            y = y + w[name + ".bias"]
        return y.astype(dtype)

    def rope(self, height, width):
        def freqs(dim):
            return mx.exp(-math.log(10000.0) * mx.arange(dim // 2).astype(mx.float32) / (dim // 2))

        t = mx.zeros((height, width, self.axes[0] // 2))
        h = mx.broadcast_to(mx.outer(mx.arange(height), freqs(self.axes[1]))[:, None], (height, width, self.axes[1] // 2))
        w = mx.broadcast_to(mx.outer(mx.arange(width), freqs(self.axes[2]))[None], (height, width, self.axes[2] // 2))
        a = mx.concatenate([t, h, w], axis=-1).reshape(1, height * width, 1, -1)
        return mx.cos(a), mx.sin(a)

    def attention(self, x, name, cos, sin):
        b, n, c = x.shape
        heads = c // self.head_dim

        def split(part):
            return self.linear(x, f"{name}.{part}").reshape(b, n, heads, self.head_dim)

        def rotate(q, scale):
            q = q.astype(mx.float32)
            q = q / mx.sqrt(mx.mean(q * q, axis=-1, keepdims=True) + 1e-8) * scale.astype(mx.float32)
            a, z = q[..., 0::2], q[..., 1::2]
            out = mx.stack([cos * a - sin * z, sin * a + cos * z], axis=-1)
            return out.reshape(b, n, heads, self.head_dim).astype(x.dtype).transpose(0, 2, 1, 3)

        q = rotate(split("to_query"), self.w[f"{name}.query_norm.weight"])
        k = rotate(split("to_key"), self.w[f"{name}.key_norm.weight"])
        v = split("to_value").transpose(0, 2, 1, 3)
        out = mx.fast.scaled_dot_product_attention(q, k, v, scale=self.head_dim**-0.5)
        return self.linear(out.transpose(0, 2, 1, 3).reshape(b, n, c), f"{name}.out_layer")

    @staticmethod
    def modulated(x, shift, scale):
        normed = mx.fast.layer_norm(x.astype(mx.float32), None, None, 1e-5)
        return (normed * (scale.astype(mx.float32) + 1) + shift.astype(mx.float32)).astype(x.dtype)

    @staticmethod
    def gated(x, gate, y):
        return (x.astype(mx.float32) + gate.astype(mx.float32) * y.astype(mx.float32)).astype(x.dtype)

    def __call__(self, latent, timestep_index, dtype=mx.bfloat16):
        """latent: (B, H, W, C) -> prediction of the same shape."""
        b, height, width, c = latent.shape
        h, w_ = height // 2, width // 2
        x = latent.reshape(b, h, 2, w_, 2, c).transpose(0, 1, 3, 2, 4, 5).reshape(b, h * w_, 4 * c)
        x = self.linear(x.astype(dtype), "visual_embeddings.in_layer")
        cos, sin = self.rope(h, w_)
        for i in range(self.blocks):
            p = f"visual_transformer_blocks.{i}"
            table = self.w[f"{p}.visual_modulation_table"][timestep_index][None, None]
            sa_shift, sa_scale, sa_gate, ff_shift, ff_scale, ff_gate = mx.split(table, 6, axis=-1)
            y = self.attention(self.modulated(x, sa_shift, sa_scale), f"{p}.self_attention", cos, sin)
            x = self.gated(x, sa_gate, y)
            x = (x.astype(mx.float32) + self.w[f"{p}.xattn_bias_table"][timestep_index]).astype(dtype)
            y = self.linear(self.modulated(x, ff_shift, ff_scale), f"{p}.feed_forward.in_layer")
            y = self.linear(gelu(y), f"{p}.feed_forward.out_layer")
            x = self.gated(x, ff_gate, y)
            mx.eval(x)
        time = self.w["time_embed_table"][timestep_index][None]
        mod = silu(time) @ self.w["out_layer.modulation.out_layer.weight"].T + self.w["out_layer.modulation.out_layer.bias"]
        shift, scale = mx.split(mod[:, None], 2, axis=-1)
        x = self.linear(self.modulated(x, shift, scale), "out_layer.out_layer")
        # Each token holds (C, 1, 2, 2): channel first, unlike the input patches.
        return x.reshape(b, h, w_, c, 2, 2).transpose(0, 1, 4, 2, 5, 3).reshape(b, height, width, c)


def gelu(x):
    f = x.astype(mx.float32)
    return (f * 0.5 * (1 + mx.erf(f / math.sqrt(2)))).astype(x.dtype)


class VAE:
    """FLUX.1 AutoencoderKL, channels last."""

    def __init__(self, w):
        self.w = {k: (v.transpose(0, 2, 3, 1) if v.ndim == 4 else v) for k, v in w.items()}

    def conv(self, x, name, stride=1, padding=1):
        w = self.w[name + ".weight"]
        return mx.conv2d(x, w, stride=stride, padding=0 if w.shape[1] == 1 else padding) + self.w[name + ".bias"]

    def norm(self, x, name):
        b, h, w, c = x.shape
        g = x.astype(mx.float32).reshape(b, h * w, 32, c // 32)
        mean = g.mean(axis=(1, 3), keepdims=True)
        var = ((g - mean) ** 2).mean(axis=(1, 3), keepdims=True)
        g = ((g - mean) / mx.sqrt(var + 1e-6)).reshape(b, h, w, c)
        return (g * self.w[name + ".weight"].astype(mx.float32) + self.w[name + ".bias"].astype(mx.float32)).astype(x.dtype)

    def resnet(self, x, p):
        y = self.conv(silu(self.norm(x, p + ".norm1")), p + ".conv1")
        y = self.conv(silu(self.norm(y, p + ".norm2")), p + ".conv2")
        if p + ".conv_shortcut.weight" in self.w:
            x = self.conv(x, p + ".conv_shortcut")
        out = x + y
        mx.eval(out)
        return out

    def mid(self, x, side):
        x = self.resnet(x, f"{side}.mid_block.resnets.0")
        p = f"{side}.mid_block.attentions.0"
        b, h, w, c = x.shape
        g = self.norm(x, p + ".group_norm").reshape(b, h * w, c)

        def lin(t, name):
            return t @ self.w[f"{p}.{name}.weight"].T + self.w[f"{p}.{name}.bias"]

        q, k, v = (lin(g, n)[:, None] for n in ("to_q", "to_k", "to_v"))
        y = mx.fast.scaled_dot_product_attention(q, k, v, scale=c**-0.5)[:, 0]
        x = x + lin(y, "to_out.0").reshape(b, h, w, c)
        return self.resnet(x, f"{side}.mid_block.resnets.1")

    def encode(self, pixels):
        """pixels in [-1, 1], (B, H, W, 3) -> latent mean (B, H/8, W/8, 16)."""
        x = self.conv(pixels, "encoder.conv_in")
        for i in range(4):
            p = f"encoder.down_blocks.{i}"
            for j in range(2):
                x = self.resnet(x, f"{p}.resnets.{j}")
            if i < 3:
                x = self.conv(mx.pad(x, [(0, 0), (0, 1), (0, 1), (0, 0)]), f"{p}.downsamplers.0.conv", 2, 0)
        x = self.mid(x, "encoder")
        return self.conv(silu(self.norm(x, "encoder.conv_norm_out")), "encoder.conv_out")[..., :16]

    def decode(self, latent):
        x = self.mid(self.conv(latent, "decoder.conv_in"), "decoder")
        for i in range(4):
            p = f"decoder.up_blocks.{i}"
            for j in range(3):
                x = self.resnet(x, f"{p}.resnets.{j}")
            if i < 3:
                x = mx.repeat(mx.repeat(x, 2, axis=1), 2, axis=2)
                x = self.conv(x, f"{p}.upsamplers.0.conv")
        return self.conv(silu(self.norm(x, "decoder.conv_norm_out")), "decoder.conv_out")
