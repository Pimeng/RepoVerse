"""Generate real, isolated Git history for desktop smoke and performance tests."""

import argparse
import os
from pathlib import Path
import subprocess


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("path", type=Path)
    parser.add_argument("count", type=int)
    parser.add_argument("--branches", type=int, default=0)
    parser.add_argument("--files-per-commit", type=int, default=0,
                        help="add this many nested file changes to each main-branch commit")
    args = parser.parse_args()
    if args.count < 1 or args.branches < 0 or (args.branches and args.count < args.branches * 4 + 1):
        parser.error("choose a positive count and enough commits for the branch groups")
    if args.files_per_commit < 0 or args.files_per_commit > 10_000:
        parser.error("--files-per-commit must be between 0 and 10000")
    path = args.path.resolve()
    path.mkdir(parents=True, exist_ok=False)
    env = {key: value for key, value in os.environ.items() if not key.upper().startswith("GIT_")}
    env.update(GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_GLOBAL=os.devnull, LC_ALL="C")
    command = ["git", "-C", str(path), "-c", "init.templateDir=",
               "-c", "core.hooksPath=.repoverse-no-hooks", "-c", "core.autocrlf=false"]
    subprocess.run([*command, "init", "--quiet", "--initial-branch=main"], env=env, check=True)
    entry = subprocess.Popen([*command, "fast-import", "--quiet"], stdin=subprocess.PIPE, env=env)
    message_list = [
        "Index committed source paths",
        "Document the repository layout",
        "Simplify synchronization boundaries",
        "Validate file previews before rendering",
        "Preserve original commit metadata",
        "Cache geometry for visible history rows",
        "Keep the comparison target pinned",
        "Handle unavailable tree entries",
    ]
    sequence = 0
    main_tip = None
    with entry.stdin as stream:
        def commit(ref: str, parent: int | None, author: str, message: str, merges=()) -> int:
            nonlocal sequence
            sequence += 1
            timestamp = 1756684800 + (sequence % 180 + sequence * 11) * 107
            raw = message.encode("utf-8")
            stream.write(f"commit {ref}\nmark :{sequence}\ncommitter {author} <fixture@repoverse.invalid> {timestamp} +0000\ndata {len(raw)}\n".encode())
            stream.write(raw + b"\n")
            if parent is not None:
                stream.write(f"from :{parent}\n".encode())
            for extra in merges:
                stream.write(f"merge :{extra}\n".encode())
            if ref == "refs/heads/main":
                content = f"# RepoVerse benchmark repository\n\nCommit {sequence}\n".encode()
                stream.write(f"M 100644 inline README.md\ndata {len(content)}\n".encode())
                stream.write(content + b"\n")
                if sequence == 1:
                    contents = b"pub fn fixture() -> bool { true }\n"
                    stream.write(f"M 100644 inline src/lib.rs\ndata {len(contents)}\n".encode())
                    stream.write(contents + b"\n")
                for index in range(args.files_per_commit):
                    contents = f"File {index}\nCommit {sequence}\n".encode()
                    path = f"bulk/set-{index // 800:02}/file-{index:05}.txt"
                    stream.write(f"M 100644 inline {path}\ndata {len(contents)}\n".encode())
                    stream.write(contents + b"\n")
            stream.write(b"\n")
            return sequence

        groups = args.branches
        trunk = args.count - 3 * groups - int(bool(groups))
        pending = ()
        for i in range(trunk):
            main_tip = commit("refs/heads/main", main_tip, "Avery Chen", message_list[i % len(message_list)], pending)
            pending = ()
            if groups and i >= trunk - groups:
                index = i - (trunk - groups)
                name = f"refs/heads/topic/{index:03}"
                first = commit(name, main_tip, "Mira Patel", message_list[(i + 3) % len(message_list)])
                tip_a = commit(name, first, "Mira Patel", message_list[(i + 5) % len(message_list)])
                other = f"refs/heads/review/{index:03}"
                tip_b = commit(other, main_tip, "Sam Rivera", "Review the source tree")
                if index % 3 == 0 or index == groups - 1:
                    stream.write(f"reset refs/tags/review-{index:03}\nfrom :{tip_b}\n\n".encode())
                if index % 3 == 0:
                    pending = (tip_a,)
                if index == groups - 1:
                    pending = (tip_a, tip_b)
        if groups:
            commit("refs/heads/main", main_tip, "Avery Chen", "Integrate the repository browser changes", pending)
        stream.write(b"done\n")
    if entry.wait():
        raise SystemExit(entry.returncode)
    subprocess.run([*command, "rev-list", "--all", "--count"], env=env, check=True)


if __name__ == "__main__":
    main()
