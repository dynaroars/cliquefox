"""Learn an initial assignment on synthetic grouped graphs, without benchmark data."""
import json
import torch
from torch import nn

DEVICE = 'cuda'
BATCH = 64
STEPS = 1600
torch.manual_seed(71317)


def graphs(groups, width, generator):
    def uniform(*shape):
        return torch.rand(BATCH, *shape, generator=generator, device=DEVICE)

    # Draw group constraints, then plant one mutually compatible assignment.
    links = (uniform(groups, groups) < 0.38).triu(1)
    n = groups * width
    bad = (uniform(n, n) < 0.28).view(BATCH, groups, width, groups, width)
    bad &= links[:, :, None, :, None]
    planted = uniform(groups, width).argmax(-1, keepdim=True)
    chosen = torch.zeros_like(bad[:, :, :, 0, 0]).scatter_(2, planted, True).flatten(1)
    bad = bad.view(BATCH, n, n)
    bad &= ~(chosen[:, :, None] & chosen[:, None, :])
    return (bad | bad.transpose(1, 2)).float()


class SeedNet(nn.Module):
    def __init__(self):
        super().__init__()
        self.encoder = nn.Linear(1, 32)
        self.layers = nn.ModuleList(nn.Linear(64, 32) for _ in range(3))
        self.readout = nn.Linear(32, 1)

    def forward(self, bad, width):
        def center(x):
            grouped = x.unflatten(1, (-1, width))
            return (grouped - grouped.mean(2, keepdim=True)).flatten(1, 2)

        degree = bad.sum(2, keepdim=True)
        norm = degree.mean(1, keepdim=True).clamp_min(1).sqrt()
        x = torch.tanh(self.encoder(center(degree) / norm))
        for layer in self.layers:
            messages = bad.bmm(center(x)) / norm
            x = torch.tanh(layer(torch.cat([x, messages], 2)))
        return self.readout(x).view(BATCH, -1, width)


def costs(bad, actions):
    selected = nn.functional.one_hot(actions, bad.size(1) // actions.size(1)).float().flatten(1)
    return (bad.bmm(selected.unsqueeze(2)).squeeze(2) * selected).sum(1) / 2


@torch.no_grad()
def evaluate(model, step):
    generator = torch.Generator(device=DEVICE).manual_seed(981724)
    for groups, width in [(32, 12), (53, 24)]:
        scores = []
        for _ in range(8):
            bad = graphs(groups, width, generator)
            degree = bad.sum(2).view(BATCH, groups, width)
            actions = [torch.zeros_like(degree[:, :, 0], dtype=torch.long),
                       degree.argmin(2), model(bad, width).argmax(2)]
            scores.append(torch.stack([costs(bad, a) for a in actions]))
        print(json.dumps(dict(step=step, groups=groups, width=width,
                              conflicts=torch.cat(scores, 1).mean(1).tolist())), flush=True)


def train():
    model = SeedNet().to(DEVICE)
    optimizer = torch.optim.Adam(model.parameters(), lr=0.002)
    generator = torch.Generator(device=DEVICE).manual_seed(34305)
    evaluate(model, 0)
    for step in range(1, STEPS + 1):
        bad = graphs(32, 12, generator)
        logits = model(bad, 12)
        policy = torch.distributions.Categorical(logits=logits, validate_args=False)
        a, b = policy.sample(), policy.sample()
        # The independent rollout on the same graph is a control variate.
        diff = costs(bad, a) - costs(bad, b)
        loss = (diff * (policy.log_prob(a) - policy.log_prob(b)).mean(1)).mean()
        optimizer.zero_grad()
        loss.backward()
        nn.utils.clip_grad_norm_(model.parameters(), 1., error_if_nonfinite=True)
        optimizer.step()
        if step in (400, 1600):
            evaluate(model, step)
            torch.save(model.state_dict(), f'seed-{step}.pt')


if __name__ == '__main__':
    train()
