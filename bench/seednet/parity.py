"""Check native inference against PyTorch in original vertex order."""
import subprocess
import numpy as np
import torch
import train
from trials import HERE, Edges, graph_path

train.BATCH = 1
torch.set_num_threads(1)
model = train.SeedNet().eval()
model.load_state_dict(torch.load(HERE/'seed-1600.pt', map_location='cpu', weights_only=True))
for name in ['frb50-23-1', 'frb53-24-1', 'frb59-26-2', 'frb100-40']:
    groups, width = map(int, name[3:].split('-')[:2])
    path = graph_path(name)
    graph = Edges(path)
    n = groups * width
    assert n == graph.n
    packed = b''.join((bits >> 1).to_bytes((n+7)//8, 'little') for bits in graph.bits[1:])
    matrix = np.frombuffer(packed, dtype=np.uint8).reshape(n, -1)
    forbidden = 1 - np.unpackbits(matrix, axis=1, bitorder='little')[:, :n]
    for base in range(0, n, width):
        forbidden[base:base+width, base:base+width] = 0
    with torch.no_grad():
        expected = model(torch.tensor(forbidden[None], dtype=torch.float32), width).flatten()
    result = subprocess.run([HERE/'probe', path, '2', '31'], capture_output=True, check=True, text=True)
    if 'guided=1' not in result.stderr:
        raise RuntimeError(result.stderr)
    got = torch.full_like(expected, float('nan'))
    for line in result.stderr.splitlines():
        if line.startswith('score '):
            _, v, value = line.split()
            got[int(v)] = float(value)
    print(name, (got - expected).abs().max().item(), flush=True)
    torch.testing.assert_close(got, expected, atol=0.0001, rtol=0.00001)
