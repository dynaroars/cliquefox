"""Emit input-major float32 parameters from the frozen checkpoint."""
import hashlib
from pathlib import Path
import torch
from train import SeedNet

p = Path('seed-1600.pt')
if hashlib.sha256(p.read_bytes()).hexdigest() != '73ef3b94ec5fdc9a03460e57cdd0e2917543291bc35a187d5dcc77eff4ab8fdc':
    raise ValueError('unexpected checkpoint')
net = SeedNet()
net.load_state_dict(torch.load(p, map_location='cpu', weights_only=True))


def emit(name, tensor):
    values = tensor.detach().flatten().tolist()
    print(f'constexpr float {name}[] = {{')
    for i in range(0, len(values), 8):
        print('    ' + ', '.join(float(x).hex() + 'f' for x in values[i:i+8]) + ',')
    print('};')


emit('encoder', net.encoder.weight)
emit('offset', net.encoder.bias)
emit('weights', torch.stack([layer.weight.T for layer in net.layers]))
emit('bias', torch.stack([layer.bias for layer in net.layers]))
emit('readout', net.readout.weight)
emit('intercept', net.readout.bias)
