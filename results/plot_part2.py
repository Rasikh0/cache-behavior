"""
Part 2 plots: stacked bar charts of miss types for the block size,
capacity, and associativity studies of matrixmultiply.c.

Input:  results_course.csv (written by run_all_course.sh)
Output: part2_block_size_matrixmultiply.png
        part2_capacity_matrixmultiply.png
        part2_associativity_matrixmultiply.png
Also prints each miss type as a percentage of total misses.

Usage:  python3 plot_part2.py   (requires matplotlib)
"""
import csv
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

rows = list(csv.DictReader(open("results_course.csv")))
types = ["cold", "capacity", "mapping", "replacement"]
labels = ["Cold", "Capacity", "Mapping (conflict)", "Replacement"]
colors = ["#4C72B0", "#DD8452", "#C44E52", "#8172B3"]

studies = {
    "block":    ("block",   "Block size (B)",       "Block size study: 32KB direct-mapped cache",  "part2_block_size_matrixmultiply.png"),
    "capacity": ("size_kb", "Capacity (KB)",        "Capacity study: direct-mapped, 64B blocks",   "part2_capacity_matrixmultiply.png"),
    "assoc":    ("assoc",   "Associativity (ways)", "Associativity study: 64KB cache, 64B blocks", "part2_associativity_matrixmultiply.png"),
}

for study, (xkey, xlabel, title, fname) in studies.items():
    data = [r for r in rows if r["study"] == study]
    xs = [r[xkey] for r in data]
    fig, ax = plt.subplots(figsize=(8.5, 4.5))
    bottom = [0] * len(data)
    for t, lab, col in zip(types, labels, colors):
        vals = [int(r[t]) for r in data]
        ax.bar(xs, vals, bottom=bottom, label=lab, color=col, width=0.6)
        bottom = [b + v for b, v in zip(bottom, vals)]
    for i, r in enumerate(data):
        ax.text(i, bottom[i] * 1.01, f"{int(r['total']):,}", ha="center", va="bottom", fontsize=9)
    ax.set_xlabel(xlabel)
    ax.set_ylabel("Number of misses")
    ax.set_title(title + "\n(labels above bars = total misses)", fontsize=11)
    ax.set_ylim(0, max(bottom) * 1.12)
    ax.legend(fontsize=9, loc="upper left", bbox_to_anchor=(1.01, 1))
    ax.grid(axis="y", alpha=0.3)
    fig.tight_layout()
    fig.savefig(fname, dpi=200)
    plt.close(fig)

for study, (xkey, xlabel, title, _) in studies.items():
    print(f"\n{title}")
    print(f"{xlabel:>20} | miss rate | total misses | " + " | ".join(labels))
    for r in [r for r in rows if r["study"] == study]:
        tot = int(r["total"])
        pct = [100 * int(r[t]) / tot for t in types]
        print(f"{r[xkey]:>20} | {float(r['miss_rate'])*100:8.2f}% | {tot:>12,} | " +
              " | ".join(f"{p:.1f}%" for p in pct))
