<img src="docs/icon.png" alt="Battery Watchdog icon" width="96" align="right">

# Battery Watchdog

A [NEMESIS package](#nemesis-package) or [HMG-API mod](#hmg-api-mod) for
Hyundai and Kia cars with the **Gen5W** head unit. It keeps an eye on the
**12V battery** and warns you on the car's screen before a weak battery or a
charging problem leaves you unable to start the car.

On E-GMP cars like the Ioniq 5, a dead 12V battery means the car won't turn
on, even with a full main battery. Battery Watchdog logs the 12V charge level
on every drive and tells you when something looks wrong.

![Battery Watchdog on a Gen5W head unit: 12V dial, parked drain, lowest start and HV battery health tiles, and the drives chart](docs/screenshot.png)
<sub>Mockup of the app on the 1920×720 Gen5W screen, with sample data.</sub>

[![ko-fi](https://ko-fi.com/img/githubbutton_sm.svg)](https://ko-fi.com/Y3L829W9V7)

Battery Watchdog is free. If it's useful to you, a tip is appreciated, and
[sharing your data](#share-your-data-to-improve-the-health-checks) or a
[firmware report](https://github.com/zpoon/gen5w-BatteryWatchdog/issues/new?template=firmware-report.yml)
helps just as much.

> Unofficial. Not affiliated with Hyundai, Kia or HKMC. Use at your
> own risk. Battery Watchdog only **reads** values from the car, and it
> doesn't read anything until it has confirmed it's talking to the right
> functions on your firmware (see [Safety](#safety)).

## Features

- **12V charge level** at the start of every drive and every 5 minutes while
  the screen is on.
- **Warnings on the head unit screen** when:
  - the 12V is **low** when you start the car (default: below 60 %). It pops
    up once, then again only if it falls 5 more points or after it has been
    back above that level,
  - it **dropped a lot while parked** (default: 15 points or more),
  - it **didn't recover during your last drive** (a drive of 20+ minutes that
    ended lower than it started).
  - it **isn't being charged while the car is READY**: fell steadily, 8 points or
    more within 30 minutes. The part that charges it (the ICCU) may have failed. This one
    comes up right away, during the drive, while you can still park somewhere
    safe. Once it charges again, a reminder says to have the 12V
    tested: being run down can damage it even if it reads fine.
  - it **collapsed while parked**: fell below 20 %, or by 50 points or more.
    A second collapse within 30 days gets a stronger warning to have the
    battery tested. A failing 12V has shown up exactly like this: deep drops
    while parked, each looking fine again after the next drive, in the weeks
    before it died.
- **After a battery replacement:** says the 12V sensor is relearning (usually 4
  hours to a day) instead of just showing no reading, and doesn't compare the new
  battery with the old one. Tap **Settings → Tools → 12V battery replaced** too,
  so the old one's collapses stop counting.
- **Parked change:** how long the car sat before this drive, how much the 12V
  changed in that time, and the rate per day.
- **Drives are the car switched on**, not the screen: the head unit wakes
  itself every half hour for a while after you park, and those wake-ups are
  kept as parked readings, with the reason the head unit started.
- **HV battery health from the battery's own diagnosis** on cars whose usual
  reading stays at 0 (seen on a Creta EV and a 2022 EV6), plus the lowest and
  highest cell voltage, read from the car's own 5-minute battery check. Nothing
  is sent to the car.
- **Context:** main battery charge and outside temperature, since cold weather
  lowers 12V readings.
- **HV battery health (SOH)** in a color-coded box (display only).
- **History chart** of recent readings, with the start of each drive marked.
- **12V converter readings** (NEMESIS version): whether the car says it's charging
  the 12V, and how much. Logged, shown in Diagnostics, and used to keep the
  "isn't being charged" pop-up from coming by mistake.
- **Export to USB:** your readings, drives and warnings as spreadsheet-ready
  CSV files, plus a zip ready to share (optionally with the dates hidden).
- **Built-in diagnostics** for troubleshooting.

It's an early-warning aid, not a battery tester: see
[What it can and can't detect](#what-it-can-and-cant-detect).

All data stays on the head unit.

## Compatibility

**All Gen5W cars are compatible, on any firmware.** The app finds the car's readings by name in
your own firmware, so it doesn't depend on a version. A few cars never report a 12V level: the app
tells you if yours is one.

Confirmed by owners so far:

| Car | Head-unit firmware | Status |
|---|---|---|
| 2023 Hyundai Ioniq 5 SEL (US) | 260507 | Working |
| 2022 Hyundai Ioniq 5 Limited AWD (US) | 260507 | Working ([#1](https://github.com/zpoon/gen5w-BatteryWatchdog/issues/1)) |
| 2023 Hyundai Ioniq 5 Limited AWD (US) | 260903 | Working ([#2](https://github.com/zpoon/gen5w-BatteryWatchdog/issues/2)) |
| 2023 Kia EV6 GT-Line AWD (US) | 260507 (`eng.vmadmin.20260507.095323`) | Working ([#4](https://github.com/zpoon/gen5w-BatteryWatchdog/issues/4)) |
| 2024 Hyundai Ioniq 6 SEL (US) | 260903 (`eng.vmadmin.20260903.174430`) | Working (owner report; numbers resolve by name) |
| 2023 Kia EV6 GT AWD (US) | 260507 (`eng.vmadmin.20260507.095323`) | Expected: same firmware build as the GT-Line ([#7](https://github.com/zpoon/gen5w-BatteryWatchdog/issues/7)) |
| 2023 Kia EV6 GT-Line 2 AWD (Canada) | 260206 (`eng.vmadmin.20260206.060005`) | Working from 0.7.2 ([#18](https://github.com/zpoon/gen5w-BatteryWatchdog/issues/18)) |
| 2024 Kia EV6 Land AWD (Canada) | 260206 (`eng.vmadmin.20260206.060005`) | Working ([#19](https://github.com/zpoon/gen5w-BatteryWatchdog/issues/19); numbers resolve by name) |
| 2023 Kia EV6 Wind RWD (US) | 251120 (`eng.vmadmin.20251120.170936`), older firmware | Working ([#22](https://github.com/zpoon/gen5w-BatteryWatchdog/issues/22)) |
| 2022 Hyundai Ioniq 5 Long Range (Korea) | 260902 (`eng.vmadmin.20260902.180807`) | Working ([#21](https://github.com/zpoon/gen5w-BatteryWatchdog/issues/21)) |
| 2022 Hyundai Ioniq 5 Prestige AWD (Korea) | 261103 (`eng.vmadmin.20261103.164418`) | Working ([#40](https://github.com/zpoon/gen5w-BatteryWatchdog/issues/40)) |

Not on the list? It should still work, and a
[firmware report](https://github.com/zpoon/gen5w-BatteryWatchdog/issues/new?template=firmware-report.yml)
adds your car. If the app shows **Paused**, see [Safety](#safety).

## Requirements

- A Gen5W head unit with **NEMESIS** installed, or **HMG-API 1.1.0 or newer**
  for the HMG-API mod. Both are community tools for these head units; this
  project installs neither.
- A USB drive formatted FAT32 or exFAT, unless you install from the Package
  Store.

## Install

Battery Watchdog comes two ways, with the same features: a **NEMESIS package**
and an **HMG-API mod**. Install one or the other, not both.

### NEMESIS package

**From the Package Store (NEMESIS 1.16 or newer):** open the NEMESIS Manager,
go to **Package Store**, select **Battery Watchdog** and tap **Install**.

**From USB:**

1. Download `gen5w-BatteryWatchdog-USB.zip` from the
   [latest release](../../releases/latest).
   (Development builds are attached to each run on the
   [Actions](../../actions) page as a zip containing the same file.)
2. Extract it to the **root** of the USB drive. You should see `NEMESIS.data`
   and a `packages` folder at the top level.
3. With the car on and **parked**, insert the drive and approve the install.
   Keep the drive in until NEMESIS says the install is done, then remove it.
4. Open **Battery Watchdog** from the app list. The first reading appears
   within about a minute. NEMESIS Manager lists it under **My Packages**
   (with its icon from NEMESIS 1.17 on).

**To update:** on NEMESIS 1.16 or newer, update from the Package Store, or
install the new USB bundle over the top and confirm the update. NEMESIS 1.15
and older can't update a package in place, so [uninstall](#uninstall) first,
then install the new version. Settings and history are kept either way.

### HMG-API mod

Needs HMG-API 1.1.0 or newer. The mod reads the car by name through HMG-API
instead of the firmware-specific numbers, and adds a **Battery** tile to the app menu and a **12V battery** page
for the split-screen panel. Its settings show on HMG-API's page for the mod too.

1. Download `battery-watchdog-<version>.zip` from the
   [latest release](../../releases/latest). Don't unzip it.
2. Put it in a folder `HMGAPI/updates/` on a USB drive, plug the drive in, open
   the **HMG-API** app and tap **Check USB updates**, then Battery Watchdog.
3. Back on the main screen, tap **Apply changes**.

It's also in HMG-API's list of community mods once that's updated, and comes as a
NEMESIS package that installs it through HMG-API
(`battery-watchdog-<version>-nemesis.zip`, for a USB drive).

Install one or the other, not both: they share the app. The NEMESIS package won't
install while the mod is installed and turned on, and if the mod is added later,
the package's monitor stays idle and the app says so. To switch, uninstall the
one you have first; the other version then offers to import your history (see
[Importing history](#importing-history)).

## Using it

The home screen shows, from left to right:

- **The 12V dial:** the 12V charge (green, or amber below your warning level,
  with a tick at that level), when it was read, the main battery charge and the
  outside temperature.
- **Four tiles:** how much the 12V changed while the car was parked before
  this drive (and for how long), how much it changed per day parked over the
  last 7 days (− when it fell, + when the car topped it up) (and how many times the car recharged the 12V while parked),
  the lowest start of the last 7 days, and HV battery health. A tile gets an
  amber outline when its number is past a warning level.
- **Your last 30 drives:** each drive is a bar from the 12V at the start
  (white dot) to the end (blue dot); a healthy drive ends level or higher. The
  dashed line between drives is the parked time: amber if it dropped past your
  warning amount, green if the car recharged it. The scale adjusts to your
  readings and always shows the warning line.

When there's a warning, it shows in a banner across the top. **Settings**
(top right) opens the settings page; changes save by themselves.

The colors follow the car's day/night display mode.

A stop counts as a new drive only if the screen was off for 10 minutes or
more, so quick stops don't clutter the history.

With the head unit's **split view** open, the app keeps clear of the map
panel on the right and puts the tiles two by two.

| Setting | Default | What it does |
|---|---|---|
| Warnings → Monitor the 12V battery | On | Turns background monitoring on or off |
| Warnings → Warn when it starts below | 60 % | Warn if the 12V is below this at the start of a drive |
| Warnings → Warn when it drops | 15 pts | Warn if it fell this much while parked |
| Warnings → Pop-up when the car starts | Warnings only | Also show the reading on every start |
| Sensor → Read every | 5 min | How often to read while the screen is on |

Hold **−** or **+** to step quickly. Settings apply from the next drive.

**HV battery health** colors: green 90 and above, amber 75–89, red below 75.
It's the car's health index for the main battery pack (100 = new), not a
capacity measurement, and it never triggers warnings.

### Battery report and warning history

**Settings → Tools → Battery report** puts everything logged into one readable
summary, so you can see how your 12V is doing over time. **Save to USB** writes
it as a plain text file (`BatteryWatchdog-report-<date>.txt`) that opens on any
computer or phone. It has:

- the latest 12V reading and HV battery health;
- how many warnings there were and how many drives started below your
  warning level;
- how many times the 12V collapsed while parked in the last 30 and 90 days,
  and each collapse with the reading before, after, and at the end of that
  drive;
- the five lowest 12V starts, with dates;
- week by week: drives, average and lowest start, change per day parked (− fell,
  + rose), and
  how often the car recharged the 12V while parked;
- every warning, with its date.

**Warning history** (in Tools, or tap the warning banner) lists every warning,
newest first.

### Exporting your data

Insert a USB drive (FAT32 or exFAT, ideally one **without** a `NEMESIS.data`
file on it), then tap **Settings → Tools → Export to USB** and choose:

- **Export:** a folder like `BatteryWatchdog-export-2026-10-30_0815/`, and a
  `.zip` of the same files beside it, ready to attach to an issue.
- **For sharing, dates hidden:** only a zip, `BatteryWatchdog-share-xxxx.zip`,
  with the battery log, drives and warnings. Every date is moved back by the
  same random number of whole weeks (the time of day and day of week stay),
  and neither the file name nor the zip itself shows the real date.

The export folder contains:

| File | Contents |
|---|---|
| `readings.csv` | every reading: time, drive start or sample, 12V %, main battery %, outside °F, HV health |
| `drives.csv` | one row per drive: start, length, 12V at start and end, time parked before it and the change while parked |
| `report.txt` | the battery report (above) |
| `warnings.txt` | every warning, with dates |
| `diagnostics.txt` | the Diagnostics screen, handy for bug reports |
| `raw/` | the original files |

The export contains readings, settings and the firmware version. It has no
location, VIN or account details, but the date and time of each reading show
when the car was driven and parked.

### Importing history

**Settings → Tools → Import history** brings readings, drives, warnings and
collapses over from another copy of Battery Watchdog, for example when moving to
the HMG-API version or after a reset. It looks in:

- the copy the NEMESIS version leaves when it's uninstalled (from 0.7.2 on, in
  `/data/local/tmp/battery.watchdog-history/`: history only, no settings);
- the NEMESIS version's own folder on this head unit, if this app can read it;
- the HMG-API mod's folder on this head unit (in the NEMESIS version);
- exports on a USB drive (`BatteryWatchdog-export-…` folders, newest first).

The history is added in date order to what's already here, and nothing is
counted twice, so importing the same export again changes nothing. Settings stay
as they are. When the app starts with no history of its own and finds a copy on
the head unit, it offers the import once.

### Share your data to improve the health checks

The current warnings are simple thresholds. Better checks, such as how fast
the 12V recovers at the start of a drive or whether it drains faster while
parked than it used to, need real logs from many cars, and above all from
batteries that later failed or were replaced. Sharing is entirely optional:
the app mentions it once, the first time it has readings, and the steps are
always under **Settings → Tools → Share data**. Nothing is ever sent from the car. If
you're willing to help:

1. Export to USB as above. A few weeks of driving is useful, a few months is
   better. Issues are public, so choose **For sharing, dates hidden** if you'd
   rather not show when you drive.
2. Open a [Share battery data](https://github.com/zpoon/gen5w-BatteryWatchdog/issues/new?template=data-submission.yml)
   issue, fill in what you know about your 12V battery, and attach the zip
   from the drive.
3. If your battery fails or gets replaced later, comment on the same issue.
   That makes your log far more useful.

An export made before this version can be shared the same way with
`python3 tools/analyze.py BatteryWatchdog-export-... --share data.zip`
(Python 3, nothing to install), which makes the same dates-hidden zip.

The same tool prints its own verdict on your data:
`python3 tools/analyze.py BatteryWatchdog-export-...`. It's experimental, so
treat it as a curiosity for now.

### How warnings appear

When you start the car and the screen wakes up, Battery Watchdog takes a
reading and compares it with the end of your previous drive. If a warning
applies, it shows the car's own pop-up message over whatever is on screen,
for example:

> 12V dropped 16.0 pts while parked: 84.0% -> 68.0%, outside 34F

If the main battery is also under 20%, the warning suggests plugging in: that
low, the car may stop recharging the 12V while parked. Hyundai's manual gives
no exact level; owners report 20%, and 10% on updated cars. In the app, the
suggestion also shows by itself when the main battery is under 10%.

Warnings also appear in amber in the app. Nothing is sent to your phone or the
instrument cluster.

### Reading the numbers

- The 12V figure is the car's battery-sensor estimate, not a voltage. It can
  jump after the car has slept or recalibrated, so watch the trend rather
  than a single reading.
- The car periodically recharges the 12V from the main battery while parked,
  so a reading that **rose** while parked is normal.
- Cold lowers 12V readings. A drop on a freezing night is less worrying than
  the same drop on a mild one.

## What it can and can't detect

Battery Watchdog is an early-warning aid, not a battery tester. It only runs
while the head unit is awake, so it sees the 12V at the start and end of each
drive, but nothing while the car is parked. It reads the car's battery-sensor
charge estimate; the head unit doesn't expose the 12V voltage.

**Likely to catch:**

- **The 12V not being charged while driving**, for example a failing ICCU (the
  unit that charges the 12V on E-GMP cars). The 12V should hold or rise while
  the car is on, so a steady fall of 8 points within 30 minutes is flagged, and a
  drive of 20+ minutes that ends lower at the next start. This is observed
  directly, while the head unit is on. In a log from a car whose ICCU failed, the
  12V went from 91 to 70 % in 31 minutes; this check would have warned after 9.
  This one comes up while you drive, so it stays quiet if there's any doubt: only
  when the car says it's READY (in accessory mode a fall is normal), not for a
  sudden jump of the sensor, and not while the car's 12V converter is still
  giving energy (NEMESIS version).
- **A large drain while parked**, such as a module that doesn't sleep or an
  accessory left on, if it's big enough to show up between drives.
- **A low 12V when you start the car.**

**Unlikely to catch:**

- **A slowly weakening battery.** Aging mainly shows as lower voltage and
  higher internal resistance, which aren't available here. The charge estimate
  can look normal until late.
- **Drains the car hides by recharging.** While parked, the car tops up the 12V
  from the main battery when it gets low. A battery that drains faster than it
  should can still look fine before and after, because the dip and the top-up
  happen while Battery Watchdog is asleep.
- **Sudden failures**, such as an internal short.
- **A battery that dies in one parking period.** If the car can't start, the
  warning never appears. The protection comes from trends over earlier drives.

**For full coverage**, pair it with a Bluetooth 12V battery monitor clamped to
the battery terminals. These measure voltage continuously, including while
parked, and report to a phone app. Keep paying attention to the car's own
warnings, and have the 12V battery tested if you're unsure.

The thresholds (60 % low, 15-point parked drop, 20-minute drive, 8 points in 30
minutes) are starting
points, not values from Hyundai. Adjust them as you learn your car's normal
pattern.

## Safety

The car's values are read by calling numbered functions on its telematics
service. Those numbers are positions in a list that can change between
firmware versions, and on another firmware the same number could reach a
function that changes or resets something. So Battery Watchdog never uses a
number it hasn't checked:

1. **On first launch, the app looks the functions up by name** (`getBatSoc`,
   `remainBatteryPercentage`, `getXEV_Bms_GDS_SOH`) in your firmware's own
   definition of the telematics service, and saves the numbers it finds
   together with your firmware version.
2. If that isn't possible, it uses built-in numbers **only on firmware that has
   been verified by hand** ([the list](package/known_firmware.txt)).
3. Otherwise it shows **Paused** and reads nothing. Under **Settings → Tools** there's
   an option to use the built-in numbers anyway, for people who have checked
   their car as described in [docs/TECHNICAL.md](docs/TECHNICAL.md#porting-to-another-car-or-firmware).

It also checks that the telematics service is the expected one before any
call, and after a firmware update it checks again before reading anything.

Other things to know: as a NEMESIS package it runs as root (NEMESIS services
do), and as an HMG-API mod as its own app user; either way it only writes to
its own folders; it doesn't keep the head unit awake, so it adds no drain
on the 12V battery; and the 12V figure is the car's estimate, so don't rely on
it alone if the car shows its own battery warnings.

## Troubleshooting

The app shows **Paused**: your firmware couldn't be verified; see [Safety](#safety).
As an HMG-API mod, it says HMG-API's reason instead (for example, no 12V reading
for this car yet).

The app shows **Relearning**: the car gave a 12V level before and doesn't now.
After the 12V battery was replaced, disconnected or went flat, its sensor needs
about 4 hours to a day. If that didn't happen, or it lasts over two days, have the
12V battery and its sensor checked.

The app shows **Waiting…** and no reading:

1. Open **Settings → Tools → Diagnostics**. The first line is the service status; it
   should end in `running`. Below it, the service log is listed newest first.
2. NEMESIS package: **Settings → Tools → Test run (10 s)** runs the monitor once, directly. If it shows
   a 12V reading and `exit code 0`, the monitor itself works and the problem
   is with how NEMESIS is starting it.
3. **Settings → Tools → Restart monitor** stops and starts the background service.

As an HMG-API mod, Diagnostics also lists what HMG-API reads from the car right
now, and the mod's log is in the HMG-API app (tap the mod).

### No 12V reading

The app says **No reading** for the 12V but still shows the main battery: the app
works, but the car isn't giving it a 12V level. Some cars never do. If yours used to,
or you recently worked on the 12V battery or fitted or removed a monitor such as a BM2,
the car's own battery sensor may have lost its connection. It's normally a small box on
the 12V battery's negative (−) terminal, with a thin plug.

> [!WARNING]
> If you're not comfortable working on your car, take it to a professional. You do this at your
> own risk: the maintainers of this project aren't responsible or liable for any damage or injury.

1. Turn the car fully on (READY), wait a minute, then tap **Settings → Tools → Read sensor now**.
2. Turn the car off. Check that the sensor's plug is pushed fully in and that the terminal
   clamp is snug. Don't overtighten it: that can damage the sensor.
3. Reset the sensor. With the car off, unplug anything wired to the 12V battery, such as a
   dashcam. Disconnect the battery's negative (−) terminal for 5 minutes, then reconnect it firmly.
   Keep the hood open and the key with you: without 12V power the doors and hood may not open
   electrically. The clock and some settings may reset.
4. Leave the car locked overnight, or for at least 4 hours, so the sensor can settle.
5. Without pressing the brake, press the start button through ACC, ON and OFF three times. Then
   start the car and try step 1 again.

Steps 3 to 5 brought the reading back on a 2022 Ioniq 5
([#40](https://github.com/zpoon/gen5w-BatteryWatchdog/issues/40)).

Still nothing? Check the sensor's fuse. Hyundai's 2022 Ioniq 5 manual (UK) lists it as **AMS**, 10A,
in the motor compartment fuse box. Other cars may differ, so go by the diagram in yours. If the fuse
is fine, ask a dealer to check for a 12V battery sensor fault.

### Service not starting

If Diagnostics or NEMESIS's own log shows `giving up on battery.watchdog/...`,
see [docs/TECHNICAL.md](docs/TECHNICAL.md#nemesis-giving-up).

### Reporting a problem

Include your car, model year, head-unit firmware
and a photo of the top of Diagnostics.

## Uninstall

**HMG-API mod:** in the HMG-API app, tap **Battery Watchdog**, then **Remove**,
then **Apply changes**. Its settings are kept by HMG-API in case you install it
again.

**NEMESIS package:** in the NEMESIS manager, open **Packages**, select **Battery Watchdog**
(`battery.watchdog`) and tap **Uninstall**. From a shell,
`nemesis uninstall battery.watchdog` does the same. Settings and history are
stored in `/data/nemesis/state/battery.watchdog/` and stay after uninstalling,
so a reinstall picks them up again. Uninstalling also leaves a copy of the
history (no settings) in `/data/local/tmp/battery.watchdog-history/` for
**Import history**, e.g. in the HMG-API version.

To remove everything, tap **Settings → Tools → Delete all data** first: it
stops the monitor and deletes the history, settings, the firmware check and
that copy. Then uninstall.

## Building from source

Every push to `main` is built and tested by GitHub Actions
([`.github/workflows/build.yml`](.github/workflows/build.yml)) with the
official Android SDK tools, and pushing a `v*` tag publishes a release.

**Versions:** the `VERSION` file holds the next release's version (e.g.
`0.5.0`). Builds from pushes are test builds, stamped `0.5.0-beta.<run>`;
publishing a release tagged `v0.5.0` builds the plain `0.5.0`. The Android
`versionCode` comes from the version and the run number (`tools/version.sh`), so
a release ranks above every test build of its version. The NEMESIS `package-version` in `NEMESIS.data` must be dotted numbers,
so it is stamped `0.5.1` for a release and `0.5.1.<run>` for a test build.
APKs are signed with a fixed key from the `BWD_KEYSTORE_B64` repository
secret, so updates install in place; without it each build gets a throwaway
key and NEMESIS has to reinstall the app on every update.
Bump `VERSION` once after each release, not for every test build.

To build locally you need a JDK and an Android SDK with build-tools 30.0.3
(the last version with `dx`, which the KitKat-based head unit needs) and
platform 30:

```
ANDROID_SDK=~/Android/Sdk tools/build_apk.sh
cp app/batterywatchdog.apk package/app/batterywatchdog.apk
tools/make_package.sh            # -> dist/gen5w-BatteryWatchdog-USB.zip
tests/test_service.sh            # service test with mocked car services
```

Project layout:

```
package/                 the NEMESIS package
  NEMESIS.data           app + background service (battery.watchdog/watch)
  svc/watchdog.sh        the monitor (root, read-only)
  scripts/post.sh        default settings; restarts the service after install
app/                     the on-screen app (Java, no resources)
research/odex-dump/      read-only USB dump of firmware files, for offline checks
research/probe-12v/      USB probe that reads the values (verified firmware only)
tests/                   service test with mocked car services
tools/                   APK build, packaging, and check_firmware.py
package/known_firmware.txt  hand-verified firmware builds and their numbers
docs/TECHNICAL.md        data sources, internals, porting notes
```

## Credits

- Battery Watchdog is made by Nicholas Torkos ([zpoon](https://github.com/zpoon)).
- Build and packaging tools, and the app's settings pattern, are adapted from
  [hkmc-coldstart-heat](https://github.com/eclipseempire/hkmc-coldstart-heat) (MIT).
- Service names, transaction codes and the pop-up broadcast come from the
  research in [egmp-aa-ev-feat](https://github.com/willemcvu/egmp-aa-ev-feat).
- Display wake detection is based on
  [hkmc-factory82](https://github.com/armandodollia/nemesis-package-builds).
- The split-view signal (`Settings.System` `split_screen_status`) and the
  day/night signal (Android's night mode) were found by
  [Launchpad / gen5w-preconditioning](https://github.com/paytondevs/gen5w-preconditioning).
- The idea of a card layout with a separate settings page and day/night colors
  came from mbudden's
  [gen5w-batterywatchdog-simple](https://github.com/mbudden/gen5w-batterywatchdog-simple)
  fork. This app's version is its own design; no code from the fork is used.

## License

[MIT](LICENSE)
