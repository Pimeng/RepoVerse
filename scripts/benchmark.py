"""Measure the real desktop scene using an optimized native extension."""

import argparse
import ctypes
from ctypes import wintypes
import json
from pathlib import Path
import platform
import shutil
import subprocess
import sys


ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "apps" / "desktop"


class ProcessMemory(ctypes.Structure):
    _fields_ = [
        ("cb", wintypes.DWORD), ("faults", wintypes.DWORD),
        ("peak", ctypes.c_size_t), ("working", ctypes.c_size_t),
        ("peak_pool_paged", ctypes.c_size_t), ("pool_paged", ctypes.c_size_t),
        ("peak_pool_nonpaged", ctypes.c_size_t), ("pool_nonpaged", ctypes.c_size_t),
        ("pagefile", ctypes.c_size_t), ("peak_pagefile", ctypes.c_size_t),
        ("private_usage", ctypes.c_size_t),
    ]


class CounterValue(ctypes.Structure):
    _fields_ = [("status", wintypes.DWORD), ("bytes", ctypes.c_int64)]


class CounterInstance(ctypes.Structure):
    _fields_ = [("name", wintypes.LPWSTR), ("value", CounterValue)]


class GpuMemory:
    """Read WDDM process residency if the host exposes the Windows counters."""

    def __init__(self) -> None:
        self.query = ctypes.c_void_p()
        self.counters = {}
        if sys.platform != "win32":
            return
        self.pdh = ctypes.windll.pdh
        if self.pdh.PdhOpenQueryW(None, 0, ctypes.byref(self.query)) != 0:
            return
        for label in ("Dedicated Usage", "Shared Usage"):
            counter = ctypes.c_void_p()
            path = rf"\GPU Process Memory(*)\{label}"
            if self.pdh.PdhAddEnglishCounterW(self.query, path, 0, ctypes.byref(counter)) == 0:
                self.counters[label] = counter

    def sample(self, pid: int) -> dict:
        if not self.counters or self.pdh.PdhCollectQueryData(self.query) != 0:
            return {}
        result = {}
        for label, counter in self.counters.items():
            size = wintypes.DWORD()
            count = wintypes.DWORD()
            # Pass an empty buffer to obtain the current wildcard instance size.
            self.pdh.PdhGetFormattedCounterArrayW(counter, 0x400, ctypes.byref(size), ctypes.byref(count), None)
            if not size.value:
                continue
            buffer = ctypes.create_string_buffer(size.value)
            if self.pdh.PdhGetFormattedCounterArrayW(counter, 0x400, ctypes.byref(size), ctypes.byref(count), buffer):
                continue
            items = ctypes.cast(buffer, ctypes.POINTER(CounterInstance))
            prefix = f"pid_{pid}_"
            values = [item.value.bytes for item in items[:count.value]
                      if item.name and item.name.startswith(prefix) and item.value.status in (0, 1)]
            if values:
                name = label.lower().split()[0]
                result[f"gpu_{name}_mib"] = round(sum(values) / (1024 * 1024), 2)
        return result

    def close(self) -> None:
        if self.query.value:
            self.pdh.PdhCloseQuery(self.query)


def memory(handle: int) -> dict:
    if not handle:
        return {}
    counters = ProcessMemory()
    counters.cb = ctypes.sizeof(counters)
    if not ctypes.windll.psapi.GetProcessMemoryInfo(
        wintypes.HANDLE(handle), ctypes.byref(counters), counters.cb
    ):
        return {}
    return {
        "working_mib": round(counters.working / (1024 * 1024), 2),
        "peak_mib": round(counters.peak / (1024 * 1024), 2),
        "private_mib": round(counters.private_usage / (1024 * 1024), 2),
    }


def stage_project(directory: str = "desktop-bench-project") -> Path:
    subprocess.run(
        ["pwsh", "-NoProfile", "-File", str(ROOT / "scripts/desktop.ps1"),
         "-Action", "Build", "-Profile", "Release"],
        cwd=ROOT, check=True,
    )
    stage = ROOT / "target" / directory
    shutil.copytree(APP, stage, dirs_exist_ok=True, ignore=shutil.ignore_patterns(".godot", "debug", "release"))
    cache = stage / ".godot"
    cache.mkdir(exist_ok=True)
    (cache / "extension_list.cfg").write_text("res://extensions/repoverse.gdextension\n", encoding="utf-8")
    dll = {
        "win32": "repoverse_gdextension.dll", "darwin": "librepoverse_gdextension.dylib",
    }.get(sys.platform, "librepoverse_gdextension.so")
    destination = stage / "extensions" / "debug"
    destination.mkdir(exist_ok=True)
    shutil.copy2(APP / "extensions" / "release" / dll, destination / dll)
    return stage


def run(engine: Path, stage: Path, repo: Path, switch: Path,
        spatial: bool = False, samples: int = 180, capture: Path | None = None,
        limit: int | None = None, dense: bool = False, dense_count: int | None = None,
        frame_only: bool = False, release_cycles: int | None = None,
        workspace: bool = False, driver: str | None = None, inspection: Path | None = None,
        workspace_box: bool = False, code_world: list[str] | None = None,
        analysis: list[str] | None = None, env: dict[str, str] | None = None) -> dict:
    args = [str(engine), "--path", str(stage), "--resolution", "1440x900"]
    if driver:
        args += ["--rendering-driver", driver]
    args.append("--script")
    if analysis is not None:
        args += ["res://tests/analysis_performance.gd", "--", "--no-restore", "--repository", str(repo), *analysis]
    elif code_world is not None:
        args += ["res://tests/code_world_gui.gd", "--", "--no-restore", "--repository", str(repo),
                 "--switch-to", str(switch), *code_world]
    elif release_cycles:
        args += [str(APP / "tests/session_release.gd"), "--", "--no-restore",
                 "--repository", str(repo), "--switch-to", str(switch), "--release-cycles", str(release_cycles)]
    elif dense:
        # Run exactly the same workload script against each staged app version.
        args += [str(APP / "tests/dense_spatial.gd"), "--", "--no-restore",
                 "--repository", str(repo), "--sample", str(samples)]
        if dense_count is not None:
            args += ["--dense-count", str(dense_count)]
            if frame_only:
                args.append("--frame-only")
        if workspace_box:
            args.append("--workspace-box")
    elif workspace:
        args += ["res://tests/workspace_performance.gd", "--", "--no-restore",
                 "--repository", str(repo), "--limit", str(limit or 100_000), "--sample", str(samples)]
        if inspection:
            args += ["--inspection-repository", str(inspection)]
    elif spatial:
        args += ["res://tests/spatial_scenario.gd", "--", "--no-restore",
                 "--repository", str(repo), "--switch-to", str(switch), "--sample", str(samples)]
        if capture:
            args += ["--capture", str(capture)]
        if limit is not None:
            args += ["--limit", str(limit)]
    else:
        args += ["res://tests/scenario.gd", "--", "--no-restore",
                 "--scenario", "bench", str(repo), str(switch)]
    before = after = end = {}
    snapshots = {}
    result = None
    script_errors = False
    rendered = spatial or dense or release_cycles or workspace or code_world is not None or analysis is not None
    gpu = GpuMemory() if rendered else None
    with subprocess.Popen(
        args, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
        encoding="utf-8", errors="replace", cwd=ROOT, env=env,
    ) as process:
        # The Windows console executable forwards output from the Godot GUI
        # child. Find the child PID printed by Godot instead of sampling the wrapper.
        handle = 0
        pid = 0
        if sys.platform == "win32":
            ctypes.windll.kernel32.OpenProcess.restype = wintypes.HANDLE
        try:
            for line in process.stdout:
                line = line.rstrip()
                if line.startswith("REPOVERSE_PID ") and sys.platform == "win32":
                    pid = int(line.split()[-1])
                    handle = ctypes.windll.kernel32.OpenProcess(0x0410, False, pid)
                elif line.startswith("REPOVERSE_MEMORY "):
                    sample = memory(handle)
                    if gpu and pid:
                        sample.update(gpu.sample(pid))
                    snapshots[line.split()[-1]] = sample
                elif line == "REPOVERSE_BEFORE_SWITCH":
                    before = memory(handle)
                elif line == "REPOVERSE_AFTER_SWITCH":
                    after = memory(handle)
                elif line.startswith("REPOVERSE_BENCH "):
                    end = memory(handle)
                    result = json.loads(line.removeprefix("REPOVERSE_BENCH "))
                else:
                    script_errors |= line.startswith(("SCRIPT ERROR:", "ERROR:"))
                    print(line, flush=True)
        finally:
            if handle:
                ctypes.windll.kernel32.CloseHandle(wintypes.HANDLE(handle))
            if gpu:
                gpu.close()
        if process.wait() != 0 or result is None or (rendered and script_errors):
            raise RuntimeError(f"desktop benchmark failed for {repo}")
    result.update(
        case=repo.name,
        head=subprocess.check_output(["git", "-C", str(repo), "rev-parse", "HEAD"], text=True).strip(),
    )
    if rendered:
        result.update(memory=snapshots, host=platform.platform())
    else:
        result.update(memory_before_switch=before, memory_after_switch=after, memory_at_end=end)
    return result


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", required=True, type=Path)
    parser.add_argument("--switch-to", type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--spatial", action="store_true", help="measure both 2D and Space on a real display")
    parser.add_argument("--workspace", action="store_true", help="measure editing and workbench operations on a real display")
    parser.add_argument("--inspection-repository", type=Path,
                        help="append a workspace benchmark case that expands paginated changes in a second repository")
    parser.add_argument("--dense", action="store_true", help="measure five all-detail density cases on a real display")
    parser.add_argument("--dense-count", type=int, choices=[100, 1000, 10000, 50000, 100000],
                        help="isolate one density and sample the viewport CPU/GPU timers")
    parser.add_argument("--frame-only", action="store_true", help="disable extra GPU timing queries for a single density")
    parser.add_argument("--workspace-box", action="store_true", help="measure screen-space selection in a forced detail case")
    parser.add_argument("--release-cycles", type=int, choices=range(1, 6), help="repeat million-row open/switch/close with timed memory samples")
    parser.add_argument("--stage", type=Path, help="use an existing staged project for version comparisons")
    parser.add_argument("--driver", help="override the Godot rendering driver")
    parser.add_argument("--samples", type=int, default=180, help="frames per workload in Space tests")
    parser.add_argument("--capture", type=Path, help="save Space screenshots for the final dataset")
    parser.add_argument("--limit", type=int, help="minimum commit count to reach through Load more")
    parser.add_argument("repositories", type=Path, nargs="+")
    args = parser.parse_args()
    if not args.switch_to and not (args.dense or args.workspace):
        parser.error("--switch-to is required for desktop navigation scenarios")
    if args.workspace and (args.spatial or args.dense or args.release_cycles or args.capture):
        parser.error("--workspace runs a standalone workspace measurement")
    if args.inspection_repository and not args.workspace:
        parser.error("--inspection-repository requires --workspace")
    if args.dense and (args.spatial or args.limit or args.capture):
        parser.error("--dense runs a standalone density measurement")
    if args.release_cycles and (args.dense or args.spatial or args.limit or args.capture):
        parser.error("--release-cycles runs a standalone memory measurement")
    if args.dense_count and not args.dense:
        parser.error("--dense-count requires --dense")
    if args.frame_only and not args.dense_count:
        parser.error("--frame-only requires --dense-count")
    if args.workspace_box and not args.dense_count:
        parser.error("--workspace-box requires --dense-count")
    if args.capture and not args.spatial:
        parser.error("--capture requires --spatial")
    if not 60 <= args.samples <= 1200:
        parser.error("--samples must be between 60 and 1200")
    if args.workspace and args.samples > 600:
        parser.error("--workspace supports at most 600 samples per case")
    if args.limit is not None and (not (args.spatial or args.workspace) or not 1 <= args.limit <= 1_000_000):
        parser.error("--limit requires --spatial or --workspace and a value between 1 and 1000000")
    if args.workspace and args.limit is not None and args.limit < 10_000:
        parser.error("--workspace requires at least 10000 commits")
    engine = args.godot.resolve(strict=True)
    directory = "desktop-bench-project"
    if args.dense:
        directory = "desktop-dense-project"
    elif args.release_cycles:
        directory = "desktop-release-memory-project"
    elif args.workspace:
        directory = "desktop-workspace-bench-project"
    stage = args.stage.resolve(strict=True) if args.stage else stage_project(directory)
    switch = args.switch_to.resolve(strict=True) if args.switch_to else stage
    inspection = args.inspection_repository.resolve(strict=True) if args.inspection_repository else None
    results = []
    for index, path in enumerate(args.repositories):
        capture = args.capture.resolve() if args.capture and index == len(args.repositories) - 1 else None
        result = run(engine, stage, path.resolve(strict=True), switch, args.spatial,
                     args.samples, capture, args.limit, args.dense, args.dense_count, args.frame_only,
                     args.release_cycles, args.workspace, args.driver, inspection, args.workspace_box)
        results.append(result)
        print(json.dumps(result, ensure_ascii=False), flush=True)
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(json.dumps(results, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
