# Battery Watchdog as an HMG-API mod

A second way to install Battery Watchdog, for cars running
[HMG-API](https://github.com/Open-HMG/HMG-API). The NEMESIS package in
`package/` stays as it is. Both are built from this repo.

With HMG-API, the mod reads the car through named readings
(`battery12v.soc`, `hv.soc`, `hv.health`, `hv.ready`, `charging`,
`outside_temp`), mapped per car by HMG-API. It needs no transaction numbers, no
firmware list, no temperature hunting and no root plumbing.

## Settings

HMG-API keeps the mod's settings, so they show on HMG-API's own page for the
mod (`settings.json`: monitor on/off, the two warning levels, the start pop-up,
the read interval) as well as in the app, and either place can change them:

- The app reads them with `hmgapid setting-get` and saves with `setting-set`
  (it also writes the monitor's files, so its changes apply at once). The first
  time, it gives HMG-API the values already in use.
- The monitor copies them into its one-value files once a minute (clamped: warn
  30-90 %, drop 5-40 points, interval 60-900 s), writing only what changed and
  logging each change. A value that isn't a number keeps the last one.
- Decode isn't there: HMG-API gives the 12V as a percentage, so the
  app hides it in HMG-API mode.
- Test HA6 in `tests/test_service.sh`.

## One or the other

The mod and the NEMESIS package use the same app (`com.nemesis.batterywatchdog`,
same signing key), so a head unit runs only one of them:

- The package's install check (`package/scripts/pre.sh`) refuses while the mod
  is installed and turned on (`/data/hmgapi/mods/battery-watchdog/mod.json`
  without `.disabled`), and says why. With HMG-API present but no mod, it
  installs and recommends the mod.
- The package's monitor checks the same thing on every loop: while the mod is
  on, it makes no calls, logs nothing and reports `state=other_install`, which
  the app shows as "Idle" with what to do. If the mod is removed or turned off,
  it monitors again. The mod's copy of the script never checks.
- Nothing stops HMG-API installing the mod over the package, so the package
  side carries the whole guard. Removing either one uninstalls the shared app,
  so owners switching should uninstall the one they have first.
- Tests G1-G3 in `tests/test_service.sh`.

## Files

- `mod.json`: the mod's declaration. It started from HMG-API's
  `tools/mod-draft.py`, then was corrected: version, description, licence,
  readings, USB folder, service user and start.
- `DRAFT-NOTES.txt`: the draft tool's notes on every line of the NEMESIS package
  that needs changing for HMG-API.

## Porting checklist

1. [x] Draft `mod.json` (`tools/mod-draft.py package --out …`).
2. [x] **Service:** one shared `package/svc/watchdog.sh` with an HMG-API mode
       (on when `$HMGAPI_MOD` is set and `hmgapid` is on the PATH; the mod
       package copies it to `svc/watchdog.sh`). In that mode it:
   - [x] reads `hmgapid vehicle battery12v.soc hv.soc hv.health hv.ready charging outside_temp`
         (one call per sample) instead of `service call tm_hscan_service …`
   - [x] skips the firmware check, `known_firmware.txt`, the telematics-service
         wait and the temperature hunting; it counts as verified once
         `battery12v.soc` gives a number (`verify=hmgapi`), otherwise it stays
         unverified (`hmgapi_no_reading`) and retries every minute
   - [x] detects drives by `hv.ready` (car on); when HMG-API doesn't know it,
         falls back to the screen check
   - [x] keeps state in `$HMGAPI_DATA`; output goes to HMG-API's service log
   - [x] writes the same `log.csv` columns (`outside_temp` rounded toward zero
         to whole °C), so `tools/analyze.py`, export and share zips keep working
   - [x] tests HA1–HA4 in `tests/test_service.sh` with a mocked `hmgapid`
   - [ ] check on the car: `hv.ready` is 1 while the car is on (READY), and
         `battery12v.soc` matches the NEMESIS version's reading
3. [x] **App** (same APK, two modes, `MainActivity.detectMode()`):
   - [x] detects HMG-API with `hmgapid whoami` (it answers the mod's id only to
         a mod's own app) and then works on the service's folder,
         `/data/hmgapi/run/<mod>/watch`, as itself: shell commands run as the
         app and files are written directly, with no NEMESIS root channel
   - [x] hides the firmware verification (and its override button) and the
         test run; "Paused" says HMG-API has no 12V reading for this car yet
   - [x] Read sensor now, Restart monitor and Diagnostics go through `hmgapid`
         (`vehicle`, `service-restart watch`, `services`, `service-log watch`, `usb`)
   - [x] Export writes only into the `BatteryWatchdog` folder on a stick, and makes
         that folder when the stick has none (HMG-API lists a mod's folder only
         once it exists)
   - [x] the app declares `WRITE_EXTERNAL_STORAGE`: without it, writes to the stick
         failed on the car (the app has no root here). On these head units
         `platform.xml` gives that permission the `media_rw` group, which USB
         writes need
   - [ ] check on the car that Export and Save to USB now write
   - [ ] check on the car: whether the service's toasts (`am broadcast`) and its
         screen fallback (`dumpsys power`) work as the app's user
   - [ ] later: react to `hmgapi.intent.action.USB_FOLDER` (offer Export when a
         stick with the folder goes in), once writing is confirmed
4. [x] **Extras HMG-API makes possible:**
   - [x] app-menu tile in the car's own style: `icons/` (day, night and the two
         greyed-out pictures), made with HMG-API's `tools/mkicon.sh` from the
         battery glyph (`python3 tools/make_icon.py --glyph glyph.png`), listed
         under `provides.launcher` in `mod.json`
   - [x] split-screen panel page "12V battery" (`provides.panel`,
         `PanelWidget`): the 12V %, main battery, outside temperature, the
         parked drop before this drive and any warning, from the service's status
         file. The service refreshes it after each reading; a tap opens the app.
   - [x] the service passes HMG-API's install-time script check
         (`tools/check-scripts.sh`); a few lines were reworded for its
         line-by-line reading, with no change in behaviour (step 5 also fixes
         the check itself)
   - [ ] check on the car: the tile pictures in the app menu (day and night),
         and the page in the split-screen editor and panel
5. [ ] **Upstream (HMG-API PR):** branch `battery12v-sensor-readings` on
       zpoon/HMG-API; the readings are in Open-HMG/HMG-API now.
   - [x] readings `battery12v.sensor_state`, `battery12v.sensor_invalid`,
         `battery12v.sensor_error` (`getBATSNSRState`/`Invalid`/`Error`) and
         `battery12v.saver` (`get_BAT_AuxBattOpt`), raw; hook points in the
         catalogue, listed as missing in every car's map until VysseCodes maps them
         from stock files (`tools/map-car.py`) or an owner runs `engine map-car`
         on the car
   - [x] script check: continued lines, `a|b)` case patterns and nested
         parentheses in `$(( ))` no longer show as missing commands; new test
         `core/runtime/scriptcheck-test.sh`
   - [x] the service reads the flags once `mod.json` lists them (columns 8–11);
         until an HMG-API release has them, `mod.json` must not list them, or
         HMG-API refuses the mod. `charging` already fills column 12 (it's the
         same `getChargingStatus` number).
   - [x] in HMG-API since 1.1.0-beta.1: the four names are in
         `"vehicle": {"read": …}` in `mod.json`, whose `"hmgapi"` floor is
         `>=1.1.0`
6. [ ] **Package:** `tools/make_hmgapi_mod.sh <HMG-API mod SDK> <key>` stages
       the mod from `battery-watchdog/` (mod.json with the version stamped,
       `svc/watchdog.sh`, the APK, icons, settings.json, LICENSE), checks its
       scripts and its `"hmgapi"` floor, signs it with the SDK's
       `bin/mkmodpkg.sh` and wraps it with `bin/mknemesismod.sh`:
       `dist/battery-watchdog-<v>.zip` (the mod),
       `battery-watchdog-<v>-nemesis.zip` (USB stick) and
       `battery-watchdog-<v>-nemesis-package.zip` (NEMESIS package
       `hmgapi.battery-watchdog`, needs HMG-API). Test builds are
       `<VERSION>-beta.<run>`, which NEMESIS sorts below the release.
   - [x] mod-signing key made (mod UUID `49624245-2eef-8b12-b385-823361d61309`);
         kept by the maintainer, backed up, in the `HMGAPI_MOD_KEY` secret
   - [x] CI builds the mod with the HMG-API mod SDK that `hmgapi-sdk.json` pins
         (a release asset, sha256 checked; `tools/get_hmgapi_sdk.sh`, which also
         works locally); skipped (with a notice) without the secret. Bumping the
         SDK is a change to `hmgapi-sdk.json`. A final release (not a GitHub
         pre-release) gets the three mod files attached, and its run's summary
         prints the catalogue command (below).
   - [ ] catalogue PR in Open-HMG/HMG-API, after a final release: download
         `battery-watchdog-<v>.zip` from the release, then in HMG-API run the
         command the release run printed (`tools/catalog.py add <zip> --download
         <release URL> --repo https://github.com/zpoon/gen5w-BatteryWatchdog`).
         It writes `catalog/battery-watchdog.json` and lists the author key
         (`49624245-…`, "zpoon") in `maps/authors.json`, so owners install without
         the unknown-author warning once a HMG-API release carries the list.
         `tools/catalog.py check --download` must pass. Later versions are only a
         version bump of the entry, which HMG-API's Catalogue auto-merge takes.
   - [x] the NEMESIS Battery Watchdog (`battery.watchdog`) and this mod must not
         both be installed: both install the same app. Remove the one you have
         first; the other offers to import its history (the hand-over copy, or
         the other version's folder).
7. [x] **Test** on a car with HMG-API: the maintainer's Ioniq 5 (US, now on
       260903), HMG-API 1.1.0, 0.7.2-beta.124/125 (Dec 2, 2026): readings,
       settings from HMG-API, history import, USB export, tile and panel page.

## Open questions

- **`"user": "app"`: answered.** HMG-API runs the service as the first app in
  `"apps"` (`ModRuntime.java`: `app` → `app:<package>`). The service and the
  app share one Android user, so the app reads the service's files directly,
  with no root.
- **Licensing:** HMG-API's client library (`hmgapi-client.jar`) is AGPL-3.0.
  Battery Watchdog is MIT, so the mod talks to HMG-API only through the
  `hmgapid` command (from the service and through a shell), not by bundling
  the jar. Ask VysseCodes whether the client is meant to carry a linking
  exception.
- **Version:** the mod keeps the app's version (`VERSION`). Bump `mod.json`
  with each release.
