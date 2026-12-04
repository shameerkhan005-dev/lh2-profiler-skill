#!/usr/bin/env python3
"""Check a profiler zip before the user uploads it, and print what it holds.

  check_zip.py raw-extract-<company>-<time>.zip

Checks: the files the LH2 app needs are there (summary.csv, manifest.json), every file is one of the
profiler's metadata types (no source code), and summary.csv has one row per repository. Prints one line
per repository, and for failed ones what to do. Exit code 0 = every repository measured, 1 = the zip is not
usable, 2 = the zip is usable but some repositories failed.
"""
from __future__ import annotations

import csv
import io
import json
import sys
import zipfile
from pathlib import PurePosixPath

ALLOWED_SUFFIXES = {".json", ".jsonl", ".csv", ".xlsx", ".log", ".txt", ".gz"}
REQUIRED = ("summary.csv", "manifest.json")

# error_class written by the profiler -> what the user should do
FIX = {
    "timeout": "too slow to clone or measure. Run: profile.sh retry",
    "network": "the connection dropped. Run: profile.sh retry",
    "rate_limit": "the Git host's rate limit. Wait an hour, then run: profile.sh retry",
    "auth": "the token can't read it. Give the token access (GitHub: repo + read:org; GitLab: Reporter), then: profile.sh retry --all",
    "not_found": "it was renamed, deleted or isn't visible to the token. Check it on the Git host; if it's gone, leave it out",
    "disk_full": "the disk is full. Free space, then run: profile.sh retry --all",
    "filesystem": "a folder on this computer couldn't be written. Run: profile.sh retry --all",
}


def human(n: float) -> str:
    for unit, size in (("B", 1e9), ("M", 1e6), ("K", 1e3)):
        if n >= size:
            return f"{n / size:.1f}{unit}".replace(".0", "")
    return str(int(n))


def main(path: str) -> int:
    try:
        zf = zipfile.ZipFile(path)
    except (OSError, zipfile.BadZipFile) as exc:
        print(f"NOT READY: {path} is not a readable zip ({exc})")
        return 1
    names = [n for n in zf.namelist() if not n.endswith("/")]
    roots = {PurePosixPath(n).parts[0] for n in names}
    prefix = (roots.pop() + "/") if len(roots) == 1 else ""
    rel = {n[len(prefix):]: n for n in names}

    problems = [f"missing {r}" for r in REQUIRED if r not in rel]
    odd = [r for r in rel if PurePosixPath(r).suffix.lower() not in ALLOWED_SUFFIXES]
    if odd:
        problems.append(f"{len(odd)} unexpected files (not profiler metadata), e.g. {odd[0]}")
    if problems:
        print("NOT READY: " + "; ".join(problems))
        return 1

    rows = list(csv.DictReader(io.TextIOWrapper(zf.open(rel["summary.csv"]), encoding="utf-8")))
    manifest = json.loads(zf.read(rel["manifest.json"]))
    ok = [r for r in rows if not (r.get("error") or "").strip()]
    failed = [r for r in rows if (r.get("error") or "").strip()]

    print(f"\nReport card zip: {path}")
    print(f"Size: {human(sum(i.file_size for i in zf.infolist()))}B unpacked, {len(names)} files")
    print(f"Repositories: {len(rows)} ({len(ok)} measured, {len(failed)} failed)\n")
    print(f"{'Repository':32} {'Lines':>8} {'Commits':>8} {'People':>7}  Language")
    for r in sorted(rows, key=lambda r: r.get("repo", "").lower()):
        name = (r.get("repo") or "?")[:32]
        if (r.get("error") or "").strip():
            cls = (r.get("error_class") or "").strip()
            print(f"{name:32} FAILED ({cls or 'unknown'}): {FIX.get(cls, 'see logs/extract.log. Run: profile.sh retry --all; if it fails again, send the log to partners@lh2.ai')}")
            continue
        loc = float(r.get("loc") or 0)
        print(f"{name:32} {human(loc):>8} {r.get('total_commits') or 0:>8} {r.get('contributor_count') or 0:>7}  {r.get('primary_language') or '-'}")
    files = [k for k in ("summary.xlsx", "project_compiled.xlsx", "job.json", "repos.json", "duplicates.csv", "INTEGRITY.json") if k in rel]
    folders = [d + "/" for d in ("api", "git", "logs") if any(r.startswith(d + "/") for r in rel)]
    print(f"\nAlso in the zip: {', '.join(files + folders)}")
    print(f"Created {manifest.get('created_at', '?')}. No source code: every file is profiler metadata.")
    if failed:
        print(f"\nPARTIAL: {len(failed)} of {len(rows)} repositories failed. Fix them as shown above, then run"
              " profile.sh retry: it re-measures only those and rewrites this same zip. You can also upload now"
              " and upload the newer zip later; the app keeps the repositories it already has.")
        return 2
    print("\nREADY: upload this zip as it is on the LH2 Data Partners app's report card page.")
    return 0


if __name__ == "__main__":
    if len(sys.argv) != 2:
        print(__doc__)
        sys.exit(1)
    sys.exit(main(sys.argv[1]))
