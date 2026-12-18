---
license: apache-2.0
base_model: ByteDance-Seed/SeedVR2-7B
base_model_relation: quantized
library_name: mlx
pipeline_tag: image-to-image
tags: [mlx, mlx-swift, super-resolution, photo-restoration, macos, seedvr2]
---

# SeedVR2 7B, 4-bit, for MLX Swift

The model files used by OpenRestore, a Mac app that restores and
enlarges photos on the computer itself.

| File | What it is |
| :--- | :--- |
| `transformer/0.safetensors`, `1.safetensors`, `2.safetensors` | The 7B transformer, 4-bit (group size 64) |
| `vae/0.safetensors` | The video autoencoder, with its attention layers in 4-bit |
| `pos_emb.safetensors` | The embedding of the fixed prompt the model was trained with, 58 × 5120 |

The weights are unchanged from
[AbstractFramework/seedvr2-7b-4bit](https://huggingface.co/AbstractFramework/seedvr2-7b-4bit) (the `mlx-gen`
layout), kept here at a fixed revision so that the app does not depend on someone else's repository.

## Credits

- [SeedVR2](https://huggingface.co/ByteDance-Seed/SeedVR2-7B) by ByteDance Seed, Apache-2.0 (`LICENSE`).
- The 4-bit MLX conversion by AbstractFramework, and the prompt embedding from
  [mlx-gen](https://github.com/lpalbou/mlx-gen), MIT.
