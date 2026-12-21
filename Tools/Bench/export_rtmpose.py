"""Convert the pinned RTMPose-X SimCC graph and check a real RGB crop."""
import argparse
import hashlib
from pathlib import Path

import coremltools as ct
import numpy as np
import onnx
import onnxruntime as ort
from PIL import Image
import torch
import torch.nn.functional as F

SHA = 'df0c0fa91e9870b1515dcaff741fd76cc753dcfb12786862f61b243bae81cd52'
YOLO = 'ceb11c07298f95c50d7c5abeb906d03340c85f23aa79e3e66966e7fb6c307250'
MEAN = [123.675, 116.28, 103.53]
STD = [58.395, 57.12, 57.375]


class Pose(torch.nn.Module):
    """Static translation of this exact 288x384 graph, including its GAU head."""
    def __init__(self, graph):
        super().__init__()
        self.ops = [(n.op_type, list(n.input), list(n.output),
                     {a.name: onnx.helper.get_attribute_value(a) for a in n.attribute}) for n in graph.node]
        self.weights = {w.name: torch.from_numpy(onnx.numpy_helper.to_array(w).copy())
                        for w in graph.initializer}
        self.mean = torch.tensor(MEAN).reshape(1, 3, 1, 1)
        self.std = torch.tensor(STD).reshape(1, 3, 1, 1)

    def forward(self, image):
        return self.evaluate((torch.flip(image, [1]) - self.mean) / self.std)

    def evaluate(self, image, detector=False):
        # Match the OpenCV BGR array passed to RTMLib in the offline replay.
        v = dict(self.weights, input=image)
        for op, names, outputs, attr in self.ops:
            if detector and outputs == ['1128']:
                # The detector head has 80 classes. Only person (0) is relevant.
                offsets = v['1122']
                center = offsets[:, :, :2] * v['1133'] + v['1139']
                half = offsets[:, :, 2:].exp() * v['1133'] * 0.5
                return torch.cat((center - half, center + half), 2), v['1119'][:, :, 0] * v['1121']
            if op in ('Shape', 'Slice') or outputs == ['1002']:
                continue  # dynamic shape subgraph only feeds flatten
            x = v[names[0]]
            if op == 'Resize':
                y = F.interpolate(x, scale_factor=2., mode='nearest')
            elif op == 'Conv':
                y = F.conv2d(x, v[names[1]], v[names[2]], attr['strides'], attr['pads'][:2],
                             attr['dilations'], attr['group'])
            elif op == 'MaxPool':
                y = F.max_pool2d(x, attr['kernel_shape'], attr['strides'], attr['pads'][:2])
            elif op == 'GlobalAveragePool':
                y = x.mean((2, 3), keepdim=True)
            elif op == 'HardSigmoid':
                y = torch.clamp(x * attr['alpha'] + 0.5, 0., 1.)
            elif op in ('Mul', 'Add', 'Div', 'MatMul'):
                y = {'Mul': torch.mul, 'Add': torch.add, 'Div': torch.div,
                     'MatMul': torch.matmul}[op](x, v[names[1]])
            elif op in ('Relu', 'Sqrt', 'Sigmoid'):
                y = getattr(torch, op.lower())(x)
            elif op == 'Concat':
                y = torch.cat([v[k] for k in names], attr['axis'])
            elif op == 'Reshape':
                y = x.reshape(self.shapes[names[1]]) if detector else torch.flatten(x, 2)
            elif op == 'ReduceSum':
                y = torch.sum(x, attr['axes'], keepdim=True)
            elif op == 'Clip':
                y = torch.maximum(x, v[names[1]])
            elif op == 'Split':
                v.update(zip(outputs, torch.split(x, attr['split'], attr['axis'])))
                continue
            elif op in ('Squeeze', 'Unsqueeze'):
                y = getattr(torch, op.lower())(x, attr['axes'][0])
            elif op == 'Transpose':
                y = x.permute(attr['perm'])
            else:
                raise ValueError(op)
            v[outputs[0]] = y
        return v['simcc_x'], v['simcc_y']


class People(Pose):
    def __init__(self, graph):
        super().__init__(graph)
        self.shapes = {k: tuple(self.weights[k].tolist()) for k in ['493','508','1058','1082','1104']}

    def forward(self, image):
        return self.evaluate(torch.flip(image, [1]), detector=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('model', type=Path)
    parser.add_argument('output', type=Path)
    parser.add_argument('images', nargs='+', type=Path)
    args = parser.parse_args()
    digest = hashlib.sha256(args.model.read_bytes()).hexdigest()
    if digest not in (SHA, YOLO):
        parser.error('unsupported model checksum')
    detector = digest == YOLO
    width, height = (416, 416) if detector else (288, 384)
    keys = ('boxes', 'scores') if detector else ('simcc_x', 'simcc_y')
    ort.disable_telemetry_events()
    graph = onnx.load(args.model)
    if detector:
        # Compare raw pre-NMS head tensors to ONNX, independently of Swift NMS.
        for name in ['1189', '1191']:
            graph.graph.output.append(onnx.helper.make_tensor_value_info(name, onnx.TensorProto.FLOAT, None))
    session = ort.InferenceSession(graph.SerializeToString(), providers=['CPUExecutionProvider'])
    net = (People if detector else Pose)(graph.graph).eval()
    traced = torch.jit.trace(net, torch.zeros(1, 3, height, width), check_trace=False)
    model = ct.convert(traced, inputs=[ct.ImageType(name='image', shape=(1, 3, height, width))],
                       outputs=[ct.TensorType(name=k) for k in keys],
                       minimum_deployment_target=ct.target.iOS16,
                       compute_precision=ct.precision.FLOAT32, compute_units=ct.ComputeUnit.CPU_ONLY)
    for path in args.images:
        rgb = Image.open(path).convert('RGB').resize((width, height))
        data = ((np.asarray(rgb)[:, :, ::-1] - MEAN) / STD).transpose(2, 0, 1)[None].astype('float32')
        expected = None if detector else session.run(None, {'input': data})
        if detector:
            x = np.asarray(rgb)[:, :, ::-1].transpose(2, 0, 1)[None].astype('float32')
            boxes, scores = session.run(['1189', '1191'], {'input': x})
            expected = (boxes, scores[:, :, 0])
        actual = model.predict({'image': rgb})
        for key, ref in zip(keys, expected):
            err = np.abs(actual[key] - ref).max()
            print(path.name, key, 'max absolute error', err)
            np.testing.assert_allclose(actual[key], ref, rtol=1e-4, atol=0.02 if key == 'boxes' else 0.001)
            if not detector:
                np.testing.assert_array_equal(actual[key].argmax(-1), ref.argmax(-1))
    model.save(str(args.output))


if __name__ == '__main__':
    main()
