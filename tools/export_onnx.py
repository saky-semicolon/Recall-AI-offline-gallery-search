"""Converts Apple's MobileCLIP2-S2 weights to ONNX.

PyTorch is only needed for this step. The result is compared with the original
network, so a faulty conversion stops the build.
"""
import json

import numpy as np
import onnx
import onnxruntime as ort
import open_clip
import torch
from onnx import TensorProto, helper, numpy_helper
from safetensors.torch import load_file
from timm.utils import reparameterize_model


def export(weights: str, config: str, vision: str, text: str) -> None:
    with open(config) as file:
        settings = json.load(file)["model_cfg"]
    settings.pop("custom_text")
    model = open_clip.model.CustomTextCLIP(**settings)
    model.load_state_dict(load_file(weights), strict=True)
    model = reparameterize_model(model.eval())

    pixels = torch.rand(2, 3, 256, 256, generator=torch.Generator().manual_seed(0))
    tokens = torch.zeros(2, 77, dtype=torch.int64)
    tokens[:, 0], tokens[:, 1], tokens[:, 2] = 49406, 1929, 49407
    for module, example, target, source, result in (
        (model.visual, pixels, vision, "pixel_values", "image_embeds"),
        (model.text, tokens, text, "input_ids", "text_embeds"),
    ):
        with torch.no_grad():
            expected = module(example).numpy()
            torch.onnx.export(
                module, (example,), target, input_names=[source], output_names=[result],
                dynamic_axes={source: {0: "batch"}, result: {0: "batch"}},
                opset_version=17, dynamo=False)
        actual = ort.InferenceSession(target).run(None, {source: example.numpy()})[0]
        error = float(np.abs(actual - expected).max())
        if error > 1e-4:
            raise SystemExit(f"{target} differs from the original by {error}")


def halve_weights(source: str, target: str) -> None:
    """Stores weights as FP16 and expands them when the model loads.

    The arithmetic stays in FP32, which was a third faster than an FP16 graph
    on a desktop CPU and cannot overflow.
    """
    model = onnx.load(source)
    graph = model.graph
    nodes, initializers = [], []
    for init in graph.initializer:
        if init.data_type != TensorProto.FLOAT or np.prod(init.dims) < 64:
            initializers.append(init)
            continue
        half = init.name + "_fp16"
        array = numpy_helper.to_array(init)
        if np.abs(array).max() > 65504:
            raise SystemExit(f"{init.name} does not fit in FP16")
        initializers.append(numpy_helper.from_array(array.astype(np.float16), half))
        nodes.append(helper.make_node("Cast", [half], [init.name], to=TensorProto.FLOAT,
                                      name=init.name + "_expand"))
    original = list(graph.node)
    del graph.initializer[:], graph.node[:]
    graph.initializer.extend(initializers)
    graph.node.extend(nodes + original)
    onnx.checker.check_model(model)
    onnx.save(model, target)
