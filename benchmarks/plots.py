import pathlib
from collections import defaultdict
import csv
import statistics
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

cwd = pathlib.Path(__file__).resolve().parent / "results"

data = defaultdict(lambda: defaultdict(lambda: defaultdict(list)))
with open(cwd / "results.csv") as f:
    for r in csv.DictReader(f):
        for k in ("ok_pct", "p50_ms", "p99_ms"):
            data[r["setup"]][r["route"]][k].append(float(r[k]))
setups = list(data)
routes = list(next(iter(data.values())))

def med(s, r, k):
    return statistics.median(data[s][r][k])

print(f"{'route':10} {'setup':30} {'p50 ms':>8} {'p99 ms':>8} {'ok %':>6}")
for r in routes:
    for s in setups:
        print(f"{r:10} {s:30} {med(s, r, 'p50_ms'):8.2f} {med(s, r, 'p99_ms'):8.2f} {med(s, r, 'ok_pct'):6.1f}")

fig, axes = plt.subplots(1, 2, figsize=(13, 4.5))
width = 0.8 / len(setups)
for ax, (key, title) in zip(axes, [("p50_ms", "Latency p50 (ms)"), ("p99_ms", "Latency p99 (ms)")]):
    for j, s in enumerate(setups):
        xs = [i + j * width for i in range(len(routes))]
        ax.bar(xs, [med(s, r, key) for r in routes], width, label=s)
    ax.set_xticks([i + width * (len(setups) - 1) / 2 for i in range(len(routes))])
    ax.set_xticklabels(routes)
    ax.set_title(title)
axes[0].legend(fontsize=8)
fig.suptitle("Retail store latency (median over runs)")
fig.tight_layout()
fig.savefig(cwd / "summary.png", dpi=150)
