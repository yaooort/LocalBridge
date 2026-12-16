#!/usr/bin/env python3
"""Verify the actual mounted release image without touching a real SSH connection."""
import datetime
import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import socket
import subprocess
import sys
import tempfile
import threading
import uuid
from zoneinfo import ZoneInfo


def run(*arguments, timeout=30):
    return subprocess.run(arguments, capture_output=True, text=True, check=True, timeout=timeout)


def verify_helper(helper):
    """Exercise the packaged helper's password channel with a disposable fixture value."""
    with tempfile.TemporaryDirectory(prefix="lb-verify-", dir="/tmp") as temp:
        os.chmod(temp, 0o700)
        endpoint = str(Path(temp) / "auth.sock")
        token = str(uuid.uuid4())
        expected = "LocalBridge-disposable-verification-value"
        server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        server.settimeout(8)
        server.bind(endpoint)
        os.chmod(endpoint, 0o600)
        server.listen(1)
        errors = []

        def respond():
            try:
                connection, _ = server.accept()
                with connection:
                    connection.settimeout(5)
                    with connection.makefile("rb") as stream:
                        request = json.loads(stream.readline(16384))
                    assert request["token"] == token
                    assert "password" in request["prompt"].lower()
                    connection.sendall(json.dumps({"password": expected}).encode() + b"\n")
            except Exception as error:
                errors.append(type(error).__name__)

        thread = threading.Thread(target=respond, daemon=True)
        thread.start()
        try:
            environment = os.environ.copy()
            environment.update({"LOCALBRIDGE_ASKPASS_SOCKET": endpoint, "LOCALBRIDGE_ASKPASS_TOKEN": token})
            result = subprocess.run([str(helper), "root@fixture's password:"], env=environment,
                                    capture_output=True, text=True, check=True, timeout=10)
            assert result.stdout == expected + "\n", "Packaged authentication helper did not return the fixture value"
            thread.join(timeout=2)
            assert not errors and not thread.is_alive(), "Credential fixture failed"
        finally:
            server.close()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("image", type=Path)
    parser.add_argument("--allow-unnotarized", action="store_true", help="Run local development checks without certifying the artifact for distribution")
    arguments = parser.parse_args()
    project = Path(__file__).resolve().parent.parent
    image = arguments.image.resolve()
    report_directory = project / "verification"
    report_directory.mkdir(exist_ok=True)
    run("/usr/bin/hdiutil", "verify", str(image))
    report = {
        "checked_at": datetime.datetime.now(ZoneInfo("Asia/Shanghai")).isoformat(),
        "dmg": image.name,
        "sha256": hashlib.sha256(image.read_bytes()).hexdigest(),
        "size_bytes": image.stat().st_size,
        "image_integrity": "passed",
        "executables": {},
        "release_validation_required": not arguments.allow_unnotarized,
    }
    with tempfile.TemporaryDirectory(prefix="LocalBridgeDMG-") as temp:
        mount = Path(temp) / "volume"
        mount.mkdir()
        run("/usr/bin/hdiutil", "attach", "-readonly", "-nobrowse", "-noautoopen", "-mountpoint", str(mount), str(image))
        try:
            app = mount / "LocalBridge.app"
            with (app / "Contents/Info.plist").open("rb") as handle:
                info = plistlib.load(handle)
            report["version"] = info["CFBundleShortVersionString"]
            report["minimum_macos"] = info["LSMinimumSystemVersion"]
            assert info["LSMinimumSystemVersion"] == "14.0"
            assert info["LSUIElement"] is True
            assert (mount / "Applications").is_symlink()
            assert os.readlink(mount / "Applications") == "/Applications"
            assert (mount / "安装说明.txt").is_file()
            report["drag_to_applications_link"] = "passed"
            run("/usr/bin/codesign", "--verify", "--deep", "--strict", str(app))
            report["bundle_signature"] = "passed"
            signature = run("/usr/bin/codesign", "-dv", "--verbose=4", str(app)).stderr
            team = re.search(r"^TeamIdentifier=(.*)$", signature, re.MULTILINE)
            report["signing"] = {
                "developer_id": "Authority=Developer ID Application:" in signature,
                "team_identifier": team.group(1) if team else None,
                "hardened_runtime": "runtime" in signature,
                "secure_timestamp": "Timestamp=" in signature,
            }
            if not arguments.allow_unnotarized:
                assert all(report["signing"][key] for key in ("developer_id", "hardened_runtime", "secure_timestamp"))
                run("/usr/bin/xcrun", "stapler", "validate", str(app))
                report["app_notarization_ticket"] = "stapled and validated"
                policy = run("/usr/bin/xcrun", "syspolicy_check", "distribution", "--json", str(app))
                report["distribution_policy_check"] = json.loads(policy.stdout)
                # A disabled local Gatekeeper must never be treated as proof that an
                # ad-hoc package is distributable; ticket and syspolicy checks above
                # are required independently of this diagnostic host setting.
                gatekeeper = subprocess.run(["/usr/sbin/spctl", "--status"], capture_output=True, text=True, timeout=10)
                # spctl uses exit status 1 to report that assessment is disabled.
                assert gatekeeper.returncode in (0, 1)
                report["host_gatekeeper_state"] = (gatekeeper.stdout + gatekeeper.stderr).strip()
            for name in ("LocalBridge", "LocalBridgeAskPass"):
                executable = app / "Contents/MacOS" / name
                architectures = run("/usr/bin/lipo", "-archs", str(executable)).stdout.split()
                assert set(architectures) == {"arm64", "x86_64"}, f"Missing architecture in {name}"
                details = {"architectures": architectures, "signature": "passed", "minimum_macos": {}}
                run("/usr/bin/codesign", "--verify", "--strict", "--all-architectures", str(executable))
                executable_signature = run("/usr/bin/codesign", "-dv", "--verbose=4", str(executable)).stderr
                details["developer_id"] = "Authority=Developer ID Application:" in executable_signature
                details["hardened_runtime"] = "runtime" in executable_signature
                details["secure_timestamp"] = "Timestamp=" in executable_signature
                if not arguments.allow_unnotarized:
                    assert details["developer_id"] and details["hardened_runtime"] and details["secure_timestamp"]
                for architecture in architectures:
                    output = run("/usr/bin/xcrun", "vtool", "-arch", architecture, "-show-build", str(executable)).stdout
                    minimum = re.search(r"\bminos\s+(\S+)", output)
                    assert minimum and minimum.group(1) == "14.0", f"Incorrect deployment target in {name}/{architecture}"
                    details["minimum_macos"][architecture] = minimum.group(1)
                report["executables"][name] = details
            # A fresh verification-only defaults suite keeps this launch isolated from
            # the user's configured server and from the already-installed application.
            screenshot = report_directory / "dmg-dashboard.png"
            run(str(app / "Contents/MacOS/LocalBridge"), "--capture-window", str(screenshot), timeout=20)
            assert screenshot.is_file() and screenshot.stat().st_size > 10000
            report["native_main_app_launch"] = "passed on current Intel Mac"
            verify_helper(app / "Contents/MacOS/LocalBridgeAskPass")
            report["native_authentication_helper"] = "passed on current Intel Mac"
            report["apple_silicon_hardware_test"] = "not performed; arm64 compiled and inspected"
        finally:
            detached = subprocess.run(["/usr/bin/hdiutil", "detach", str(mount)], capture_output=True, text=True, timeout=20)
            if detached.returncode:
                run("/usr/bin/hdiutil", "detach", "-force", str(mount))
    destination = report_directory / "dmg-validation.json"
    destination.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n")
    print(json.dumps({"result": "passed", "report": str(destination), "dmg": str(image),
                      "architectures": ["arm64", "x86_64"], "size_bytes": report["size_bytes"]}, ensure_ascii=False))


if __name__ == "__main__":
    main()
