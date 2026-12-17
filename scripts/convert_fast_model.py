"""Converts Real-ESRGAN x4plus (BSD-3-Clause, github.com/xinntao/Real-ESRGAN) to Core ML.

python convert_fast_model.py RealESRGAN_x4plus.pth RealESRGAN-x4plus.mlpackage
Needs torch and coremltools. The model takes a 1x3x256x256 RGB tile in 0...1 and returns 1x3x1024x1024."""
import sys

import coremltools as ct
import numpy as np
import torch
from torch import nn
from torch.nn import functional as F

TILE = 256


class Dense(nn.Module):
    def __init__(self, n=64, g=32):
        super().__init__()
        for i in range(1, 6):
            setattr(self, f"conv{i}", nn.Conv2d(n + (i - 1) * g, g if i < 5 else n, 3, 1, 1))

    def forward(self, x):
        seen = [x]
        for i in range(1, 5):
            seen.append(F.leaky_relu(getattr(self, f"conv{i}")(torch.cat(seen, 1)), 0.2))
        return x + 0.2 * self.conv5(torch.cat(seen, 1))


class Block(nn.Module):
    def __init__(self):
        super().__init__()
        self.rdb1, self.rdb2, self.rdb3 = Dense(), Dense(), Dense()

    def forward(self, x):
        return x + 0.2 * self.rdb3(self.rdb2(self.rdb1(x)))


class RRDBNet(nn.Module):
    def __init__(self):
        super().__init__()
        self.conv_first = nn.Conv2d(3, 64, 3, 1, 1)
        self.body = nn.Sequential(*[Block() for _ in range(23)])
        for name in ("conv_body", "conv_up1", "conv_up2", "conv_hr"):
            setattr(self, name, nn.Conv2d(64, 64, 3, 1, 1))
        self.conv_last = nn.Conv2d(64, 3, 3, 1, 1)

    def forward(self, x):
        x = self.conv_first(x)
        x = x + self.conv_body(self.body(x))
        for conv in (self.conv_up1, self.conv_up2):
            x = F.leaky_relu(conv(F.interpolate(x, scale_factor=2.0, mode="nearest")), 0.2)
        return torch.clamp(self.conv_last(F.leaky_relu(self.conv_hr(x), 0.2)), 0, 1)


weights, out = sys.argv[1], sys.argv[2]
model = RRDBNet()
model.load_state_dict(torch.load(weights, map_location="cpu", weights_only=True)["params_ema"])
traced = torch.jit.trace(model.eval(), torch.rand(1, 3, TILE, TILE))
converted = ct.convert(traced, inputs=[ct.TensorType(name="image", shape=(1, 3, TILE, TILE), dtype=np.float32)],
                       outputs=[ct.TensorType(name="upscaled", dtype=np.float32)],
                       minimum_deployment_target=ct.target.macOS15, compute_precision=ct.precision.FLOAT16)
converted.license = "BSD-3-Clause, Copyright (c) 2021 Xintao Wang"
converted.save(out)
