#!/bin/sh
# Build Battery Watchdog as a signed HMG-API mod, and the NEMESIS package that
# installs it through HMG-API (for NEMESIS Manager, the Package Store or a USB stick).
#
#   tools/make_hmgapi_mod.sh <HMG-API mod SDK> <mod signing key>
#
# The SDK is the one hmgapi-sdk.json pins: tools/get_hmgapi_sdk.sh fetches and checks it.
# Needs the built APK (app/batterywatchdog.apk, tools/build_apk.sh), a JDK, zip, unzip,
# curl and python3. The SDK's tools check the scripts (bin/check-scripts.sh) and the
# "hmgapi" floor (bin/check-points.py), sign (bin/mkmodpkg.sh) and wrap
# (bin/mknemesismod.sh). Nothing from HMG-API is copied into the mod: Battery Watchdog
# stays MIT and talks to HMG-API only through the hmgapid command.
#
# The key is the mod's identity: HMG-API derives the mod's UUID from it and only
# installs updates signed with the same key. CI reads it from the
# HMGAPI_MOD_KEY secret. Keep a backup: a new key means owners must remove the
# mod before installing the next version.
#
# The mod's files in this repo are in battery-watchdog/ (its id); they're staged with the
# APK, the service script and LICENSE into a clean folder, so nothing else ships.
#
# Writes to dist/:
#   battery-watchdog-<v>.zip                  the signed mod (HMG-API app, adb, HMGAPI/updates/ on a stick)
#   battery-watchdog-<v>-nemesis.zip          for a USB stick, NEMESIS's layout
#   battery-watchdog-<v>-nemesis-package.zip  the NEMESIS package itself (id hmgapi.battery-watchdog)
# Version: the app's (VERSION, plus BWD_VERSION_SUFFIX for test builds: -beta.<run> in CI);
# NEMESIS sorts a beta below its release.
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd)
S=${1:?usage: make_hmgapi_mod.sh <HMG-API mod SDK> <key file>}
KEY=${2:?usage: make_hmgapi_mod.sh <HMG-API mod SDK> <key file>}
S=$(cd "$S" && pwd)
case $KEY in /*) ;; *) KEY=$PWD/$KEY ;; esac
[ -f "$S/bin/mkmodpkg.sh" ] && [ -f "$S/lib/hmgapi-engine.jar" ] || { echo "no HMG-API mod SDK at $S (tools/get_hmgapi_sdk.sh)"; exit 1; }
PIN=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["version"])' "$ROOT/hmgapi-sdk.json")
[ "$(cat "$S/VERSION")" = "$PIN" ] || { echo "SDK $S is $(cat "$S/VERSION"), hmgapi-sdk.json pins $PIN"; exit 1; }
[ -f "$KEY" ] || { echo "no key at $KEY"; exit 1; }
# the public half lives in the repo (battery-watchdog/mod-key.pub): HMG-API's signer
# reads <key>.pub, and every package must come out with the mod's one UUID
[ -f "$KEY.pub" ] || cp "$ROOT/battery-watchdog/mod-key.pub" "$KEY.pub"
cmp -s "$KEY.pub" "$ROOT/battery-watchdog/mod-key.pub" || { echo "$KEY.pub isn't battery-watchdog/mod-key.pub: wrong key?"; exit 1; }
APK=$ROOT/app/batterywatchdog.apk
[ -f "$APK" ] || { echo "no $APK: run tools/build_apk.sh first"; exit 1; }

BASE=$(tr -d ' \n\r' < "$ROOT/VERSION")
# the same name as the app's (tools/version.sh name: VERSION + BWD_VERSION_SUFFIX, which CI
# sets to -beta.<run> for test builds); HMG-API takes only -alpha.N, -beta.N or -rc.N
V=$(BWD_VERSION_SUFFIX=$BWD_VERSION_SUFFIX sh "$ROOT/tools/version.sh" name)
case "$V" in "$BASE"|"$BASE"-alpha.*|"$BASE"-beta.*|"$BASE"-rc.*) ;; *) echo "version $V: HMG-API takes x.y.z or x.y.z-alpha.N, -beta.N, -rc.N (set BWD_VERSION_SUFFIX to -beta.<n>)"; exit 1 ;; esac

W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
M=$W/battery-watchdog
mkdir -p "$M/svc" "$M/app" "$M/icons"
cp "$ROOT/battery-watchdog/icons/"*.png "$M/icons/"
cp "$APK" "$M/app/batterywatchdog.apk"
cp "$ROOT/LICENSE" "$M/LICENSE"
cp "$ROOT/battery-watchdog/settings.json" "$M/settings.json"   # HMG-API's settings page for the mod
python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "$M/settings.json" || { echo "settings.json isn't valid JSON"; exit 1; }
sed "s/^VERSION=.*/VERSION=$V   # stamped by tools\/make_hmgapi_mod.sh/" "$ROOT/package/svc/watchdog.sh" > "$M/svc/watchdog.sh"
python3 - "$ROOT/battery-watchdog/mod.json" "$M/mod.json" "$V" <<'PY'
import json, sys
src, dst, v = sys.argv[1:]
m = json.load(open(src))
m["version"] = v
for k in ("apps",):
    for a in m.get(k, []):
        assert a["apk"] == "app/batterywatchdog.apk", a
assert [s["script"] for s in m["services"]] == ["svc/watchdog.sh"], m["services"]
json.dump(m, open(dst, "w"), indent=2, ensure_ascii=False)
open(dst, "a").write("\n")
PY

# HMG-API's own checks: the scripts against the head unit's commands, and the "hmgapi"
# floor (and hook points, none here) against HMG-API's releases
sh "$S/bin/check-scripts.sh" "$M" | grep -v '^ok' && { echo "script check failed"; exit 1; }
python3 "$S/bin/check-points.py" "$M" --repo "${HMGAPI_REPO:-Open-HMG/HMG-API}" || { echo "hmgapi floor check failed"; exit 1; }

Z=$( cd "$W" && OUT="$W/out" sh "$S/bin/mkmodpkg.sh" "$M" "$KEY" | tail -n 1 )
[ -f "$Z" ] || { echo "mkmodpkg.sh made no package"; exit 1; }
[ "$(basename "$Z")" = "battery-watchdog-$V.zip" ] || { echo "wanted battery-watchdog-$V.zip, got $Z"; exit 1; }
mkdir -p "$ROOT/dist"
cp "$Z" "$ROOT/dist/"
sh "$S/bin/mknemesismod.sh" "$Z" "$ROOT/dist" >/dev/null
# the signed package must verify as this mod's UUID (a wrong private key fails here)
UUID=49624245-2eef-8b12-b385-823361d61309
V1=$(mktemp -d); unzip -q "$Z" -d "$V1"
java -cp "$S/lib/hmgapi-engine.jar" hmgapi.engine.Signing verify "$V1" "$UUID" || { rm -rf "$V1"; echo "package doesn't verify as $UUID"; exit 1; }
rm -rf "$V1"
echo "mod uuid: $UUID, built with the HMG-API mod SDK $(cat "$S/VERSION")"
ls -l "$ROOT/dist/"*battery-watchdog-"$V"*
