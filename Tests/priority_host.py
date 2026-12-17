"""Isolate Darwin scheduler behavior on a disposable process. No user PID inputs."""
import ctypes
import os
from pathlib import Path
import subprocess
import tempfile
import time


def measure(lib, target):
    stamp = lib.birth(target)
    if not stamp:
        return 2
    sample = lambda: lib.task_priority(target, stamp)
    start = sample()
    print("priority baseline", start, "nice", os.getpriority(os.PRIO_PROCESS, target), flush=True)
    if start < 0:
        return 2
    if start != 31:
        # PRIORITY_SKIPPED is defined in Telemetry.h. Never overwrite custom priority.
        result = lib.change_priority(target, stamp, 1)
        if result != -1 or sample() != start:
            return 1
        print("Custom priority preserved. Full restoration is required on the release Mac.", flush=True)
        return 0
    lower = lib.change_priority(target, stamp, 1)
    low = sample()
    restore = lib.change_priority(target, stamp, 0)
    immediate = sample()
    time.sleep(0.1)
    later = sample()
    print("lower errno", lower, "priority", low, "restore errno", restore,
          "priority", immediate, "after 100ms", later, flush=True)
    return int((lower, low, restore, immediate, later) != (0, 4, 0, 31, 31))


def probe():
    with tempfile.TemporaryDirectory() as folder:
        library = Path(folder) / "probe.dylib"
        subprocess.run(["xcrun", "clang", "-dynamiclib", "-I", "Sources/Telemetry/include",
                        "Sources/Telemetry/Telemetry.c", "-framework", "IOKit", "-framework",
                        "CoreFoundation", "-o", library], check=True)
        lib = ctypes.CDLL(str(library))
        lib.birth.restype = ctypes.c_uint64
        lib.task_priority.argtypes = [ctypes.c_int, ctypes.c_uint64]
        lib.change_priority.argtypes = [ctypes.c_int, ctypes.c_uint64, ctypes.c_int]
        # The helper and the target are siblings, as in the production diagnostic.
        # The target exits on its own even if the helper cannot restore priority.
        with subprocess.Popen(["/bin/sleep", "1"]) as target:
            child = os.fork()
            if child == 0:
                try:
                    result = measure(lib, target.pid)
                except BaseException:
                    os._exit(2)
                os._exit(result)
            return os.waitstatus_to_exitcode(os.waitpid(child, 0)[1])


if __name__ == "__main__":
    raise SystemExit(probe())
