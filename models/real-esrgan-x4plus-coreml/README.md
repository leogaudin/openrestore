---
license: bsd-3-clause
library_name: coreml
pipeline_tag: image-to-image
tags: [coreml, super-resolution, macos]
---

# Real-ESRGAN x4plus for Core ML

[Real-ESRGAN](https://github.com/xinntao/Real-ESRGAN) x4plus converted to a Core ML package, as used by
OpenRestore for fast 4× enlargement.

- Input `image`: 1×3×256×256, RGB, 0 to 1.
- Output `upscaled`: 1×3×1024×1024, RGB, 0 to 1.
- 16-bit precision, macOS 15 or later.

The conversion script is `scripts/convert_fast_model.py` in the OpenRestore repository.

Real-ESRGAN is Copyright (c) 2021 Xintao Wang, BSD-3-Clause (`LICENSE`).
