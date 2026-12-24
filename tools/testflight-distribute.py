#!/usr/bin/env python3
"""Gives an uploaded TestFlight build to the external testers.

    python3 tools/testflight-distribute.py 10700.5            # wait for iOS and tvOS, add them to "DELOS testers"
    python3 tools/testflight-distribute.py 10700.5 --group "DELOS testers" --timeout 3600
    python3 tools/testflight-distribute.py 10700.5 --watch-public       # tell the bot once the testers can install it
    python3 tools/testflight-distribute.py 10700.5 --wait-public        # the same, here in the foreground
    python3 tools/testflight-distribute.py 10700.5 --check-public       # one look, tells nobody

Waits until App Store Connect has processed the build on every platform it was uploaded for, adds each to the external
group and, when the build still needs Beta App Review (the first build of a new version), submits it. The App Store
Connect API key comes from ~/.appstoreconnect/delos.env (ASC_KEY_ID, ASC_ISSUER_ID) and
~/.appstoreconnect/private_keys/AuthKey_<id>.p8. Standard library plus the system openssl only.

A build in the group is not public yet: Beta App Review can take a day. --watch-public leaves a background process
behind that survives the terminal, asks App Store Connect every five minutes and, once every platform is in testing in the
external group, runs DELOS_ANNOUNCE_COMMAND (a line in delos.env) with `<version> --testflight <build>` added. The DELOS bot
then announces the version when the other platforms are out too. The process ends with that; a watch for a newer build
replaces it. Log: ~/Library/Logs/DELOS/testflight-public.log
It is not a launchd agent on purpose: macOS keeps agents off the local network until the user allows it (Apple TN3179), and
the bot may run on a machine there. After a restart of the Mac, start it again.
"""
import argparse
import base64
import http.client
import json
import os
import shlex
import signal
import subprocess
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

APP_ID = "6848021636"
API = "https://api.appstoreconnect.apple.com"
HOME = Path.home() / ".appstoreconnect"
POLL_SECONDS = 300
LOG = Path.home() / "Library/Logs/DELOS/testflight-public.log"
PID_FILE = LOG.with_suffix(".pid")


def settings() -> dict[str, str]:
    values = {}
    for line in (HOME / "delos.env").read_text().splitlines():
        if "=" in line and not line.lstrip().startswith("#"):
            name, _, value = line.partition("=")
            values[name.strip().removeprefix("export ").strip()] = value.strip().strip("'\"")
    return values


def b64(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def der_to_raw(der: bytes) -> bytes:
    """An ECDSA signature from openssl (DER) as the JWS form: r and s, 32 bytes each."""
    def integer(at: int) -> tuple[bytes, int]:
        assert der[at] == 0x02
        length = der[at + 1]
        return der[at + 2:at + 2 + length], at + 2 + length
    at = 2 if der[1] < 0x80 else 3
    r, at = integer(at)
    s, _ = integer(at)
    return r.lstrip(b"\0").rjust(32, b"\0") + s.lstrip(b"\0").rjust(32, b"\0")


def token(key_id: str, issuer: str) -> str:
    now = int(time.time())
    header = b64(json.dumps({"alg": "ES256", "kid": key_id, "typ": "JWT"}).encode())
    claims = b64(json.dumps({"iss": issuer, "iat": now, "exp": now + 1100, "aud": "appstoreconnect-v1"}).encode())
    signing = f"{header}.{claims}".encode()
    key = HOME / "private_keys" / f"AuthKey_{key_id}.p8"
    der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", str(key)], input=signing, capture_output=True,
                         check=True).stdout
    return f"{header}.{claims}.{b64(der_to_raw(der))}"


class Client:
    def __init__(self) -> None:
        values = settings()
        self.key_id, self.issuer = values["ASC_KEY_ID"], values["ASC_ISSUER_ID"]
        self.made = 0.0
        self.jwt = ""

    def call(self, method: str, path: str, body: dict | None = None) -> dict:
        if time.time() - self.made > 900:
            self.jwt, self.made = token(self.key_id, self.issuer), time.time()
        request = urllib.request.Request(API + path, method=method, data=json.dumps(body).encode() if body else None,
                                         headers={"Authorization": f"Bearer {self.jwt}", "Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(request, timeout=60) as response:
                text = response.read()
                return json.loads(text) if text else {}
        except urllib.error.HTTPError as error:
            raise ApiError(error.code, f"testflight-distribute: {method} {path}: {error.code} {error.read().decode()[:400]}")


class ApiError(SystemExit):
    def __init__(self, status: int, message: str) -> None:
        super().__init__(message)
        self.status = status


def builds(client: Client, version: str) -> list[dict]:
    data = client.call("GET", f"/v1/builds?filter[app]={APP_ID}&filter[version]={version}&include=preReleaseVersion")
    platforms = {i["id"]: i["attributes"]["platform"] for i in data.get("included", []) if i["type"] == "preReleaseVersions"}
    return [{"id": b["id"], "state": b["attributes"]["processingState"],
             "platform": platforms.get(b["relationships"]["preReleaseVersion"]["data"]["id"], "?")} for b in data["data"]]


def public_version(client: Client, build: str, wanted: set[str], group: str) -> tuple[str | None, str]:
    """(the version when the external testers can install the build on every wanted platform, else None; what was found)."""
    data = client.call("GET", f"/v1/builds?filter[app]={APP_ID}&filter[version]={build}&include=preReleaseVersion,buildBetaDetail")
    included = {(i["type"], i["id"]): i["attributes"] for i in data.get("included", [])}
    states, versions = {}, set()
    for found in data["data"]:
        links = found["relationships"]
        train = included[("preReleaseVersions", links["preReleaseVersion"]["data"]["id"])]
        if train["platform"] not in wanted:
            continue
        detail = links["buildBetaDetail"].get("data")
        state = included[("buildBetaDetails", detail["id"])]["externalBuildState"] if detail else "PROCESSING"
        if found["attributes"].get("expired"):
            state = "EXPIRED"
        elif state == "IN_BETA_TESTING":
            groups = client.call("GET", f"/v1/betaGroups?filter[builds]={found['id']}")["data"]
            if not any(g["attributes"]["name"] == group and not g["attributes"]["isInternalGroup"] for g in groups):
                state = f"NOT_IN_GROUP {group!r}"
        states[train["platform"]] = state
        versions.add(train["version"])
    text = ", ".join(f"{p} {states.get(p, 'NOT_UPLOADED')}" for p in sorted(wanted))
    if len(versions) > 1:
        return None, f"{text}, but of different versions {sorted(versions)}"
    public = all(states.get(p) == "IN_BETA_TESTING" for p in wanted)
    return (versions.pop() if public else None), text


def tell(command: str, version: str, build: str) -> bool:
    """Runs the announce command; it succeeds as soon as the bot has stored the build."""
    try:
        done = subprocess.run([*shlex.split(command), version, "--testflight", build], capture_output=True, text=True,
                              stdin=subprocess.DEVNULL, timeout=180)
    except (OSError, subprocess.TimeoutExpired) as error:
        say(f"the bot was not told: {error}")
        return False
    say(f"told the bot ({done.returncode}): {(done.stdout + done.stderr).strip()}")
    return done.returncode == 0


def say(text: str) -> None:
    print(f"{time.strftime('%Y-%m-%d %H:%M:%S')} {text}", flush=True)


def wait_public(client: Client, build: str, wanted: set[str], group: str, command: str) -> int:
    """Asks until the build is public and the bot knows it. A failed question or a bot that is away only means asking again."""
    last = ""
    while True:
        try:
            version, text = public_version(client, build, wanted, group)
        except (ApiError, OSError, http.client.HTTPException, ValueError) as error:
            version, text = None, f"App Store Connect did not answer: {error}"
        if text != last:
            say(f"{build}: {text}")
            last = text
        if version and tell(command, version, build):
            return 0
        if "EXPIRED" in text:
            say(f"{build} has expired and never becomes public")
            return 1
        time.sleep(POLL_SECONDS)


def end_earlier_watch() -> None:
    """Stops the watch of an earlier build, if its process is still one."""
    try:
        pid = int(PID_FILE.read_text())
    except (FileNotFoundError, ValueError):
        return
    running = subprocess.run(["ps", "-p", str(pid), "-o", "command="], capture_output=True, text=True).stdout
    if "testflight-distribute.py" in running and "--wait-public" in running:
        os.kill(pid, signal.SIGTERM)


def watch_public(build: str, platforms: str, group: str, command: str) -> None:
    """Starts --wait-public in a session of its own, so it outlives the terminal and the script that started it."""
    LOG.parent.mkdir(parents=True, exist_ok=True)
    end_earlier_watch()
    with LOG.open("a") as log:
        process = subprocess.Popen(
            [sys.executable, os.path.abspath(__file__), build, "--wait-public", "--platforms", platforms, "--group", group,
             "--announce-command", command],
            cwd=Path.home(), stdin=subprocess.DEVNULL, stdout=log, stderr=log, start_new_session=True)
    PID_FILE.write_text(f"{process.pid}\n")
    print(f"{build}: the bot is told once the testers can install it (process {process.pid}; log: {LOG})")
    print(f"after a restart of the Mac, start it again: python3 tools/testflight-distribute.py {build} --watch-public")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("build")
    parser.add_argument("--group", default="DELOS testers")
    parser.add_argument("--platforms", default="IOS,TV_OS")
    parser.add_argument("--timeout", type=int, default=3600)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--watch-public", action="store_true", help="start --wait-public in the background")
    mode.add_argument("--wait-public", action="store_true", help="wait until the testers can install it, then tell the bot")
    mode.add_argument("--check-public", action="store_true", help="look once and tell nobody; exit code 0 when public")
    parser.add_argument("--announce-command", help="default: DELOS_ANNOUNCE_COMMAND in ~/.appstoreconnect/delos.env")
    args = parser.parse_args()
    wanted = set(args.platforms.split(","))
    if args.check_public:
        version, text = public_version(Client(), args.build, wanted, args.group)
        print(f"{args.build}: {text}" + (f"; {version} is public" if version else "; not public yet"))
        return 0 if version else 1
    if args.watch_public or args.wait_public:
        command = args.announce_command or settings().get("DELOS_ANNOUNCE_COMMAND")
        if not command:
            raise SystemExit("testflight-distribute: DELOS_ANNOUNCE_COMMAND is missing in ~/.appstoreconnect/delos.env")
        if args.watch_public:
            watch_public(args.build, args.platforms, args.group, command)
            return 0
        return wait_public(Client(), args.build, wanted, args.group, command)
    client = Client()
    deadline = time.time() + args.timeout
    while True:
        found = builds(client, args.build)
        ready = {b["platform"]: b for b in found if b["state"] == "VALID"}
        failed = [b for b in found if b["state"] in ("FAILED", "INVALID")]
        if failed:
            raise SystemExit(f"testflight-distribute: processing failed: {failed}")
        if wanted <= ready.keys():
            break
        if time.time() > deadline:
            raise SystemExit(f"testflight-distribute: {args.build} not processed in time: {found}")
        print(f"waiting for processing: {sorted(ready)} of {sorted(wanted)}", flush=True)
        time.sleep(60)
    groups = client.call("GET", f"/v1/betaGroups?filter[app]={APP_ID}&filter[name]={urllib.request.quote(args.group)}")["data"]
    if not groups:
        raise SystemExit(f"testflight-distribute: no beta group named {args.group!r}")
    group = groups[0]["id"]
    for platform in sorted(wanted):
        build = ready[platform]["id"]
        # A build that has just turned VALID can still be unknown to the group endpoint for about 20 minutes (404, 10700.6)
        while True:
            try:
                client.call("POST", f"/v1/betaGroups/{group}/relationships/builds", {"data": [{"type": "builds", "id": build}]})
                break
            except ApiError as error:
                if error.status != 404 or time.time() > deadline:
                    raise
                print(f"{platform}: not yet addable to {args.group!r}, retrying", flush=True)
                time.sleep(60)
        detail = client.call("GET", f"/v1/builds/{build}/buildBetaDetail")["data"]["attributes"]
        if detail["externalBuildState"] == "READY_FOR_BETA_SUBMISSION":
            client.call("POST", "/v1/betaAppReviewSubmissions",
                        {"data": {"type": "betaAppReviewSubmissions",
                                  "relationships": {"build": {"data": {"type": "builds", "id": build}}}}})
            detail = client.call("GET", f"/v1/builds/{build}/buildBetaDetail")["data"]["attributes"]
        print(f"{args.build} {platform}: in {args.group!r}, external state {detail['externalBuildState']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
