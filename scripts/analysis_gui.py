"""Measure graphical RepoVerse analysis with isolated local cache settings."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile

from benchmark import run, stage_project


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", type=Path, required=True)
    parser.add_argument("--stage", type=Path)
    parser.add_argument("--cycles", type=int, choices=range(1, 4), default=1)
    parser.add_argument("--case", nargs=4, action="append", required=True,
                        metavar=("LABEL", "REPOSITORY", "EXERCISE", "DISTRICT"))
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    stage = args.stage.resolve() if args.stage else stage_project("phase52-analysis-gui-project")
    results = {}
    build_files = sorted(p for p in stage.rglob("*") if p.is_file() and p.suffix in {".gd", ".dll", ".so", ".dylib"})
    digest = hashlib.sha256()
    for path in build_files:
        digest.update(path.relative_to(stage).as_posix().encode("utf-8") + b"\0")
        digest.update(hashlib.sha256(path.read_bytes()).digest())
    report = {
        "source_commit_at_invocation": subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip(),
        "staged_scripts_and_libraries_sha256": digest.hexdigest(),
        "cases": results,
    }
    for label, repo_arg, exercise, district in args.case:
        if exercise not in {"overlay", "cancel"} or label in results:
            parser.error("choose a unique label and overlay or cancel")
        repo = Path(repo_arg).resolve(strict=True)
        with tempfile.TemporaryDirectory(prefix="repoverse-analysis-gui-") as local:
            env = {**os.environ, "APPDATA": local, "LOCALAPPDATA": local, "XDG_CACHE_HOME": local, "XDG_DATA_HOME": local}
            results[label] = run(
                args.godot.resolve(strict=True), stage, repo, repo,
                analysis=["--exercise", exercise, "--district", "" if district == "-" else district,
                          "--cycles", str(args.cycles)], env=env,
            )
        # The supplied alias is enough to identify the fixture in public data.
        results[label].pop("case", None)
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
        print(label, flush=True)


if __name__ == "__main__":
    main()
