"""Measure the production Code World scene on a real display and persist graphical counters."""

import argparse
import json
from pathlib import Path

from benchmark import ROOT, run, stage_project


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", required=True, type=Path)
    parser.add_argument("--fixtures", type=Path, default=ROOT / "target/phase4-fixtures")
    parser.add_argument("--upstream", type=Path, required=True, help="local copy of git/git")
    parser.add_argument("--typescript", type=Path, help="optional local TypeScript repository for a large public tree")
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--capture", type=Path)
    parser.add_argument("--stage", type=Path, help="prebuilt project with an optimized native library")
    parser.add_argument("--cases", nargs="+", default=["repoverse", "100", "1000", "10000", "100000", "git"])
    args = parser.parse_args()
    stage = args.stage.resolve(strict=True) if args.stage else stage_project("phase4-gui-project")
    results = {}
    for case in args.cases:
        flags = []
        if case == "repoverse":
            repo, file, directory = ROOT, "crates/core/src/model.rs", "apps/desktop/components"
            flags += ["--snapshot", "b5a1c9feada6118210405e9839590cdbaabb9945"]
        elif case == "typescript":
            if args.typescript is None:
                parser.error("supply --typescript for this case")
            repo = args.typescript
            file, directory = "packages/typescript/src/ast/scanner.ts", "tsc/testdata/baselines/reference/compiler"
            flags += ["--snapshot", "23091b541b898c22c9695f72b417bdb631261c37"]
        elif case == "git":
            repo, file, directory = args.upstream, "builtin/commit.c", "builtin"
            flags += ["--snapshot", "0b6218211dbf6e1161bfe29c645fa13a56f34c57"]
        else:
            repo, directory = args.fixtures / case, "catalog"
            file = "catalog/station-099990.csv" if case == "100000" else "runtime/engine.rs"
            flags += ["--compare-directory", "runtime", "--exercise", "fixture"]
        if args.capture and case in {"repoverse", "100", "100000", "git", "typescript"}:
            capture = (args.capture / case).resolve()
            capture.mkdir(parents=True, exist_ok=True)
            flags += ["--capture", str(capture)]
        flags += ["--find-file", file, "--deep-directory", directory]
        switch = args.fixtures / ("1000" if case == "100" else "100")
        results[case] = run(args.godot.resolve(strict=True), stage, repo.resolve(strict=True),
                            switch.resolve(strict=True), False, 90, None, code_world=flags)
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(json.dumps(results, indent=2) + "\n", encoding="utf-8")
        print(case, results[case]["district"], flush=True)


if __name__ == "__main__":
    main()

