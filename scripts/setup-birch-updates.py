"""Register this Mac's existing Birch install and its local build agent."""
import os
from pathlib import Path
import plistlib
import runpy
import shutil
import subprocess

repo = Path(__file__).resolve().parents[1]
helper = repo / "scripts/birch-update.py"
u = runpy.run_path(str(helper))
root = u["ROOT"]
label = "com.zach.birch.local-build"
plist = Path.home() / "Library/LaunchAgents" / (label + ".plist")
domain = f"gui/{os.getuid()}"
os.umask(0o077)
root.mkdir(exist_ok=True, mode=0o700)
plist.parent.mkdir(parents=True, exist_ok=True)
installed = u["verify"](u["APP"])
if (root / "ready.json").exists():
    raise SystemExit("A Birch update is already pending")
if u["verify"](repo / "build/Birch.app") != installed:
    raise SystemExit("Install this checkout's build first")
commit = u["output"]("git", "-C", repo, "rev-parse", "refs/heads/birch")
if commit != u["output"]("git", "-C", repo, "rev-parse", "HEAD"):
    raise SystemExit("Check out birch first")
if subprocess.run(["launchctl", "print", f"{domain}/{label}"], stdout=subprocess.DEVNULL,
                  stderr=subprocess.DEVNULL).returncode == 0:
    subprocess.run(["launchctl", "bootout", f"{domain}/{label}"], check=True)
shutil.copyfile(helper, root / "update.py")
(root / "update.py").chmod(0o700)
u["save"]("installed.json", dict(installed, commit=commit))
plist.write_bytes(plistlib.dumps(dict(
    Label=label, RunAtLoad=True, StartInterval=900, ProcessType="Background",
    ProgramArguments=["/usr/bin/python3", "-I", str(root / "update.py"), "check", str(repo)],
    StandardErrorPath=str(root / "build.log"), StandardOutPath=str(root / "build.log"),
)))
subprocess.run(["launchctl", "bootstrap", domain, plist], check=True)
