"""Run RepoVerse's release analysis profile on named, already local fixture repositories."""

import argparse
import ctypes
from ctypes import wintypes
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import subprocess
import time

from benchmark import memory


def command(*args):
    return subprocess.check_output(args, text=True).strip()


def windows_sampler(pid):
    kernel = ctypes.WinDLL("kernel32", use_last_error=True)
    kernel.OpenProcess.argtypes = (wintypes.DWORD, wintypes.BOOL, wintypes.DWORD)
    kernel.OpenProcess.restype = wintypes.HANDLE
    kernel.CloseHandle.argtypes = (wintypes.HANDLE,)
    kernel.CloseHandle.restype = wintypes.BOOL
    handle = kernel.OpenProcess(0x410, False, pid)
    if not handle:
        raise ctypes.WinError(ctypes.get_last_error())

    return lambda: memory(handle), lambda: kernel.CloseHandle(handle)


def sampler(pid):
    if os.name == "nt":
        return windows_sampler(pid)
    return lambda: None, lambda: None


def measure(executable, mode, path, commit, file, directory):
    args = [executable, mode, path, commit]
    if mode == "worker":
        args.extend([file, directory])
    env = {**os.environ, "REPOVERSE_ANALYSIS_PROFILE_HOLD": "1"}
    with subprocess.Popen(args, env=env, stdout=subprocess.PIPE, text=True) as process:
        sample, close = sampler(process.pid)
        last = None
        first = None
        peaks = {}
        n = 0
        try:
            while process.poll() is None:
                observed = sample()
                if observed:
                    if first is None:
                        first = observed
                    last = observed
                    for key, value in observed.items():
                        peaks[key] = max(value, peaks.get(key, 0))
                    n += 1
                time.sleep(0.05)
        finally:
            close()
        output, _ = process.communicate()
        if process.returncode:
            raise subprocess.CalledProcessError(process.returncode, [executable, mode])
    data = json.loads(output)
    data["process_memory"] = (
        {"samples": n, "interval_ms": 50, "first_observed": first, "peak": peaks, "after_join": last}
        if n else None
    )
    return data


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    executable = "analysis_profile.exe" if os.name == "nt" else "analysis_profile"
    parser.add_argument("--exe", type=Path, default=Path("target/release/examples") / executable)
    parser.add_argument("--mode", choices=("both", "backend", "worker"), default="both")
    parser.add_argument("--samples", type=int, default=1)
    parser.add_argument("--case", nargs=5, action="append", required=True,
                        metavar=("LABEL", "REPOSITORY", "REVISION", "FILE", "DIRECTORY"))
    parser.add_argument("--output", type=Path, required=True)
    options = parser.parse_args()
    if not 1 <= options.samples <= 100:
        parser.error("choose 1 to 100 samples")
    modes = ("backend", "worker") if options.mode == "both" else (options.mode,)
    executable = options.exe.resolve(strict=True)
    result = {
        "system": platform.system(), "os_version": platform.version(), "cpu": platform.processor(),
        "git_version": command("git", "--version"), "rust_version": command("rustc", "--version"),
        "source_commit_at_invocation": command("git", "rev-parse", "HEAD"),
        "profile_executable_sha256": hashlib.sha256(executable.read_bytes()).hexdigest(),
        "cases": {},
    }
    for label, path, revision, file, directory in options.case:
        if not re.fullmatch(r"[a-z0-9][a-z0-9_-]{0,39}", label) or label in result["cases"]:
            parser.error("fixture label must be unique, lowercase and contain only letters, numbers, - or _")
        commit = command("git", "-C", path, "rev-parse", "--verify", "--end-of-options", f"{revision}^{{commit}}")
        directory = "" if directory == "-" else directory
        case = {}
        result["cases"][label] = case
        for mode in modes:
            case[mode] = []
            for _ in range(options.samples):
                print(f"{label} {mode} sample {len(case[mode]) + 1}", flush=True)
                case[mode].append(measure(executable, mode, path, commit, file, directory))
                options.output.parent.mkdir(parents=True, exist_ok=True)
                options.output.write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
