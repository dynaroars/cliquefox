"""Compare initialization methods on independent synthetic graphs."""
import json
import torch
from train import BATCH, DEVICE, SeedNet, costs, graphs


def greedy(bad, scores):
    # The generator is symmetric under group permutations. Use the same
    # group order for both methods and only break minimum-cost ties.
    _, groups, width = scores.shape
    total = bad.new_zeros(BATCH, groups * width)
    batch = torch.arange(BATCH, device=DEVICE)
    picks = []
    for g in range(groups):
        count = total[:, g*width:(g+1)*width]
        score = scores[:, g].masked_fill(count > count.amin(1, keepdim=True), -torch.inf)
        choice = score.argmax(1)
        picks.append(choice)
        total += bad[batch, g*width + choice]
    return torch.stack(picks, 1)


@torch.no_grad()
def evaluate():
    model = SeedNet().to(DEVICE)
    model.load_state_dict(torch.load('seed-1600.pt', map_location=DEVICE, weights_only=True))
    model.eval()
    rng = torch.Generator(device=DEVICE).manual_seed(487129)
    for groups, width in [(32, 12), (53, 24), (59, 26)]:
        results = []
        for _ in range(16):
            bad = graphs(groups, width, rng)
            scores = model(bad, width)
            random = torch.rand(scores.shape, device=DEVICE, generator=rng)
            actions = (scores.argmax(2), greedy(bad, random), greedy(bad, scores))
            results.append(torch.stack([costs(bad, a) for a in actions]))
        direct, standard, guided = torch.cat(results, 1)
        print(json.dumps(dict(groups=groups, width=width, graphs=direct.numel(),
                              direct=direct.mean().item(), greedy=standard.mean().item(),
                              guided=guided.mean().item(), wins=(guided < standard).sum().item(),
                              ties=(guided == standard).sum().item(),
                              losses=(guided > standard).sum().item())))


if __name__ == '__main__':
    evaluate()
