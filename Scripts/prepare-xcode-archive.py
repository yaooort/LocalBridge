#!/usr/bin/env python3
"""Wrap an already-signed SwiftPM app in an archive for Xcode's account-based notarization."""
import argparse
import datetime
from pathlib import Path
import plistlib
import re
import subprocess

parser = argparse.ArgumentParser()
parser.add_argument("--team-id", required=True)
parser.add_argument("--signing-identity", required=True)
args = parser.parse_args()
root = Path(__file__).resolve().parent.parent
app = root / "dist/LocalBridge.app"
info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
signed = subprocess.run(["codesign", "-dv", "--verbose=4", str(app)], capture_output=True, text=True, check=True).stderr
assert f"TeamIdentifier={args.team_id}" in signed
assert "Authority=Developer ID Application:" in signed
assert "runtime" in signed and "Timestamp=" in signed
archive = root / ".build" / f"LocalBridge-{info['CFBundleShortVersionString']}.xcarchive"
if archive.exists():
    raise SystemExit(f"Archive already exists: {archive}")
archive.mkdir(parents=True)
(archive / "Products/Applications").mkdir(parents=True)
subprocess.run(["ditto", str(app), str(archive / "Products/Applications/LocalBridge.app")], check=True)
metadata = {
    "ArchiveVersion": 2,
    "CreationDate": datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None),
    "Name": "LocalBridge",
    "SchemeName": "LocalBridge",
    "ApplicationProperties": {
        "ApplicationPath": "Applications/LocalBridge.app",
        "CFBundleIdentifier": info["CFBundleIdentifier"],
        "CFBundleShortVersionString": info["CFBundleShortVersionString"],
        "CFBundleVersion": info["CFBundleVersion"],
        "SigningIdentity": args.signing_identity,
        "Team": args.team_id,
    },
}
(archive / "Info.plist").write_bytes(plistlib.dumps(metadata))
options = {
    "method": "developer-id",
    "destination": "upload",
    "signingStyle": "manual",
    "signingCertificate": args.signing_identity,
    "teamID": args.team_id,
    "manageAppVersionAndBuildNumber": False,
    "stripSwiftSymbols": False,
}
option_path = root / ".build/LocalBridge-NotarizationExport.plist"
option_path.write_bytes(plistlib.dumps(options))
print(f"Archive: {archive}")
print(f"Export options: {option_path}")
