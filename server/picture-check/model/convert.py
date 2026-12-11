# Converts nsfwjs's MobileNetV2 (a TensorFlow.js layers model: model.json + weights.bin) to ONNX, with each
# BatchNormalization folded into the convolution before it. Input: [1,224,224,3] float pixels / 255 (NHWC, as nsfwjs).
# Output: [1,5] probabilities, in nsfwjs's order: Drawing, Hentai, Neutral, Porn, Sexy.
import json, sys, numpy as np, onnx
from onnx import helper, numpy_helper, TensorProto
src, out = sys.argv[1], sys.argv[2]
m = json.load(open(f'{src}/model.json'))
layers = m['modelTopology']['config']['layers']
raw = open(f'{src}/weights.bin', 'rb').read()
W, off = {}, 0
for w in m['weightsManifest'][0]['weights']:
    assert w['dtype'] == 'float32'
    n = int(np.prod(w['shape'])) if w['shape'] else 1
    W[w['name']] = np.frombuffer(raw, np.float32, n, off).reshape(w['shape']).copy()
    off += n * 4
assert off == len(raw)
nodes, inits, name_of = [], [], {}
def init(name, arr):
    inits.append(numpy_helper.from_array(np.ascontiguousarray(arr, dtype=np.float32), name)); return name
by = {l['name']: l for l in layers}
consumers = {}
for l in layers:
    for i in (l['inbound_nodes'][0] if l['inbound_nodes'] else []): consumers.setdefault(i[0], []).append(l['name'])
folded = set()
for l in layers:
    k, c, nm = l['class_name'], l['config'], l['name']
    ins = [name_of[i[0]] for i in l['inbound_nodes'][0]] if l['inbound_nodes'] else []
    if k == 'InputLayer':
        nodes.append(helper.make_node('Transpose', ['input'], ['input_nchw'], perm=[0, 3, 1, 2])); name_of[nm] = 'input_nchw'
    elif k == 'ZeroPadding2D':
        (t, b), (le, r) = c['padding']
        p = init(nm + '_pads', np.array([0, 0, t, le, 0, 0, b, r], np.int64).astype(np.float32))
        inits[-1] = numpy_helper.from_array(np.array([0, 0, t, le, 0, 0, b, r], np.int64), p)
        nodes.append(helper.make_node('Pad', [ins[0], p], [nm])); name_of[nm] = nm
    elif k in ('Conv2D', 'DepthwiseConv2D'):
        if k == 'Conv2D':
            kern = W[nm + '/kernel'].transpose(3, 2, 0, 1); group = 1
        else:
            kern = W[nm + '/depthwise_kernel'].transpose(2, 3, 0, 1); group = kern.shape[0]
        bias = W.get(nm + '/bias', np.zeros(kern.shape[0], np.float32))
        nxt = consumers.get(nm, [])
        if len(nxt) == 1 and by[nxt[0]]['class_name'] == 'BatchNormalization':
            bn = nxt[0]; eps = by[bn]['config']['epsilon']
            s = W[bn + '/gamma'] / np.sqrt(W[bn + '/moving_variance'] + eps)
            kern = kern * s[:, None, None, None]
            bias = (bias - W[bn + '/moving_mean']) * s + W[bn + '/beta']
            folded.add(bn)
        kh, kw = c['kernel_size']; st = c['strides']
        if c['padding'] == 'same':
            assert st == [1, 1]; pads = [kh // 2, kw // 2, kh // 2, kw // 2]
        else:
            pads = [0, 0, 0, 0]
        assert c['activation'] == 'linear'
        nodes.append(helper.make_node('Conv', [ins[0], init(nm + '_w', kern), init(nm + '_b', bias)], [nm],
                                      kernel_shape=[kh, kw], strides=st, pads=pads, group=group))
        name_of[nm] = nm
    elif k == 'BatchNormalization':
        assert nm in folded; name_of[nm] = ins[0]
    elif k == 'ReLU':
        assert c['max_value'] == 6 and not c.get('negative_slope') and not c.get('threshold')
        nodes.append(helper.make_node('Clip', [ins[0], init(nm + '_lo', np.array(0, np.float32)), init(nm + '_hi', np.array(6, np.float32))], [nm])); name_of[nm] = nm
    elif k == 'Add':
        nodes.append(helper.make_node('Add', ins, [nm])); name_of[nm] = nm
    elif k == 'AveragePooling2D':
        assert c['padding'] == 'valid'
        nodes.append(helper.make_node('AveragePool', [ins[0]], [nm], kernel_shape=c['pool_size'], strides=c['strides'])); name_of[nm] = nm
    elif k == 'Flatten':
        # 1x1 after the pooling, so NCHW and NHWC flatten the same
        nodes.append(helper.make_node('Flatten', [ins[0]], [nm], axis=1)); name_of[nm] = nm
    elif k == 'Dropout':
        name_of[nm] = ins[0]
    elif k == 'Dense':
        mm = nm + '_mm'
        nodes.append(helper.make_node('Gemm', [ins[0], init(nm + '_w', W[nm + '/kernel']), init(nm + '_b', W[nm + '/bias'])], [mm]))
        act = c['activation']
        if act == 'relu': nodes.append(helper.make_node('Relu', [mm], [nm]))
        elif act == 'softmax': nodes.append(helper.make_node('Softmax', [mm], [nm], axis=1))
        else: raise SystemExit(act)
        name_of[nm] = nm
    else:
        raise SystemExit('unknown layer ' + k)
last = name_of[layers[-1]['name']]
nodes.append(helper.make_node('Identity', [last], ['scores']))
g = helper.make_graph(nodes, 'nsfw_mobilenet_v2', [helper.make_tensor_value_info('input', TensorProto.FLOAT, [1, 224, 224, 3])],
                      [helper.make_tensor_value_info('scores', TensorProto.FLOAT, [1, 5])], inits)
model = helper.make_model(g, opset_imports=[helper.make_opsetid('', 13)], producer_name='destinova')
model.ir_version = 8
onnx.checker.check_model(model)
onnx.save(model, out)
print('saved', out, len(nodes), 'nodes')
