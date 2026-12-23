# Does the face stay the same?

Nine public-domain photos, shrunk to a quarter of their size twice, cleanly and as heavily compressed JPEGs, then
enlarged back 4×. Each face is compared with the one in the original.

| Method | Face distance, clean | Compressed | All 18 | SSIM | PSNR |
|---|---|---|---|---|---|
| Kandinsky ImageSR 2.0, OpenRestore 1.0 | 0.401 | 0.478 | 0.440 | 0.644 | 24.80 |
| SeedVR2 7B, an earlier build | 0.463 | 0.577 | 0.520 | 0.649 | 24.92 |
| GFPGAN 1.4, over Upscayl's default | 0.588 | 0.670 | 0.629 | 0.671 | 24.85 |
| Upscayl, its default model | 0.540 | 0.743 | 0.641 | 0.673 | 24.87 |
| Upscayl, High Fidelity | 0.661 | 0.928 | 0.794 | 0.668 | 25.43 |
| Plain enlargement | 0.745 | 1.017 | 0.881 | 0.695 | 26.15 |

Face distance: lower is closer. SSIM and PSNR: higher is better, and they prefer the blur. Every picture's scores are in
[`scores.csv`](scores.csv).

The originals, the small copies and every output are in `faces-data.zip`, attached to the "Face comparison" release that
comes out with OpenRestore 1.0. To score them again:

```sh
swiftc -O faces.swift -o faces
python score.py faces-data
```

`faces` also makes side by side sheets: `./faces sheet.jpg Original=a.png Restored=b.png`. `gfpgan.py` is how GFPGAN was
run. CodeFormer and some of Upscayl's extra models are left out, because their licences are non-commercial or unclear.

## The pictures

All in the public domain, from Wikimedia Commons, reduced to 1200 pixels wide.

| | Picture | Photographer | Date |
|---|---|---|---|
| pd01 | [(still image) Pare Lorentz., (1935 - 1942).jpg](https://commons.wikimedia.org/wiki/File:(still_image)_Pare_Lorentz.,_(1935_-_1942).jpg) | Photographer uncredited; possibly Dorothea Lange. See flickr.com/photos/photohistorytimeline/4675043768 | between 1935 and 1942 |
| pd02 | [Centerville, California. School girls await evacuation bus. Evacuees of Japanese ancestry ](https://commons.wikimedia.org/wiki/File:Centerville,_California._School_girls_await_evacuation_bus._Evacuees_of_Japanese_ancestry_will_be_._._._-_NARA_-_537551.jpg) | Dorothea Lange | 9 May 1942 |
| pd03 | [Centerville, California. This youngster is awaiting evacuation bus. Evacuees of Japanese a](https://commons.wikimedia.org/wiki/File:Centerville,_California._This_youngster_is_awaiting_evacuation_bus._Evacuees_of_Japanese_ancestry_._._._-_NARA_-_537552.jpg) | Dorothea Lange | 9 May 1942 |
| pd04 | [Age 70, she came from near Greeley, Nebraska, with sister age 65, nephew age 30, and broth](https://commons.wikimedia.org/wiki/File:Age_70,_she_came_from_near_Greeley,_Nebraska,_with_sister_age_65,_nephew_age_30,_and_brother_age_68._-_NARA_-_521788.jpg) | Dorothea Lange | 11 April 1940 |
| pd05 | [Near Mission San Jose, California. Irrigator of Japanese ancestry on a farm, prior to evac](https://commons.wikimedia.org/wiki/File:Near_Mission_San_Jose,_California._Irrigator_of_Japanese_ancestry_on_a_farm,_prior_to_evacuation._-_NARA_-_537659.jpg) | Dorothea Lange | 28 May 1942 |
| pd06 | [So Long the Road.jpg](https://commons.wikimedia.org/wiki/File:So_Long_the_Road.jpg) | Dorothea Lange | 1937-06-01 |
| pd07 | [Strike leader in Kern County, California, 8b32699.jpg](https://commons.wikimedia.org/wiki/File:Strike_leader_in_Kern_County,_California,_8b32699.jpg) | Dorothea Lange | 1938-11 |
| pd08 | [Family portrait (I0052734).tif](https://commons.wikimedia.org/wiki/File:Family_portrait_(I0052734).tif) | Unknown; Archives of Ontario, William Hampden Tener fonds | between 1900 and 1910 |
| pd09 | [Family portrait (I0052748).tif](https://commons.wikimedia.org/wiki/File:Family_portrait_(I0052748).tif) | Unknown; Archives of Ontario, William Hampden Tener fonds | between 1900 and 1910 |
