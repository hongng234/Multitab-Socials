"""Convert the SFace face-recognition model (OpenCV Zoo, Apache-2.0) to Core ML.

Input  "data": float32 [1, 3, 112, 112], RGB, values 0-255, face aligned to the
               ArcFace 5-point template.
Output "fc1":  float32 [1, 128] face embedding (compare with cosine similarity).

Usage: python convert_face_model.py <out.mlmodel> [<sface.onnx>]
"""
import hashlib
import sys
import urllib.request

import numpy as np
import onnx
import torch
import coremltools as ct
from coremltools.models.neural_network import quantization_utils
from onnx2torch import convert

URL = ("https://media.githubusercontent.com/media/opencv/opencv_zoo/main/models/"
       "face_recognition_sface/face_recognition_sface_2021dec.onnx")
SHA256 = "0ba9fbfa01b5270c96627c4ef784da859931e02f04419c829e83484087c34e79"


def main():
    out = sys.argv[1]
    src = sys.argv[2] if len(sys.argv) > 2 else None
    if src is None:
        src = "sface.onnx"
        urllib.request.urlretrieve(URL, src)
    digest = hashlib.sha256(open(src, "rb").read()).hexdigest()
    if digest != SHA256:
        sys.exit(f"unexpected model checksum {digest}")

    model = convert(onnx.load(src)).eval()
    example = torch.rand(1, 3, 112, 112) * 255
    traced = torch.jit.trace(model, example)
    with torch.no_grad():
        ref = model(example).numpy()

    ml = ct.convert(
        traced,
        inputs=[ct.TensorType(name="data", shape=(1, 3, 112, 112), dtype=np.float32)],
        outputs=[ct.TensorType(name="fc1")],
        convert_to="neuralnetwork",
        minimum_deployment_target=ct.target.iOS14,
    )
    ml = quantization_utils.quantize_weights(ml, nbits=16)
    ml.short_description = "SFace face embedding (OpenCV Zoo, Apache-2.0)"
    ml.save(out)
    print("saved", out, "reference norm", float(np.linalg.norm(ref)))


if __name__ == "__main__":
    main()
