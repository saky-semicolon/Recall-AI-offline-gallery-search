"""Weight-only INT8 quantisation with one scale per channel.

Large float weights are stored as INT8 and expanded by a DequantizeLinear node
when ONNX Runtime loads the model. Activations stay in floating point, so this
shrinks the file about fourfold with almost no loss. The INT8 files published
with the ONNX export also quantise activations, which costs a lot of accuracy;
see docs/MODEL_EVALUATION.md.
"""
import numpy as np
import onnx
from onnx import helper, numpy_helper, TensorProto


def quantize_weights(source: str, target: str, min_elements: int = 4096) -> None:
    model = onnx.load(source)
    graph = model.graph
    uses = {}
    for node in graph.node:
        for i, name in enumerate(node.input):
            uses.setdefault(name, []).append((node, i))

    nodes, initializers = [], []
    for init in graph.initializer:
        users = uses.get(init.name, [])
        array = numpy_helper.to_array(init) if init.data_type == TensorProto.FLOAT else None
        ops = {node.op_type for node, _ in users}
        if array is None or array.ndim < 2 or array.size < min_elements or not ops <= {
            "MatMul", "Gemm", "Gather", "Conv"}:
            initializers.append(init)
            continue
        # One scale per embedding row, per convolution filter, or per output.
        axis = 0 if ops & {"Gather", "Conv"} else array.ndim - 1
        others = tuple(i for i in range(array.ndim) if i != axis)
        scale = np.abs(array).max(axis=others) / 127
        scale = np.where(scale == 0, 1, scale).astype(np.float32)
        shape = [1] * array.ndim
        shape[axis] = -1
        packed = np.clip(np.round(array / scale.reshape(shape)), -127, 127).astype(np.int8)
        q, s = init.name + "_int8", init.name + "_scale"
        initializers += [numpy_helper.from_array(packed, q), numpy_helper.from_array(scale, s)]
        nodes.append(helper.make_node("DequantizeLinear", [q, s], [init.name],
                                      name=init.name + "_expand", axis=axis))
    del graph.initializer[:]
    graph.initializer.extend(initializers)
    original = list(graph.node)
    del graph.node[:]
    graph.node.extend(nodes + original)
    onnx.checker.check_model(model)
    onnx.save(model, target)
