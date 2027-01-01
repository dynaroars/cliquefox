"""Export the folded network as input-major C++ arrays."""
import torch
from torch import nn

net = nn.Sequential(nn.Linear(12, 16), nn.ReLU(), nn.Linear(16, 1))
net.load_state_dict(torch.load('repair.pt', map_location='cpu', weights_only=True))
for key, values in [('weights', net[0].weight.T), ('bias', net[0].bias),
                    ('output', net[2].weight), ('intercept', net[2].bias)]:
    data = values.detach().flatten().tolist()
    print(f'constexpr float {key}[] = {{')
    for i in range(0, len(data), 8):
        print('    ' + ', '.join(float(x).hex() + 'f' for x in data[i:i+8]) + ',')
    print('};')
