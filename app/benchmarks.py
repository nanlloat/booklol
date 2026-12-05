"""Display recorded Booklol MySQL experiments."""

import csv
import json
import math
from collections import Counter, defaultdict
from pathlib import Path
from statistics import median

from flask import Blueprint, abort, g, render_template, request, send_file


benchmarks = Blueprint("benchmarks", __name__, url_prefix="/benchmarks")

RESULTS = Path(__file__).resolve().parents[1] / "output" / "results"
# Only scales with recorded results are offered; run scripts/run_experiments.py to add one.
SCALE_LABELS = {"s": "1,000 works", "m": "10,000 works", "l": "100,000 works"}
SCALES = {key: label for key, label in SCALE_LABELS.items() if (RESULTS / key / "load.json").exists()}
WORKLOADS = {"read": "Read only", "mixed": "Mixed"}
DOWNLOADS = {
    "load": ("load.csv", "text/csv"),
    "storage": ("storage.tsv", "text/tab-separated-values"),
}
MIB = 1024**2


@benchmarks.before_request
def require_clerk():
    if g.viewer is None or g.viewer["role"] != "clerk":
        return render_template(
            "error.html", heading="Clerk access only", message="Database experiments are available to clerks. Switch to the clerk identity to continue."
        ), 403


def percent(part, total):
    return 100 * part / total if total else 0


def read_storage(scale):
    path = RESULTS / scale / "storage.tsv"
    try:
        with path.open(encoding="utf-8-sig", newline="") as handle:
            records = list(csv.reader(handle, delimiter="\t"))

        first_table = next(i for i, row in enumerate(records) if row and row[0] == "table_name")
        comparison = next(i for i, row in enumerate(records) if row and row[0] == "covered_works")
        columns = records[first_table]
        measured = [dict(zip(columns, row)) for row in records[first_table + 1:comparison] if len(row) == len(columns)]
        catalog = dict(zip(records[comparison], records[comparison + 1]))

        tables = []
        for row in measured:
            clustered = int(row["clustered_bytes"])
            secondary = int(row["secondary_bytes"])
            total = clustered + secondary
            tables.append({
                "name": row["table_name"],
                "rows": int(row["exact_rows"]),
                "total": total / MIB,
                "clustered": clustered / MIB,
                "secondary": secondary / MIB,
                "secondary_pct": percent(secondary, total),
            })

        totals = next(row for row in tables if row["name"] == "ALL_13_BUSINESS_TABLES")
        tables = sorted((row for row in tables if row is not totals), key=lambda row: row["total"], reverse=True)

        versions = []
        flat = int(catalog["flat_bytes"])
        normalized = int(catalog["normalized_bytes"])
        for label, size, per_copy in (
            ("Flat table, one row per copy", flat, "flat_bytes_per_copy"),
            ("Normalized work / edition / copy", normalized, "normalized_bytes_per_copy"),
        ):
            versions.append({
                "label": label,
                "mib": size / MIB,
                "bytes_per_copy": float(catalog[per_copy]),
                "bar_width": percent(size, max(flat, normalized)),
            })
        return {
            "totals": totals,
            "tables": tables,
            "versions": versions,
            "saved_pct": float(catalog["normalization_savings_pct"]),
            "covered_works": int(catalog["covered_works"]),
            "normalized_copies": int(catalog["normalized_copies"]),
            "mismatches": int(catalog["mismatched_copy_rows"]),
        }
    except (OSError, UnicodeError, csv.Error, KeyError, IndexError, StopIteration, ValueError):
        return None


def read_load(scale):
    try:
        with (RESULTS / scale / "load.json").open(encoding="utf-8-sig") as handle:
            source = json.load(handle)

        groups = defaultdict(list)
        for run in source["runs"]:
            groups[(run["workload"], int(run["workers"]))].append(run)

        workloads = {kind: [] for kind in WORKLOADS}
        for (kind, workers), runs in sorted(groups.items()):
            if kind not in workloads:
                continue
            percentiles = [float(run["p95_ms"]) for run in runs if run["p95_ms"] is not None]
            workloads[kind].append({
                "workers": workers,
                "repeats": len(runs),
                "rate": median(float(run["successful_ops_per_sec"]) for run in runs),
                "p95": median(percentiles) if percentiles else None,
                "attempts": sum(int(run["attempted"]) for run in runs),
                "errors": sum(int(run["errors"]) for run in runs),
                "warmup_errors": sum(int(run["warmup_errors"]) for run in runs),
                "codes": sum((Counter(run["error_codes"]) for run in runs), Counter()),
            })

        return {
            "workloads": workloads,
            "dataset": source["dataset_rows"],
            "parameters": source["parameters"],
            "version": source["server"]["version"],
        }
    except (OSError, UnicodeError, KeyError, TypeError, ValueError):
        return None


def axis_ceiling(loads, metric, interval):
    peak = max((
        row[metric] for load in loads.values() if load
        for rows in load["workloads"].values() for row in rows
        if row[metric] is not None
    ), default=0)
    return max(interval, math.ceil(peak / interval) * interval)


@benchmarks.get("")
def overview():
    scale = request.args.get("scale", "m").lower()
    workload = request.args.get("workload", "read").lower()
    if scale not in SCALES:
        scale = "m"
    if workload not in WORKLOADS:
        workload = "read"

    all_loads = {key: read_load(key) for key in SCALES}
    load = all_loads[scale]
    storage = read_storage(scale)
    cases = load["workloads"][workload] if load else []
    rate_ceiling = axis_ceiling(all_loads, "rate", 500)
    p95_ceiling = axis_ceiling(all_loads, "p95", 10)
    for case in cases:
        case["rate_width"] = percent(case["rate"], rate_ceiling)
        case["p95_width"] = percent(case["p95"] or 0, p95_ceiling)

    attempts = sum(case["attempts"] for case in cases)
    errors = sum(case["errors"] for case in cases)
    return render_template(
        "benchmarks.html",
        scales=SCALES,
        workloads=WORKLOADS,
        scale=scale,
        workload=workload,
        load=load,
        storage=storage,
        cases=cases,
        peak=max(cases, key=lambda row: row["rate"], default=None),
        rate_ceiling=rate_ceiling,
        p95_ceiling=p95_ceiling,
        errors=errors,
        attempts=attempts,
        error_pct=percent(errors, attempts),
        warmup_errors=sum(case["warmup_errors"] for case in cases),
        error_codes=sum((case["codes"] for case in cases), Counter()),
    )


@benchmarks.get("/data/<scale>/<kind>")
def download(scale, kind):
    if scale not in SCALES or kind not in DOWNLOADS:
        abort(404)
    filename, content_type = DOWNLOADS[kind]
    path = RESULTS / scale / filename
    if not path.is_file():
        abort(404)
    return send_file(path, mimetype=content_type, as_attachment=True, download_name=f"{scale}-{filename}")
