#!/usr/bin/env python3
"""Capture all six native looks with generated media and isolated preferences.

Usage: python3 scripts/dev/visual-matrix.py /tmp/dalnok-visual-gallery [-j 2]
Creates desktop/compact windows, secondary surfaces, Settings pages and stepped
figure-motion frames. These are AppKit captures, not compositor recordings.
"""
import argparse
import concurrent.futures
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import time


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("-j", "--jobs", type=int, choices=range(1, 5), default=2)
    parser.add_argument("--scale", type=int, choices=[1, 2], default=2, help="capture scale (2 = Retina)")
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[2]
    binaries = root / ".build/debug"
    if not (binaries / "Dalnok").is_file():
        parser.error("run swift build first")
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    fixture = output / "fixture"
    subprocess.run([str(binaries / "dalnok-cli"), "make-test-project", str(fixture), "--preset", "band"],
                   check=True, stdout=subprocess.DEVNULL)
    project = fixture / "band.dalnok"
    suffix = hashlib.sha256(str(output).encode()).hexdigest()[:8]

    def capture(look):
        theme, variant = look
        folder = output / (theme + "-" + variant)
        folder.mkdir(exist_ok=True)
        runbin = folder / "bin"
        runbin.mkdir(exist_ok=True)
        name = "Dalnok-Visual-" + theme + "-" + variant + "-" + suffix
        for item in ["Dalnok", "dalnok-plughost", "dalnok-scan", "Dalnok_Dalnok.bundle", "PackageFrameworks"]:
            source = binaries / item
            target = runbin / (name if item == "Dalnok" else item)
            if not source.exists():
                continue
            if item == "Dalnok":
                shutil.copy2(source, target)
            elif not target.exists():
                target.symlink_to(source, target_is_directory=source.is_dir())
        subprocess.run(["defaults", "delete", name], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        env = os.environ | {"DALNOK_BACKGROUND": "1", "DALNOK_THEME": theme, "DALNOK_VARIANT": variant,
                            "DALNOK_RECOVERY_DIR": str(folder / "recovery"), "DALNOK_RECORDINGS_DIR": str(folder / "recordings"),
                            "DALNOK_GALLERY_MOTION": "1", "DALNOK_GALLERY_SETTINGS": "1", "DALNOK_SNAPSHOT_SCALE": str(args.scale)}
        try:
            started = time.time()
            with (folder / "capture.log").open("w") as log:
                result = subprocess.run(["caffeinate", "-du", str(runbin / name), str(project), "--gallery", str(folder)],
                                        env=env, stdout=log, stderr=subprocess.STDOUT)
            fresh = {p.stem for p in folder.glob("*.png") if p.stat().st_mtime >= started}
            required = {"00-hero", "01-start", "02-arrangement", "07-plugin-browser", "08-piano-roll", "09-settings", "10-palette", "11-compact"}
            count = len(fresh)
            ok = result.returncode == 0 and count >= 30 and required.issubset(fresh)
            print(f"{theme}-{variant}: {'PASS' if ok else 'FAIL'} ({count} captures)", flush=True)
            return ok
        finally:
            subprocess.run(["defaults", "delete", name], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    looks = [("graphite", "dark"), ("warmAnalog", "dark"), ("prism", "dark"), ("prism", "light"),
             ("atelier", "dark"), ("atelier", "light")]
    with concurrent.futures.ThreadPoolExecutor(max_workers=args.jobs) as executor:
        results = list(executor.map(capture, looks))
    return 0 if all(results) else 1


if __name__ == "__main__":
    raise SystemExit(main())
