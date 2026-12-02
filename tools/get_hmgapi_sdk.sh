#!/bin/sh
# Fetch the HMG-API mod SDK that hmgapi-sdk.json pins (a release asset of
# Open-HMG/HMG-API, hmgapi-mod-sdk-<version>.zip), check its sha256 and unpack it.
#
#   tools/get_hmgapi_sdk.sh <dir>     prints the unpacked SDK's path
#
# Bumping the SDK is a change to hmgapi-sdk.json: the version and the zip's sha256
# (from that release's SHA256SUMS). The SDK is AGPL-3.0; it builds and signs the mod
# but none of it goes into the mod (Battery Watchdog stays MIT).
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd)
D=${1:?usage: get_hmgapi_sdk.sh <dir>}
REPO=${HMGAPI_REPO:-Open-HMG/HMG-API}
PIN=$(python3 - "$ROOT/hmgapi-sdk.json" <<'PY'
import json, re, sys
p = json.load(open(sys.argv[1]))
v, s = p.get("version", ""), p.get("sha256", "")
if set(p) != {"version", "sha256"} or not re.fullmatch(r"\d+\.\d+\.\d+(-(alpha|beta|rc)\.\d+)?", v) or not re.fullmatch(r"[0-9a-f]{64}", s):
    sys.exit('hmgapi-sdk.json: wanted {"version": "x.y.z[-rc.N]", "sha256": "<64 hex>"}')
print(v, s)
PY
)
V=${PIN% *} SUM=${PIN#* }
mkdir -p "$D"; D=$(cd "$D" && pwd)
Z=$D/hmgapi-mod-sdk-$V.zip
if [ ! -f "$Z" ] || ! echo "$SUM  $Z" | sha256sum -c - >/dev/null 2>&1; then
    curl -fsSL -o "$Z" "https://github.com/$REPO/releases/download/v$V/hmgapi-mod-sdk-$V.zip"
fi
echo "$SUM  $Z" | sha256sum -c - >/dev/null 2>&1 || { rm -f "$Z"; echo "the SDK zip isn't the one hmgapi-sdk.json pins ($V)" >&2; exit 1; }
S=$D/sdk-$V
rm -rf "$S" && mkdir -p "$S" && unzip -q "$Z" -d "$S"
[ "$(cat "$S/VERSION")" = "$V" ] || { echo "SDK says $(cat "$S/VERSION"), pinned $V" >&2; exit 1; }
echo "$S"
