"""Exercise the actual macOS swap and launch using disposable app bundles."""
from pathlib import Path
import plistlib
import runpy
import shutil
from unittest.mock import patch
import subprocess
import tempfile
import time

helper = Path(__file__).resolve().parents[1] / "scripts/birch-update.py"
u = runpy.run_path(str(helper))
with tempfile.TemporaryDirectory() as temp:
    root = Path(temp)
    app = root / "Birch.app"
    new = root / "New.app"
    u["install"].__globals__.update(ROOT=root, APP=app)
    for path, number in [(app, 10), (new, 11)]:
        contents = path / "Contents"
        binary = contents / "MacOS/Birch"
        binary.parent.mkdir(parents=True)
        binary.write_text(f'#!/bin/sh\necho {number} > "{root}/opened"\n')
        binary.chmod(0o755)
        (contents / "Info.plist").write_bytes(plistlib.dumps(dict(
            CFBundleIdentifier="com.zach.birch", CFBundleExecutable="Birch",
            CFBundlePackageType="APPL", CFBundleVersion=str(number),
            CFBundleShortVersionString="1.0.31", LSBackgroundOnly=True)))
        subprocess.run(["codesign", "-s", "-", path], check=True)
    # Exercise local branch approval and staging without running a second
    # production build or contacting a remote from the test.
    repo = helper.parents[1]
    commit = u["output"]("git", "-C", repo, "rev-parse", "refs/heads/birch")
    parent = u["output"]("git", "-C", repo, "rev-parse", commit + "^")
    u["save"]("installed.json", dict(u["verify"](app), commit=parent))
    original_run = subprocess.run
    def build(args, **options):
        if args == ["/bin/bash", "./build.sh"]:
            clone = Path(options["cwd"])
            assert clone != repo and u["output"]("git", "-C", clone, "rev-parse", "HEAD") == commit
            shutil.copytree(new, clone / "build/Birch.app")
            return subprocess.CompletedProcess(args, 0)
        return original_run(args, **options)
    with patch.dict(u["check"].__globals__, REMOTE=str(repo)), patch.object(subprocess, "run", build):
        with patch.dict(u["check"].__globals__, output=lambda *a: parent if "ls-remote" in a else u["output"](*a)):
            u["check"](repo)
            assert not (root / "ready.json").exists()
        u["check"](repo)
        assert u["read"]("ready.json")["commit"] == commit
    receipt = u["read"]("ready.json")
    u["save"]("ready.json", dict(receipt, code="wrong"))
    try:
        u["install"](11, lambda _: None)
        raise AssertionError("Accepted a different code hash")
    except ValueError:
        assert u["verify"](app)["build"] == 10
    u["save"]("ready.json", receipt)
    def failed(_):
        raise RuntimeError("Simulated launch error")
    try:
        u["install"](11, failed)
        raise AssertionError("Missing launch error")
    except RuntimeError:
        assert u["verify"](app)["build"] == 10
    # Launch a separate instance of the temporary test bundle.
    # -n ensures the installed browser is never asked to handle the launch.
    u["install"](11, lambda bundle: subprocess.run(["open", "-n", "-g", bundle], check=True))
    for _ in range(100):
        if (root / "opened").exists():
            break
        time.sleep(.1)
    assert (root / "opened").read_text().strip() == "11"
    assert u["verify"](root / "Previous.app")["build"] == 10
    assert u["read"]("installed.json")["build"] == 11
    assert not (root / "ready.json").exists()
    print("Passed signature mismatch, launch rollback, swap, launch and backup checks")
