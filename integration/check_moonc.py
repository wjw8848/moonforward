"""Check the compiler used by this build against the contest minimum."""

import re
import subprocess


def meets_minimum(version):
    match = re.fullmatch(r"v?(\d+)\.(\d+)\.(\d+)(?:-([\w.-]+))?(?:\+[\w.-]+)?", version)
    if not match:
        return False
    release = tuple(int(part) for part in match.group(1, 2, 3))
    if release != (1, 0, 0):
        return release > (1, 0, 0)
    prerelease = match.group(4)
    if prerelease is None:
        return True
    candidate = re.fullmatch(r"rc\.?(\d+)", prerelease)
    return candidate is not None and int(candidate.group(1)) >= 3


if __name__ == "__main__":
    subprocess.run(["moon", "version", "--all"], check=True)
    version = subprocess.check_output(["moonc", "-v"], text=True).split()[0]
    if not meets_minimum(version):
        raise SystemExit(f"Expected moonc >= 1.0.0-rc3, found {version}")
    print(f"Verified moonc {version} >= 1.0.0-rc3")
