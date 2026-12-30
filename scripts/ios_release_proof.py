"""Writes what scripts/ios_release_check.sh saw. Fails unless every test passed on every device."""
import hashlib
import json
import pathlib
import plistlib
import re
import sys
import time

out, app, commit, *results = sys.argv[1:]
out = pathlib.Path(out)
info = plistlib.loads((pathlib.Path(app) / "Info.plist").read_bytes())
devices = {}
for result in results:
    name, code = result.split("=")
    log = (out / name / "test.log").read_text(errors="replace")
    outcome = {word: sorted(set(re.findall(rf"Test Case '-\[\S+ (\w+)\]' {word}", log))) for word in ("passed", "failed", "skipped")}
    pictures = {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in sorted((out / name).glob("*.png"))}
    devices[name] = {"exit": int(code), **outcome, "screenshots": pictures}
proof = {
    "commit": commit,
    "version": info["CFBundleShortVersionString"],
    "build": info["CFBundleVersion"],
    "configuration": "Release-AppStore simulator build",
    "directory": out.name,
    "finished_at": time.time(),
    "devices": devices,
}
for path in (out / "proof.json", out.parent / "latest.json"):
    path.write_text(json.dumps(proof, indent=2) + "\n")
print(json.dumps({name: [d["exit"], len(d["passed"]), d["failed"]] for name, d in devices.items()}))
sys.exit(any(d["exit"] or d["failed"] or d["skipped"] or not d["passed"] for d in devices.values()))
