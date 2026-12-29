#!/usr/bin/python3
"""Local Birch builder and restart helper. Run with /usr/bin/python3 -I."""
import ctypes
import fcntl
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import time
import traceback

ROOT = Path.home() / "Library/Application Support/Birch Updates"
APP = Path("/Applications/Birch.app")
REMOTE = "https://github.com/leweiy/Birch.git"


def output(*args):
    return subprocess.check_output(args, text=True, stderr=subprocess.STDOUT, timeout=90).strip()


def verify(app):
    if app.is_symlink() or not app.is_dir():
        raise ValueError("Invalid app path")
    output("/usr/bin/codesign", "--verify", "--strict", "--deep", "-R=identifier \"com.zach.birch\"", app)
    signature = output("/usr/bin/codesign", "-dv", "--verbose=4", app)
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    if info["CFBundleIdentifier"] != "com.zach.birch" or info["CFBundleExecutable"] != "Birch":
        raise ValueError("Wrong bundle")
    return dict(version=info["CFBundleShortVersionString"], build=int(info["CFBundleVersion"]),
                code=re.search(r"^CDHash=([0-9a-f]+)$", signature, re.M).group(1))


def save(name, data):
    temp = ROOT / (name + ".tmp")
    temp.write_text(json.dumps(data))
    temp.replace(ROOT / name)


def read(name):
    return json.loads((ROOT / name).read_text())


def stage(source, commit):
    old = verify(APP)
    new = verify(source)
    if new["build"] <= old["build"]:
        raise ValueError("Build must be newer")
    pending = ROOT / "Pending.app"
    (ROOT / "ready.json").unlink(missing_ok=True)
    if pending.exists():
        shutil.rmtree(pending)
    subprocess.run(["/usr/bin/ditto", source, pending], check=True)
    if verify(pending) != new:
        raise ValueError("Copy failed verification")
    save("ready.json", dict(new, commit=commit, previous=old["build"], previousCode=old["code"]))


def check(repo):
    # Never execute a remote-only commit. A local fast-forward and a matching
    # published branch are both required. Build outside the working checkout.
    def git(*args):
        return output("/usr/bin/git", "-C", repo, *args)
    commit = git("rev-parse", "refs/heads/birch")
    installed = read("installed.json")
    if commit == installed["commit"]:
        return
    git("merge-base", "--is-ancestor", installed["commit"], commit)
    if git("ls-remote", "--exit-code", REMOTE, "refs/heads/birch").split()[0] != commit:
        return
    if verify(APP)["code"] != installed["code"]:
        raise ValueError("Installed Birch changed outside the updater")
    if (ROOT / "ready.json").exists():
        try:
            ready = read("ready.json")
            if ready["commit"] == commit and verify(ROOT / "Pending.app")["code"] == ready["code"]:
                return
        except (ValueError, KeyError, OSError, subprocess.CalledProcessError):
            pass
        # Remove a stale offer before rebuilding a superseded or damaged copy.
        (ROOT / "ready.json").unlink(missing_ok=True)
    with tempfile.TemporaryDirectory(dir=ROOT) as work:
        git("clone", "--quiet", "--no-checkout", "--local", str(repo), work)
        output("/usr/bin/git", "-C", work, "checkout", "--quiet", "--detach", commit)
        subprocess.run(["/bin/bash", "./build.sh"], cwd=work, check=True, timeout=3600)
        if git("rev-parse", "refs/heads/birch") != commit or git("ls-remote", "--exit-code", REMOTE, "refs/heads/birch").split()[0] != commit:
            raise ValueError("Branch changed during build")
        stage(Path(work) / "build/Birch.app", commit)


def exchange(a, b):
    # macOS RENAME_SWAP keeps the old app available even if the move fails.
    libc = ctypes.CDLL(None, use_errno=True)
    if libc.renamex_np(os.fsencode(a), os.fsencode(b), 2):
        raise OSError(ctypes.get_errno(), "Cannot exchange app bundles")


def install(build, launch):
    pending = ROOT / "Pending.app"
    receipt = read("ready.json")
    old = verify(APP)
    new = verify(pending)
    if (receipt["previous"] != old["build"] or receipt["previousCode"] != old["code"]
            or not old["build"] < build == new["build"]
            or any(receipt[k] != v for k, v in new.items())):
        raise ValueError("Build or signature changed")
    backup = ROOT / "Previous.app"
    if backup.exists():
        shutil.rmtree(backup)
    exchange(APP, pending)
    try:
        if verify(APP) != new:
            raise ValueError("Unexpected installed app")
        launch(APP)
    except Exception:
        exchange(APP, pending)
        raise
    save("installed.json", dict(new, commit=receipt["commit"]))
    (ROOT / "ready.json").unlink()
    pending.rename(backup)


def reopen(app):
    subprocess.run(["/usr/bin/open", app], check=True, timeout=30)


def main():
    os.umask(0o077)
    os.environ["GIT_TERMINAL_PROMPT"] = "0"
    with (ROOT / "lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        if sys.argv[1] == "check":
            check(Path(sys.argv[2]))
        elif sys.argv[1] == "install":
            pid, build = map(int, sys.argv[2:])
            for _ in range(600):
                try:
                    os.kill(pid, 0)
                except ProcessLookupError:
                    break
                time.sleep(0.1)
            else:
                raise TimeoutError("Birch is still running")
            install(build, reopen)


if __name__ == "__main__":
    try:
        main()
    except Exception:
        (ROOT / "last-error.log").write_text(traceback.format_exc())
        if sys.argv[1] == "install":
            reopen(APP)
        raise
