<div align="center">

<img src="App/OpenRestore/Assets.xcassets/AppIcon.appiconset/icon-256.png" alt="OpenRestore" width="128" height="128">

# OpenRestore

### Restore and enlarge old photos on your Mac. Nothing is uploaded.

[![License: AGPL v3](https://img.shields.io/badge/license-AGPL_v3-blue.svg)](LICENSE)
[![CI](https://github.com/leogaudin/openrestore/actions/workflows/ci.yml/badge.svg)](https://github.com/leogaudin/openrestore/actions/workflows/ci.yml)

</div>

OpenRestore sharpens and enlarges old, small or badly compressed photos up to 4×, with open models that run on your
Mac. Version 1.0 is on its way to the Mac App Store.

- **Private.** Photos never leave the Mac. The internet is used only to download a model.
- **Compare before you keep.** Slide between the original and the result, or try one area before a long restore.
- **Faded colours put right.** Takes the pink out of old colour prints, at once and without AI.
- **Whole folders.** Restore every photo of a folder while you do something else. If it's interrupted, it picks up where it stopped.
- **Originals are never changed**, and nothing already on disk is replaced.
- **Your formats.** JPEG, PNG, TIFF and HEIC, up to 16 bits a colour, with the original's metadata and colour profile.

## Models

| Model | Download | Good for |
|---|---|---|
| **Kandinsky** (recommended) | 2.4 GB | Faces and fine detail. A Creativity setting goes from closest to the original to more invented detail. |
| SeedVR2 7B | 5.1 GB | Sharp, natural faces. Slower, and weaker on low-quality photos. 16 GB of memory is better. |
| Real-ESRGAN | 34 MB | Seconds a photo. Best without faces. |

Kandinsky also comes in two smaller, experimental downloads.

These models redraw detail that the photo no longer holds, so a face can come out slightly different, above all when
it is only a few pixels wide. They don't remove scratches or dust, and the grain of
textured paper gets sharper with the rest. They can't rescue a very blurred photo.

## Requirements

An Apple silicon Mac with macOS 15 or later. 8 GB of memory is enough; more is faster.

## Build it

You need Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
make project   # then open App/OpenRestore.xcodeproj
make test
```

A build from source has everything unlocked. The App Store version is free up to 1600 pixels on the long side, one
photo at a time; Pro, paid once, adds full size and folders.

`OpenRestoreKit` is the logic, as a Swift package, with a command-line tool, `openrestore-cli`. `App` is the Mac app.
`bench` holds the model comparisons, and `site` the website and its articles.

## Licence

[AGPL-3.0-only](LICENSE). The models have licences of their own: see [NOTICE](NOTICE). The name and icon are not part of the
licence: see [TRADEMARK.md](TRADEMARK.md).

[Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [Privacy policy](PRIVACY.md)
