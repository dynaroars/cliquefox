"""Fit a contextual bandit reward model from randomized CliqueFox repairs."""
from pathlib import Path
import hashlib
import json
import numpy as np
import torch
from torch import nn

torch.manual_seed(230591)


def dataset(shards):
    data = []
    for i in shards:
        path = Path(f'samples/{i}.bin')
        rows = np.fromfile(path, dtype=np.float32).reshape(-1, 25)
        if not len(rows) or not np.isfinite(rows).all():
            raise ValueError(path)
        data.append(rows)
    return torch.from_numpy(np.concatenate(data)).cuda().split((12, 12, 1), dim=1)


chosen, _, reward = dataset(range(28))
mean, sd = chosen.mean(0), chosen.std(0).clamp_min(1e-5)
x = (chosen - mean) / sd
model = nn.Sequential(nn.Linear(12, 16), nn.ReLU(), nn.Linear(16, 1)).cuda()
optimizer = torch.optim.AdamW(model.parameters(), lr=0.004)
for epoch in range(20):
    for idx in torch.randperm(len(x), device='cuda').split(4096):
        loss = nn.functional.mse_loss(model(x[idx]), reward[idx])
        optimizer.zero_grad()
        loss.backward()
        optimizer.step()

model.eval()
with torch.no_grad():
    # Fold standardization into the first layer for native inference.
    model[0].weight.div_(sd)
    model[0].bias.sub_(model[0].weight @ mean)
    a, b, r = dataset(range(28, 32))
    va, vb = model(a), model(b)
    if not torch.isfinite(va).all() or not torch.isfinite(vb).all():
        raise ValueError('nonfinite model')

    def estimate(delta):
        # Either member of a presented pair is equally likely to be played.
        # Retain the random action on ties in predicted value.
        return ((1 + delta.sign()) * r).mean().item()

    result = dict(train_samples=len(chosen), heldout_samples=len(a),
                  train_graphs=3584, heldout_graphs=512, device=torch.cuda.get_device_name(),
                  torch_version=torch.__version__, random=r.mean().item(),
                  seednet_pair=estimate(a[:, :1] - b[:, :1]), repair_pair=estimate(va - vb),
                  mse=nn.functional.mse_loss(va, r).item(),
                  constant_mse=nn.functional.mse_loss(reward.mean().expand_as(r), r).item())
    print(json.dumps(result, indent=2))
    torch.save(model.state_dict(), 'repair.pt')
    np.savetxt('parity.csv', torch.cat([a[:128], va[:128]], dim=1).cpu().numpy(),
               fmt='%.9g', delimiter=',')
    with open('samples.sha256', 'w') as f:
        for p in sorted(Path('samples').glob('*.bin')):
            print(hashlib.sha256(p.read_bytes()).hexdigest(), p, sep='  ', file=f)
