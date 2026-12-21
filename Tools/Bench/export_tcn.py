"""Export causal Conv1d as 1xK Core ML convolutions and verify numeric parity."""
import sys
import coremltools as ct
from coremltools.models import datatypes
from coremltools.models.neural_network import NeuralNetworkBuilder
import numpy as np
import torch

net = torch.jit.load(sys.argv[1]).eval()
params = net.state_dict()
builder = NeuralNetworkBuilder([("history", datatypes.Array(36, 1, 17))],
                               [("residual", datatypes.Array(2, 1, 1))])
name = "history"
for i, dilation in enumerate([1, 2, 4, 8, 1]):
    w = params[f"{2*i}.weight"].numpy()
    b = params[f"{2*i}.bias"].numpy()
    out = f"conv{i}" if i < 4 else "residual"
    builder.add_convolution(out, w.shape[1], w.shape[0], 1, w.shape[2], 1, 1,
                            "valid", 1, w.transpose(2, 1, 0)[None], b, True,
                            input_name=name, output_name=out, dilation_factors=[1, dilation])
    name = out
    if i < 4:
        name = f"relu{i}"
        builder.add_activation(name, "RELU", out, name)
for feature in [builder.spec.description.input[0], builder.spec.description.output[0]]:
    feature.type.multiArrayType.dataType = ct.proto.FeatureTypes_pb2.ArrayFeatureType.FLOAT32
model = ct.models.MLModel(builder.spec, compute_units=ct.ComputeUnit.CPU_ONLY)
rng = np.random.default_rng(26)
errors = []
for x in rng.uniform(-1, 1, size=(16, 36, 1, 17)).astype("float32"):
    expected = net(torch.from_numpy(x.reshape(1, 36, 17))).detach().numpy().flatten()
    actual = model.predict({"history": x})["residual"].flatten()
    errors.append(float(np.max(np.abs(expected - actual))))
print("max absolute difference", max(errors))
if not np.isfinite(errors).all() or max(errors) > .0001:
    raise ValueError("Core ML parity failed")
model.save(sys.argv[2])
