"""Stand-in for kuna.exe: records argv, replays captured fixtures, simulates failures.

Environment:
    FAKE_KUNA_LOG: file to append one JSON argv line per call.
    FAKE_KUNA_FIXTURES: directory of <capture>.json files.
    FAKE_KUNA_EXIT: exit code to return (default 0).
    FAKE_KUNA_SLEEP: seconds to sleep before answering.
    FAKE_KUNA_VERSION: version line for --version (default "kuna 1.808").
"""

import json
import os
import sys
import time
from pathlib import Path

CAPTURE_FOR = {
    ("functions", True): "functions-summary",
    ("functions", False): "functions",
    ("decompile-all", False): "decompile-all",
    ("catalog", False): "catalog",
    ("strings", False): "strings",
    ("crypto", False): "crypto",
    ("xrefs", False): "xrefs-to",
    ("disassemble", False): "disassemble",
    ("read", False): "read",
}


def main() -> int:
    argv = sys.argv[1:]
    log = os.environ.get("FAKE_KUNA_LOG")
    if log:
        with open(log, "a", encoding="utf-8") as fh:
            fh.write(json.dumps({"argv": argv, "specs": os.environ.get("KUNA_SPECS")}) + "\n")
    time.sleep(float(os.environ.get("FAKE_KUNA_SLEEP", "0")))
    if argv == ["--version"]:
        print(os.environ.get("FAKE_KUNA_VERSION", "kuna 1.808"))
        return 0
    code = int(os.environ.get("FAKE_KUNA_EXIT", "0"))
    if code:
        print(f"error: simulated failure {code}", file=sys.stderr)
        return code
    capture = CAPTURE_FOR.get((argv[0], "--summary" in argv))
    if capture:
        root = Path(os.environ["FAKE_KUNA_FIXTURES"])
        sys.stdout.write((root / f"{capture}.json").read_text(encoding="utf-8"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
