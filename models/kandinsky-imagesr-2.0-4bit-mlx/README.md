---
license: mit
base_model: kandinskylab/Kandinsky-ImageSR-2.0
base_model_relation: quantized
library_name: mlx
pipeline_tag: image-to-image
tags: [mlx, mlx-swift, super-resolution, photo-restoration, macos]
---

# Kandinsky ImageSR 2.0, 4-bit, for MLX Swift

The model files used by OpenRestore, a Mac app that restores and
enlarges photos on the computer itself.

| File | What it is | License |
| :--- | :--- | :--- |
| `transformer-mlx-q4-convrot.safetensors` | The transformer, 4-bit with Hadamard pre-rotation | MIT |
| `flux1-schnell-vae.safetensors` | The FLUX.1-schnell autoencoder | Apache-2.0 |

## Credits

- [Kandinsky ImageSR 2.0](https://huggingface.co/kandinskylab/Kandinsky-ImageSR-2.0) by Kandinsky Lab, MIT
  (`LICENSE`).
- The 4-bit MLX conversion by
  [typealias](https://huggingface.co/typealias/Kandinsky-ImageSR-2.0-MLX), MIT. These files are unchanged.
- The autoencoder is from [FLUX.1-schnell](https://huggingface.co/black-forest-labs/FLUX.1-schnell) by Black
  Forest Labs, Apache-2.0 (`LICENSE-APACHE-2.0`).
