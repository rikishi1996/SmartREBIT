import base64
import fcntl
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import time
from pathlib import Path


ROOT = Path("/srv/smartrebit-update")
PUBLIC = ROOT / "public"
RELEASES = PUBLIC / "releases"
CHANNEL = PUBLIC / "channel"
VALID = re.compile(r"(0|[1-9][0-9]{0,4})(\.(0|[1-9][0-9]{0,4})){3}\Z")
CONTEXT = b"Smart REBIT update manifest v1\n"
WINDOWS_ARTIFACTS = {
    "tecnico": "SmartREBIT-Tecnico-Setup.exe",
    "cliente": "SmartREBIT-Cliente-Setup.exe",
    "quick": "SmartREBIT-qs.exe",
    "source": "SmartREBIT-Sorgenti.zip",
}
ANDROID_ARTIFACTS = {
    "android": "SmartREBIT-Android.apk",
    "source": "SmartREBIT-Android-Sorgenti.zip",
}
MAX_INPUT = 512 * 1024 * 1024


def signed_manifest(path: Path, work: Path, artifacts: dict[str, str]) -> dict:
    if path.stat().st_size > 32_768:
        raise ValueError("Manifest troppo grande")
    envelope = json.loads(path.read_bytes())
    payload = base64.b64decode(envelope["payload"], validate=True)
    signature = base64.b64decode(envelope["signature"], validate=True)
    if len(signature) != 64:
        raise ValueError("Firma non valida")
    (work / "signed").write_bytes(CONTEXT + payload)
    (work / "signature").write_bytes(signature)
    subprocess.run(
        ["/usr/bin/openssl", "pkeyutl", "-verify", "-pubin", "-keyform", "DER",
         "-inkey", "/etc/smartrebit-update/release-key.der", "-rawin",
         "-in", str(work / "signed"), "-sigfile", str(work / "signature")],
        check=True, stdout=subprocess.DEVNULL,
    )
    manifest = json.loads(payload)
    version = manifest["version"]
    if manifest["schema"] != 1 or manifest["product"] != "Smart REBIT" or \
            not VALID.fullmatch(version) or max(int(s) for s in version.split(".")) > 65535:
        raise ValueError("Prodotto o versione non validi")
    if not time.time() < manifest["expires"]:
        raise ValueError("Manifest scaduto")
    listed = manifest["artifacts"]
    if len(listed) != len(artifacts) or {item["edition"] for item in listed} != artifacts.keys():
        raise ValueError("Elenco dei pacchetti incompleto")
    for entry in listed:
        edition = entry["edition"]
        expected_arch = {"source": "source", "android": "aarch64"}.get(edition, "x86_64")
        if entry["file"] != artifacts[edition] or entry["arch"] != expected_arch:
            raise ValueError("Edizione o architettura non valida")
        artifact = path.parent / entry["file"]
        if not artifact.is_file() or artifact.stat().st_size != entry["bytes"]:
            raise ValueError("File assente o dimensione errata")
        with artifact.open("rb") as stream:
            digest = hashlib.file_digest(stream, "sha256").hexdigest()
        if entry["sha256"] != digest:
            raise ValueError("SHA-256 errato")
    return manifest


def promote(manifest: Path, channel: Path) -> None:
    replacement = channel.with_name(".manifest.json.pending")
    shutil.copyfile(manifest, replacement)
    replacement.chmod(0o644)
    os.replace(replacement, channel)


def upload(work: Path, artifacts: dict[str, str], releases: Path, channel: Path) -> str:
    inputs = {*artifacts.values(), "manifest.json", "SHA256SUMS.txt"}
    stage = work / "release"
    stage.mkdir()
    seen = set()
    total = 0
    with tarfile.open(fileobj=sys.stdin.buffer, mode="r|") as archive:
        for item in archive:
            if not item.isreg() or item.name not in inputs or item.name in seen:
                raise ValueError("Archivio con contenuti inattesi")
            total += item.size
            if total > MAX_INPUT or item.size <= 0 or shutil.disk_usage(ROOT).free < item.size + MAX_INPUT:
                raise ValueError("Dimensione o spazio disponibile non validi")
            with archive.extractfile(item) as source, (stage / item.name).open("xb") as target:
                shutil.copyfileobj(source, target, 1024 * 1024)
            (stage / item.name).chmod(0o644)
            seen.add(item.name)
    if seen != inputs:
        raise ValueError("Archivio incompleto")
    manifest = signed_manifest(stage / "manifest.json", work, artifacts)
    if channel.is_file():
        old = json.loads(base64.b64decode(json.loads(channel.read_bytes())["payload"]))
        if tuple(map(int, manifest["version"].split("."))) <= tuple(map(int, old["version"].split("."))):
            raise ValueError("Versione già attiva o precedente")
    release = releases / manifest["version"]
    if release.exists():
        prior = signed_manifest(release / "manifest.json", work, artifacts)
        if prior != manifest:
            raise ValueError("La release è immutabile")
    else:
        stage.rename(release)
    promote(release / "manifest.json", channel)
    return manifest["version"]


def main() -> None:
    os.umask(0o022)
    command = os.environ.get("SSH_ORIGINAL_COMMAND", "")
    operation, _, version = command.partition(" ")
    android = operation in {"publish-android", "rollback-android"}
    artifacts = ANDROID_ARTIFACTS if android else WINDOWS_ARTIFACTS
    releases = RELEASES / "android" if android else RELEASES
    channel = (releases if android else CHANNEL) / "manifest.json"
    with (ROOT / "publish.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        with tempfile.TemporaryDirectory(dir=ROOT / "incoming") as directory:
            work = Path(directory)
            if command in {"publish", "publish-android"}:
                releases.mkdir(exist_ok=True)
                print("Release attiva", upload(work, artifacts, releases, channel))
            elif operation in {"rollback", "rollback-android"} and VALID.fullmatch(version):
                current = releases / version / "manifest.json"
                manifest = signed_manifest(current, work, artifacts)
                promote(current, channel)
                print("Canale ripristinato", manifest["version"])
            else:
                raise ValueError("Operazione non consentita")


if __name__ == "__main__":
    try:
        main()
    except (ValueError, KeyError, OSError, tarfile.TarError, subprocess.SubprocessError) as error:
        sys.exit(f"Pubblicazione arrestata: {error}")
