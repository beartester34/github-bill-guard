#!/usr/bin/env python3
"""Read-only lint of GitHub Actions workflow files for CI cost risks.

Usage: wfcheck.py <label> <file> [<file> ...]
Prints one line per finding: LEVEL<TAB>label<TAB>file<TAB>message
LEVEL is WARN, INFO, OK or UNKNOWN. Never executes anything from the files.
"""
import os
import sys

try:
    import yaml
except ImportError:
    print("UNKNOWN\t-\t-\tPyYAML not installed (pip install pyyaml); workflow checks skipped")
    sys.exit(0)


def triggers(doc):
    # PyYAML turns the key `on` into True.
    on = doc.get("on", doc.get(True))
    if isinstance(on, str):
        return {on: None}
    if isinstance(on, list):
        return {t: None for t in on}
    if isinstance(on, dict):
        return on
    return {}


def check(path):
    out = []
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            doc = yaml.safe_load(f)
    except Exception as e:  # bad YAML is a finding, not a crash
        return [("UNKNOWN", f"could not parse YAML ({e.__class__.__name__})")]
    if not isinstance(doc, dict):
        return [("UNKNOWN", "not a workflow mapping")]

    on = triggers(doc)
    jobs = doc.get("jobs") or {}

    if "push" in on:
        cfg = on.get("push") if isinstance(on.get("push"), dict) else {}
        if not any(k in cfg for k in ("branches", "branches-ignore", "tags", "tags-ignore")):
            out.append(("WARN", "runs on push to EVERY branch; agents push a lot - add a branches filter or run on pull_request"))
        if not any(k in cfg for k in ("paths", "paths-ignore")):
            out.append(("INFO", "push has no paths filter; docs-only changes still run CI"))
    push_cfg = on.get("push") if isinstance(on.get("push"), dict) else {}
    if "pull_request" in on and "push" in on and not any(k in push_cfg for k in ("branches", "branches-ignore")):
        out.append(("INFO", "runs on both push and pull_request; one commit can run twice"))
    if "schedule" in on:
        out.append(("INFO", "has a schedule; check how often it runs"))

    concs = [doc.get("concurrency")] + [j.get("concurrency") for j in jobs.values() if isinstance(j, dict)]
    concs = [c for c in concs if c]
    on_code = "push" in on or "pull_request" in on
    if not concs and on_code:
        out.append(("WARN", "no concurrency group; a new push does not cancel the older run"))
    elif concs and on_code and not any(isinstance(c, dict) and c.get("cancel-in-progress") for c in concs):
        out.append(("INFO", "concurrency set but cancel-in-progress is not true"))

    for name, job in jobs.items():
        if not isinstance(job, dict) or "uses" in job:
            continue  # reusable workflow call: timeout lives in the called file
        if "timeout-minutes" not in job:
            out.append(("INFO", f"job '{name}' has no timeout-minutes (GitHub default: 360 min)"))
        runs_on = str(job.get("runs-on", "")).lower()
        if any(k in runs_on for k in ("macos", "windows", "xlarge", "large", "-core", "gpu")):
            out.append(("INFO", f"job '{name}' runs on '{runs_on}': pricier per minute; larger runners bill even on public repos"))
    return out or [("OK", "no cost risks found")]


def main():
    if len(sys.argv) < 3:
        print(__doc__)
        sys.exit(2)
    label = sys.argv[1]
    for p in sys.argv[2:]:
        for level, msg in check(p):
            print(f"{level}\t{label}\t{os.path.basename(p)}\t{msg}")


if __name__ == "__main__":
    main()
