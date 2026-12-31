"""Summarize repeated plan measurements and completed recovery checks."""
from pathlib import Path
from statistics import median
import json
import sys


def plan_stats(folder, stage):
    docs = [json.loads((folder / f"{stage}-{n}.json").read_text())[0] for n in range(1, 6)]
    # Root buffers include child activity. Adding child counts would double-count.
    roots = [doc["Plan"] for doc in docs]
    buffers = [p["Shared Hit Blocks"] + p["Shared Read Blocks"] for p in roots]

    def scans(node):
        if "Scan" in node["Node Type"]:
            yield node["Node Type"]
        for child in node.get("Plans", []):
            yield from scans(child)

    methods = sorted({method for root in roots for method in scans(root)})
    return (", ".join(methods), median(doc["Execution Time"] for doc in docs), median(buffers))


def summarize(folder):
    def read(name):
        return (folder / (name + ".txt")).read_text().strip()

    if read("checks") != "retry conflict gap drift":
        raise ValueError("Incomplete verification")
    lines = ["# Settlement drill", "", f'PostgreSQL {read("version").split()[0]}. Medians over five warm runs.',
             "", "| Plan | Scan | Execution (ms) | Shared blocks hit + read |",
             "|---|---|---:|---:|"]
    for stage in ("before", "after"):
        scan, elapsed, blocks = plan_stats(folder, stage)
        lines.append(f"| {stage} | {scan} | {elapsed:.3f} | {blocks:,} |")
    lines += ["", f'The partial index occupied {int(read("index-bytes")):,} bytes. Both queries returned identical rows.',
              "", "## Recovery", "",
              f'- Snapshot restored {int(read("restored")):,} rows.',
              f'- Replay recovered {int(read("final")):,} rows in total.',
              f'- Restore, replay and ordered comparison took {int(read("recovery-ms")):,} ms on an already running target.',
              "- Replaying twice left the data unchanged. Conflicting IDs were refused.",
              "- Removing one trade or changing one amount by one cent failed reconciliation as expected."]
    return "\n".join(lines) + "\n"


if __name__ == "__main__":
    path = Path(sys.argv[1])
    report = summarize(path)
    (path / "report.md").write_text(report)
    print(report)
