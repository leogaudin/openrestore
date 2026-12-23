"""GFPGAN 1.4 on the 18 small pictures, the usual way: faces found, aligned at 512 pixels, restored, and pasted back
over the 4x enlargement Upscayl's default model gives.

    python gfpgan.py <data folder> <folder with GFPGANv1.4.pth>      # needs torch, opencv-python, spandrel and facexlib"""
import sys
from pathlib import Path

import cv2
import torch
from facexlib.utils.face_restoration_helper import FaceRestoreHelper
from spandrel import ModelLoader

data, weights = Path(sys.argv[1]), Path(sys.argv[2])
device = "mps" if torch.backends.mps.is_available() else "cpu"
model = ModelLoader(device="cpu").load_from_file(str(weights / "GFPGANv1.4.pth")).model.eval().to(device)
helper = FaceRestoreHelper(4, face_size=512, crop_ratio=(1, 1), det_model="retinaface_resnet50", save_ext="png",
                           use_parse=True, device="cpu", model_rootpath=str(weights))

for kind in ("clean", "compressed"):
    out = data / "outputs" / kind / "gfpgan-1.4"
    out.mkdir(parents=True, exist_ok=True)
    for small in sorted((data / "inputs" / kind).glob("*.jpg")):
        background = cv2.imread(str(data / "outputs" / kind / "upscayl-default" / f"{small.stem}.png"))
        helper.clean_all()
        helper.read_image(cv2.imread(str(small)))
        count = helper.get_face_landmarks_5(only_center_face=False, resize=640, eye_dist_threshold=5)
        helper.align_warp_face()
        for face in helper.cropped_faces:
            x = torch.from_numpy(face[:, :, ::-1].copy()).permute(2, 0, 1).float()[None] / 127.5 - 1
            with torch.no_grad():
                y = model(x.to(device))
            y = (y[0] if isinstance(y, (tuple, list)) else y)[0].float().cpu()
            y = ((y.clamp(-1, 1) + 1) * 127.5).round().byte().permute(1, 2, 0).numpy()[:, :, ::-1]
            helper.add_restored_face(y.copy())
        helper.get_inverse_affine(None)
        result = helper.paste_faces_to_input_image(upsample_img=background) if count else background
        cv2.imwrite(str(out / f"{small.stem}.png"), result)
        print(kind, small.stem, "faces:", count, flush=True)
