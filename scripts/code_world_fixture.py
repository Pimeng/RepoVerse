"""Generate a deterministic repository for Code World and history-analysis acceptance."""

import argparse
import os
from pathlib import Path
import subprocess


def generate(path: Path, count: int, analysis_demo: bool = False) -> None:
    path.mkdir(parents=True, exist_ok=False)
    env = {k: v for k, v in os.environ.items() if not k.upper().startswith("GIT_")}
    env.update(GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_GLOBAL=os.devnull, LC_ALL="C")
    git = ["git", "-C", str(path), "-c", "init.templateDir="]
    subprocess.run([*git, "init", "--quiet", "--bare", "--initial-branch=main",
                    "--object-format=sha1"], env=env, check=True)
    proc = subprocess.Popen([*git, "fast-import", "--quiet"], stdin=subprocess.PIPE, env=env)
    with proc.stdin as stream:
        def begin(number: int, title: str) -> None:
            elapsed_days = (0, 82, 188, 199, 251)[number - 1] if analysis_demo else number
            stamp = 1704067200 + 86400 * elapsed_days
            stream.write(f"commit refs/heads/main\nmark :{number}\n".encode("ascii"))
            if analysis_demo:
                author = ("Rea", "Owen", "Morgan", "Casey", "Rea")[number - 1]
                stream.write(f"author {author} <{author.lower()}@repoverse.invalid> {stamp} +0000\n".encode("ascii"))
            stream.write(
                f"committer RepoVerse Fixture <fixture@repoverse.invalid> {stamp} +0000\n"
                f"data {len(title)}\n{title}\n".encode("ascii")
            )
            if number > 1:
                stream.write(f"from :{number - 1}\n".encode("ascii"))

        def put(name: str, content: str) -> None:
            body = content.encode("ascii")
            stream.write(f"M 100644 inline {name}\ndata {len(body)}\n".encode("ascii"))
            stream.write(body + b"\n")

        begin(1, "Create the weather station")
        put("README.md", "# Weather station\n\nA collection of archived temperature readings.\n")
        put("src/main.rs", 'fn main() { println!("Weather station"); }\n')
        put("src/engine.rs", "pub fn celsius(f: f64) -> f64 { (f - 32.0) * 5.0 / 9.0 }\n")
        put("legacy/notes.txt", "Daily high temperatures are stored in Fahrenheit.\n")
        put("docs/guide.md", "# Archive format\n\nEach CSV file represents one station.\n")
        put("src/lib.rs", "pub mod engine;\n")
        for index in range(count - 6):
            # A wide directory exercises paging; nested shards exercise drill-down and search.
            group = "catalog" if index % 3 == 0 else f"regions/zone-{index // 256:04}"
            put(f"{group}/station-{index:06}.csv", f"station,celsius\n{index},{index % 38}.5\n")
        stream.write(b"\n")
        begin(2, "Add a conversion test and print the daily temperature")
        put("tests/smoke.rs", "#[test]\nfn freezing() { assert_eq!(celsius(32.0), 0.0); }\n")
        put("src/main.rs", 'fn main() { println!("Daily temperature: {}", celsius(50.0)); }\n')
        stream.write(b"\n")
        begin(3, "Move the conversion engine and retire legacy notes")
        stream.write(b"R src/engine.rs runtime/engine.rs\nD legacy/notes.txt\n\n")
        begin(4, "Document the runtime and add Fahrenheit conversion")
        put("runtime/engine.rs", "pub fn celsius(f: f64) -> f64 { (f - 32.0) * 5.0 / 9.0 }\n"
            "pub fn fahrenheit(c: f64) -> f64 { c * 9.0 / 5.0 + 32.0 }\n")
        put("docs/guide.md", "# Archive format\n\nEach CSV file represents one station.\n"
            "The runtime converts archived values to Celsius or Fahrenheit.\n")
        stream.write(b"\n")
        if analysis_demo:
            begin(5, "Describe the archive after the research snapshot")
            put("README.md", "# Weather station\n\nAn archive of readings, with runtime conversion and tests.\n")
            stream.write(b"\n")
        stream.write(b"done\n")
    if proc.wait():
        raise SystemExit(proc.returncode)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("path", type=Path, help="new local bare repository directory")
    parser.add_argument("count", type=int, help="number of file entries in the final snapshot")
    parser.add_argument("--analysis-demo", action="store_true",
                        help="use four author identities, wider date gaps, and a later commit")
    args = parser.parse_args()
    if not 6 <= args.count <= 1_000_000:
        parser.error("choose 6 to 1000000 files")
    generate(args.path.resolve(), args.count, args.analysis_demo)
