"""Stand-in for `kuna decompile-project --stream`: replays the captured winver export.

argv mirrors Kuna's: decompile-project <bin> --stream --jobs <n> -o <dir>.

Environment:
    FAKE_EXPORT_SLEEP: seconds to hold the .streaming document before finishing.
    FAKE_EXPORT_FAIL: when set, leave .streaming at phase "failed" and exit 1, as a load
        failure does.
"""

import json
import os
import shutil
import sys
import time
from pathlib import Path

SRC = Path(__file__).parent / "fixtures" / "winver" / "export"


def status(phase: str, error: str | None = None) -> str:
    return json.dumps({"schema": 1, "phase": phase, "pid": os.getpid(), "error": error})


def main() -> int:
    out = Path(sys.argv[sys.argv.index("-o") + 1])
    out.mkdir(parents=True)
    marker = out / ".streaming"
    if os.environ.get("FAKE_EXPORT_FAIL"):
        marker.write_text(status("failed", "No sleigh specification for x86:LE:64:default"))
        print("kuna.exe: error: could not build an architecture", file=sys.stderr)
        return 1
    marker.write_text(status("decompiling"))
    time.sleep(float(os.environ.get("FAKE_EXPORT_SLEEP", "0")))
    for f in SRC.iterdir():
        shutil.copy(f, out / f.name)
    marker.unlink()
    return 0


if __name__ == "__main__":
    sys.exit(main())
