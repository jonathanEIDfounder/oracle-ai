#!/usr/bin/env bash
set -euo pipefail

fail() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

[[ "$(uname -s)" == "Darwin" ]] || fail "run on macOS with Apple signing tools installed"
for command_name in codesign security ditto python3; do
  command -v "$command_name" >/dev/null 2>&1 || fail "required command not found: $command_name"
done

[[ $# -ge 3 && $# -le 4 ]] || fail "usage: OTA_BASE_URL=https://host TARGET_UDID=... APPLE_TEAM_ID=... $0 app.ipa manifest-template.plist icon.png [output.plist]"
: "${OTA_BASE_URL:?set the HTTPS base URL where the IPA, icon, and manifest will be hosted}"
: "${TARGET_UDID:?set the registered device UDID}"
: "${APPLE_TEAM_ID:?set the expected Apple Developer Team ID}"

IPA_PATH="$1"
MANIFEST_TEMPLATE="$2"
ICON_PATH="$3"
OUTPUT_MANIFEST="${4:-manifest.generated.plist}"

[[ -f "$IPA_PATH" ]] || fail "IPA file not found"
[[ -f "$MANIFEST_TEMPLATE" ]] || fail "manifest template not found"
[[ -f "$ICON_PATH" ]] || fail "icon file not found"
[[ "$APPLE_TEAM_ID" =~ ^[A-Z0-9]{10}$ ]] || fail "APPLE_TEAM_ID must be a 10-character Apple Team ID"
[[ ! -e "$OUTPUT_MANIFEST" && ! -L "$OUTPUT_MANIFEST" ]] || fail "output manifest already exists; choose a new output path"

python3 - "$OTA_BASE_URL" <<'PY'
import sys
from urllib.parse import urlsplit

url = urlsplit(sys.argv[1])
if (
    url.scheme != "https"
    or not url.hostname
    or url.username
    or url.password
    or url.query
    or url.fragment
    or "YOUR_SOVEREIGN_HOST" in url.geturl()
):
    raise SystemExit("OTA_BASE_URL must be a complete HTTPS base URL without credentials, query, or fragment")
PY

OUTPUT_DIRECTORY="$(dirname "$OUTPUT_MANIFEST")"
[[ -d "$OUTPUT_DIRECTORY" ]] || fail "output directory does not exist"

WORK_DIRECTORY="$(mktemp -d "${TMPDIR:-/tmp}/sentient-ota.XXXXXX")"
trap 'rm -rf "$WORK_DIRECTORY"' EXIT
mkdir -p "$WORK_DIRECTORY/extracted"

APP_RELATIVE_PATH="$(python3 - "$IPA_PATH" <<'PY'
import re
import stat
import sys
import zipfile
from pathlib import PurePosixPath

with zipfile.ZipFile(sys.argv[1]) as archive:
    app_info_paths = []
    for entry in archive.infolist():
        name = entry.filename
        path = PurePosixPath(name)
        if path.is_absolute() or "\\" in name or ".." in path.parts:
            raise SystemExit("IPA contains an unsafe archive path")

        mode = entry.external_attr >> 16
        if stat.S_ISLNK(mode):
            target = archive.read(entry).decode("utf-8")
            if target.startswith("/") or "\\" in target:
                raise SystemExit("IPA contains an unsafe symbolic link")
            resolved = list(path.parent.parts)
            for part in target.split("/"):
                if part in ("", "."):
                    continue
                if part == "..":
                    if not resolved:
                        raise SystemExit("IPA symbolic link escapes the archive")
                    resolved.pop()
                else:
                    resolved.append(part)

        if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", name):
            app_info_paths.append(name)

    if len(app_info_paths) != 1:
        raise SystemExit("IPA must contain exactly one Payload/*.app/Info.plist")
    print(app_info_paths[0].rsplit("/", 1)[0])
PY
)" || fail "could not inspect IPA archive"

ditto -x -k "$IPA_PATH" "$WORK_DIRECTORY/extracted"
APP_PATH="$WORK_DIRECTORY/extracted/$APP_RELATIVE_PATH"
[[ -d "$APP_PATH" && -f "$APP_PATH/embedded.mobileprovision" ]] || fail "signed app or embedded provisioning profile is missing"

codesign --verify --deep --strict "$APP_PATH" >/dev/null 2>&1 || fail "Apple code-signature verification failed"
SIGNING_DETAILS="$(codesign -dv --verbose=4 "$APP_PATH" 2>&1)" || fail "could not read code-signing identity"
grep -Eq '^Authority=(Apple Distribution|Apple Development|iPhone Distribution|iPhone Developer):' <<<"$SIGNING_DETAILS" || fail "app is not signed with an Apple development or distribution certificate"
SIGNING_TEAM_ID="$(awk -F= '/^TeamIdentifier=/{print $2; exit}' <<<"$SIGNING_DETAILS")"
[[ "$SIGNING_TEAM_ID" == "$APPLE_TEAM_ID" ]] || fail "signed app Team ID does not match APPLE_TEAM_ID"

security cms -D -i "$APP_PATH/embedded.mobileprovision" -o "$WORK_DIRECTORY/profile.plist" >/dev/null 2>&1 || fail "Apple provisioning profile verification failed"
python3 - "$APP_PATH/Info.plist" "$WORK_DIRECTORY/profile.plist" "$TARGET_UDID" "$APPLE_TEAM_ID" <<'PY'
import fnmatch
import plistlib
import sys
from datetime import datetime, timezone

with open(sys.argv[1], "rb") as stream:
    app = plistlib.load(stream)
with open(sys.argv[2], "rb") as stream:
    profile = plistlib.load(stream)

target_udid, expected_team = sys.argv[3:5]
bundle_id = app.get("CFBundleIdentifier")
team_ids = profile.get("TeamIdentifier", [])
devices = profile.get("ProvisionedDevices", [])
expiration = profile.get("ExpirationDate")
application_id = profile.get("Entitlements", {}).get("application-identifier", "")

if not isinstance(bundle_id, str) or not bundle_id:
    raise SystemExit("app bundle identifier is missing")
if expected_team not in team_ids:
    raise SystemExit("provisioning profile Team ID does not match APPLE_TEAM_ID")
if not any(device.casefold() == target_udid.casefold() for device in devices if isinstance(device, str)):
    raise SystemExit("provisioning profile does not include TARGET_UDID")
if not isinstance(expiration, datetime):
    raise SystemExit("provisioning profile expiration is missing")
if expiration.tzinfo is None:
    expiration = expiration.replace(tzinfo=timezone.utc)
if expiration <= datetime.now(timezone.utc):
    raise SystemExit("provisioning profile has expired")
app_id_pattern = application_id.split(".", 1)[1] if "." in application_id else ""
if not app_id_pattern or not fnmatch.fnmatchcase(bundle_id, app_id_pattern):
    raise SystemExit("app bundle identifier does not match the provisioning profile")
PY

python3 - "$MANIFEST_TEMPLATE" "$OUTPUT_MANIFEST" "$OTA_BASE_URL" "$APP_PATH/Info.plist" <<'PY'
import os
import plistlib
import sys
from urllib.parse import quote, urljoin

template_path, output_path, base_url, info_path = sys.argv[1:]
with open(template_path, "rb") as stream:
    manifest = plistlib.load(stream)
with open(info_path, "rb") as stream:
    info = plistlib.load(stream)

items = manifest.get("items")
if not isinstance(items, list) or len(items) != 1 or not isinstance(items[0], dict):
    raise SystemExit("manifest template must contain exactly one app item")

item = items[0]
assets = item.get("assets")
if not isinstance(assets, list):
    raise SystemExit("manifest app item has no asset list")

asset_urls = {
    "software-package": "SovereignGateApp.ipa",
    "display-image": "icon.png",
    "full-size-image": "icon.png",
}
seen = set()
base = base_url.rstrip("/") + "/"
for asset in assets:
    if not isinstance(asset, dict) or asset.get("kind") not in asset_urls:
        raise SystemExit("manifest contains an unsupported asset")
    kind = asset["kind"]
    asset["url"] = urljoin(base, quote(asset_urls[kind]))
    seen.add(kind)
if set(asset_urls) - seen:
    raise SystemExit("manifest must include software-package, display-image, and full-size-image assets")

metadata = item.get("metadata")
if not isinstance(metadata, dict):
    raise SystemExit("manifest app metadata is missing")
metadata["bundle-identifier"] = info["CFBundleIdentifier"]
metadata["bundle-version"] = info.get("CFBundleVersion", "1")
metadata["kind"] = "software"
metadata["title"] = metadata.get("title") or info.get("CFBundleDisplayName") or info["CFBundleIdentifier"]

payload = plistlib.dumps(manifest, fmt=plistlib.FMT_XML, sort_keys=False)
descriptor = os.open(output_path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o644)
try:
    with os.fdopen(descriptor, "wb") as stream:
        stream.write(payload)
except Exception:
    try:
        os.unlink(output_path)
    except FileNotFoundError:
        pass
    raise

manifest_url = urljoin(base, quote(os.path.basename(output_path)))
print(f"itms-services://?action=download-manifest&url={quote(manifest_url, safe='')}")
PY

printf 'Apple-signed OTA manifest created: %s\n' "$OUTPUT_MANIFEST"
printf 'Upload the verified IPA, icon, and generated manifest to the HTTPS host. This script does not upload or install the app.\n'
