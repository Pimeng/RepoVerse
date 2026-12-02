"""Measure graphical RepoVerse analysis with isolated local cache settings."""

import argparse
import json
import os
from pathlib import Path
import tempfile

from benchmark import run, stage_project


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", type=Path, required=True)
    parser.add_argument("--stage", type=Path)
    parser.add_argument("--case", nargs=4, action="append", required=True,
                        metavar=("LABEL", "REPOSITORY", "EXERCISE", "DISTRICT"))
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    stage = args.stage.resolve() if args.stage else stage_project("phase52-analysis-gui-project")
    results = {}
    for label, repo_arg, exercise, district in args.case:
        if exercise not in {"overlay", "cancel"} or label in results:
            parser.error("choose a unique label and overlay or cancel")
        repo = Path(repo_arg).resolve(strict=True)
        with tempfile.TemporaryDirectory(prefix="repoverse-analysis-gui-") as local:
            env = {**os.environ, "LOCALAPPDATA": local, "XDG_CACHE_HOME": local}
            results[label] = run(
                args.godot.resolve(strict=True), stage, repo, repo,
                analysis=["--exercise", exercise, "--district", "" if district == "-" else district], env=env,
            )
        # The supplied alias is enough to identify the fixture in public data.
        results[label].pop("case", None)
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(json.dumps(results, indent=2) + "\n", encoding="utf-8")
        print(label, flush=True)


if __name__ == "__main__":
    main()
