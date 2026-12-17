#!/usr/bin/env python3
"""Gives an uploaded TestFlight build to the external testers.

    python3 tools/testflight-distribute.py 10700.5            # wait for iOS and tvOS, add them to "DELOS testers"
    python3 tools/testflight-distribute.py 10700.5 --group "DELOS testers" --timeout 3600

Waits until App Store Connect has processed the build on every platform it was uploaded for, adds each to the external
group and, when the build still needs Beta App Review (the first build of a new version), submits it. The App Store
Connect API key comes from ~/.appstoreconnect/delos.env (ASC_KEY_ID, ASC_ISSUER_ID) and
~/.appstoreconnect/private_keys/AuthKey_<id>.p8. Standard library plus the system openssl only.
"""
import argparse
import base64
import json
import os
import subprocess
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

APP_ID = "6848021636"
API = "https://api.appstoreconnect.apple.com"
HOME = Path.home() / ".appstoreconnect"


def env() -> tuple[str, str]:
    values = {}
    for line in (HOME / "delos.env").read_text().splitlines():
        if "=" in line and not line.lstrip().startswith("#"):
            name, _, value = line.partition("=")
            values[name.strip().removeprefix("export ").strip()] = value.strip().strip("'\"")
    return values["ASC_KEY_ID"], values["ASC_ISSUER_ID"]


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
        self.key_id, self.issuer = env()
        self.made = 0.0
        self.jwt = ""

    def call(self, method: str, path: str, body: dict | None = None) -> dict:
        if time.time() - self.made > 900:
            self.jwt, self.made = token(self.key_id, self.issuer), time.time()
        request = urllib.request.Request(API + path, method=method, data=json.dumps(body).encode() if body else None,
                                         headers={"Authorization": f"Bearer {self.jwt}", "Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(request) as response:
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


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("build")
    parser.add_argument("--group", default="DELOS testers")
    parser.add_argument("--platforms", default="IOS,TV_OS")
    parser.add_argument("--timeout", type=int, default=3600)
    args = parser.parse_args()
    client = Client()
    wanted = set(args.platforms.split(","))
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
