# Technical notes

Details for contributors and anyone porting Battery Watchdog to another car.
For installing and using it, see the [README](../README.md).

## Data sources

All reads are getters on the telematics service `tm_hscan_service`
(`com.hkmc.telematics.hscan.tm_interface.ITM_HSCANService`), called with
`service call tm_hscan_service <txn>`. Nothing is written to the car.

| txn | getter | type | used for |
|---|---|---|---|
| 137 (0x89) | `getBatSoc` | int, 1 % per unit | 12V state of charge |
| 74 (0x4a) | `remainBatteryPercentage` | float, % | main (HV) battery charge |
| 214 (0xd6) | `getXEV_Bms_GDS_SOH` | int, raw byte | HV battery health index (100 = new) |

When the 12V sensor gives no level (0 or no answer: a Creta EV answers 0 every time),
the 12V level comes from body control instead, on `com.hkmc.micom.bcm`
(`com.hkmc.bcm.IBCMService`), with `service call com.hkmc.micom.bcm <txn>`:

| txn | getter | type | used for |
|---|---|---|---|
| 61 (0x3d) | `getBatSoc_M` | int, 1 % per unit; -1 none | body control's own 12V level (`RES_C_BAT_SOC_M`) |
| 30 (0x1e) | `getSocStatus` | int, 1 % per unit; -1 none | the body bus `Batt_SoC` signal |

These are the car telematics service's own sources for its 12V level
(`Vehicle.Electronics.Battery.Level` in `HKMC_TAppService`: `getBatSoc_M`, then
`getSocStatus`, then `getBatSoc`, with 0 and -1 as no value; the same on the Ioniq 5
260903 and the Creta Electric India 260430). Battery Watchdog keeps the sensor first, so
cars that have it read as before. Both numbers are only ever looked up by name in the
firmware's own `IBCMService$Stub` (the same on every firmware checked) and called only
when `service list` shows that interface. The status file says which source answered
(`soc_src`: sensor, bcm, bcm_status) and keeps both body control values raw
(`bcm_soc_m`, `bcm_soc_status`). The sensor's own flags at the last reading are there too
(`sns_state`, `sns_invalid`, `sns_error`, `aux_opt`), and in Diagnostics. A unit that has never had a 12V level from any source
counts the readings and drives without one (`ever12v`, `no12v`, `no12v_drives`); after
50 readings over 2 drives the app says the car doesn't report the 12V level, never on a
unit that once had one.

**Car on and why the head unit started** (both looked up by name, like the 12V getters,
and called only when `service list` shows the interface):

| service | txn | getter | used for |
|---|---|---|---|
| `com.hkmc.micom.bcm` | 17 (0x11) | `getIGNStatus` | ignition 1 on (a boolean): what makes a drive (`bcm_ign`) |
| `com.hkmc.micom.system` (`com.hkmc.micom.ISystemService`) | 83 (0x53) | `getMicomBootMode` | why the head unit started (`sys_bootmode`): MICOM's `SystemProtocol.BootMode` |

The numbers are the same on the Ioniq 5 260903, the EV6 US 260507 and Canada 260903 and
the Creta EV 260430. The head unit wakes itself about every 30 minutes for about 2 hours
after the car is parked, screen and all; with the screen as the only sign, each wake-up
counted as a drive (#33). With the ignition known, a wake-up is one `wake` row in
`log.csv` (a parked reading, never a drive or a warning) and the drive starts when the
ignition comes on. The start reason (`normal`, `rtc_wakeup`, `charging`, `12v_low_alert`,
`download_reservation`, `modem_window_end`, ...) goes into the session log line and the
status (`boot_mode`, `wakes`, `last_wake`).

**HV health from the battery controller's own diagnosis.** On some cars
`getXEV_Bms_GDS_SOH` stays 0 (a Creta EV; a 2022 EV6, #31). The car's diagnosis service
(`hscand`) asks the battery controller for its status block (UDS `22 01 05`) and the cell
voltages (`22 01 02`/`03`/`04`) about every 5 minutes through the MICOM, and `MicomD` logs
the answers (`... m => c : ... 62 01 05 ...`). A background reader (`bms_watch`,
`logcat -v time -s MicomD:D`) takes the numbers from them; nothing is sent to the car.
Counting from the byte after `62 01 05` (1 = the first), two layouts are read: **a**, bytes
25-26 big-endian SOH x10 (the Kona/Ioniq "2105" layout), byte 31 / 2 the dash's battery level,
bytes 28-29 the energy left in 2 Wh steps; and **b**, the same one byte further on (26-27, 32,
29-30), which a Creta EV's answers fit (#36: 39 of 39 real answers over four days, none fit
**a**; its SOH matched a service report; the energy bytes are assumed to shift too). In
`22 01 02`-`04` the cells start at byte 4, 0.02 V each. The main loop uses a layout only when
its battery level matches the car's own (`hv10`) within 2 points, and skips an answer where
both match with different health (`bms_check` ok, mismatch or ambiguous; `bms_layout` a or
b), so a car whose answer has yet another layout gets nothing rather than a wrong number. The app shows it when the car's own getter has nothing. `bms.csv` keeps one
line every 30 min at most: time, SOH x10, battery level x10, Wh, lowest and highest cell in
mV, cells. **The same poll reads the VIN (`62 f1 90`): no MicomD line is ever written**, to
the log, the state files or an export; only the numbers above are. Layout **b** from a Creta EV owner's
replay (#36); credit to go-micomd's EV6 notes for the
diagnosis relay. Off with `bms_diag` = 0.

Outside temperature (context only, never used for decisions) is tried from,
in order:

1. The telematics ECO JSON `"outTemperature"` in logcat (whole °C), as
   [hkmc-coldstart-heat](https://github.com/eclipseempire/hkmc-coldstart-heat).
   Matches the dash, but only appears a few minutes into a drive.
2. The UI log line `setOutsideTempUIAdvanced::temp = N F` (or `N C` on a car
   set to Celsius), coldstart-heat's fallback.
3. `dumpsys com.hkmc.micom.datc`, available right away. On the reference car
   it shows the raw CAN values in hex: `OutTempC : 0xff` and
   `OutTempF : 0x6e`. Decoded as C = 0.5 × raw − 40 and F = raw − 40, so
   `0x6e` = 70 °F, matching the dash at the time. egmp-aa-ev-feat found the
   same 0.5 × raw − 40 °C matches the dash for this DATC signal;
   [commaai/opendbc](https://github.com/commaai/opendbc) lists −41 °C / −42 °F
   offsets for `CR_Datc_OutTempC/F`, which read 2 °F low here. `0xfe`/`0xff`
   mean not available (the C value is `0xff` with the display set to °F). Only
   those two keys with hex values are used, within −45…55 °C.

The last value is kept for up to 30 minutes, so the reading doesn't blank
between log lines.

It is shown in the unit the car shows (`temp_unit`, `temp_unit_src` in the status
file), looked up every 10 minutes from:

1. `TempUnit` in the same climate dump: the car's own setting. 1 = °C and 2 = °F
   on these cars (the climate service's `isUnitCelsius`/`isUnitValid`, firmware
   260903; some older models use 0/1, so 0 isn't trusted).
2. Which of `OutTempC`/`OutTempF` the car fills: it sends the unit it shows.
3. The head unit's region: `.USA.` in `ro.build.product` °F, any other °C.

The status file records `temp_src` (`climate`, `eco_log` or `ui_log`) and the
climate-dump line it looked at (`temp_line`). No transaction numbers are
involved.

Reference probe on a 2023 Ioniq 5 SEL (US), head-unit firmware 260507, car on
and parked:

| txn | reply | decoded |
|---|---|---|
| 137 | `Parcel(00000000 00000053 '....S...')` | 83 %. Logcat at the same time: `TM_HSCANService engine : true/batSoc : 83` |
| 74 | `Parcel(00000000 428d0000 '.......B')` | 70.5 % |
| 214 | `Parcel(00000000 00000064 'd...')` | 100 |
| 211 | `Parcel(00000000 00000000 '........')` | not used |

137 clearly reads a different battery from the HV charge (83 vs 70.5), which
leaves the 12V. Readings later the same evening were 85 %.

The 12V voltage and current aren't exposed by any binder method found so far;
the battery sensor's SOC estimate is the best available signal.

## Firmware verification

Transaction numbers are positions in `ITM_HSCANService`'s method list. They're
stable within a firmware build but can shift between builds, and the same
service has functions that must never be called by accident
(egmp-aa-ev-feat lists `setCanSignalValue`, `reqResetSignals` = 132,
`setValetModeOnOff`, `requestDiag`, `resetDrivingInfo`, charging and climate
requests). So the numbers are never used blindly:

1. **Resolved by name (app).** On launch the app searches `/system/framework`,
   `/system/app`, `/system/priv-app` and the vendor equivalents: first every
   `.odex`/`.dex` file (streamed in 1 MiB chunks, parsed only if it contains
   the Stub class), then `classes*.dex` inside `.jar`/`.apk` files for builds
   that aren't odexed. It parses hits with `TxnResolver` (a Java port of
   hkmc-coldstart-heat's `dexodex.py`), and reads
   the `TRANSACTION_getBatSoc`, `TRANSACTION_remainBatteryPercentage` and
   `TRANSACTION_getXEV_Bms_GDS_SOH` constants from
   `ITM_HSCANService$Stub`. It saves them to `txn` with the firmware id
   (`ro.build.version.incremental`). No binder calls are needed for this.
   On 260507 the definition is in `/system/framework/com.hkmc.ext.hcan.odex`.
   What it searched and found is in `resolve.log` (shown in Diagnostics under
   "lookup by name"); a miss is remembered per firmware and app version
   (`resolve_miss`) so the search doesn't repeat on every launch.
2. **Hand-verified firmware (app and service).** `package/known_firmware.txt`,
   one line per build with its own numbers:
   `<ro.build.version.incremental> <soc> <hv> <soh>  # car, firmware`
   (`-` for a missing one). Both the service and the app read this one file
   from the installed package. Currently
   `eng.vmadmin.20260507.094910  137  74  214` (2023 Ioniq 5 SEL US, 260507).
3. **Manual override (app).** Settings → Tools → "use built-in numbers…", with a
   warning; saved to `txn` as `source=manual-override` for this firmware only.

The service uses `txn` only if its `fw` matches the running firmware, and
`service list` must show `tm_hscan_service: [com.hkmc.telematics.hscan.tm_interface.ITM_HSCANService]`.
Otherwise it reports `state=unverified` (or `verify=interface_mismatch`),
makes no calls, and rechecks every minute. The app's own reads (SOH box, Read
sensor now, Test run) follow the same rules.

`tests/test_service.sh` checks that an unknown firmware, a `txn` file from a
different firmware, and a wrong interface all result in **zero** binder calls;
`tests/test_resolver.sh` builds an AIDL-shaped fixture into a real DEX with
`dx` and checks the resolver (plain and ODEX-wrapped).

## How the service works

`package/svc/watchdog.sh` runs as a NEMESIS `mode=restart` service
(`battery.watchdog/watch`, root). Gen5W usually suspends rather than reboots
between drives (QuickBoot), so one service process sees many drives.

- Every `poll_s` (15 s) it checks whether the car is on: the ignition
  (`getIGNStatus`) where it's known, else the display state with `dumpsys power`
  (detector from hkmc-factory82). Under HMG-API, `hv.ready`.
- A **new drive** (session) starts when the display comes back on after being
  off for at least `min_off_s` (10 min; shorter stops continue the same
  drive), when the wall clock jumps by `gap_s` (defaults to `min_off_s`)
  because the unit was asleep, or when the service starts. The app also
  merges drives separated by less than `min_off_s` when it draws the chart
  and the 7-day summary, which tidies older history.
- At a session start it waits `settle_s` (30 s), samples, and compares with the
  previous session: low 12V, drop while parked (last sample of the previous
  drive → first sample of this one, with time parked and a per-day rate), and
  whether the previous drive of 20 min or more ended lower than it started.
  Warnings go to the factory toast (`com.hkmc.intent.action.TOAST`) and to
  `warnings`.
- **Not charging while READY** (`live_check`): this one pops up during a drive, so any
  doubt means no pop-up. All of it has to hold: the car says READY at every reading looked
  at (`X_RDY`, or `hv.ready` under HMG-API; not known means no pop-up); 8 points
  (`live_drop`) down from the highest level of the last 30 minutes (`live_min`), over 5
  minutes or more; 5 of them left without the largest single step, as the sensor corrects
  itself in one step (7, 14 and 17 points on healthy cars); the converter's energy total
  (`ldc_sum`) rose by less than 120 W on average, where it's read (healthy cars: 240 W or
  more in every 5 minutes of four logs); and the same at the next reading. The display
  going off, another source for the level, a long gap or no READY starts it over. Again
  only 15 points further down. A fall it kept quiet about while READY is in the monitor's
  log with the reason. From one car's log (ICCU failed 2026-11-23: 91 to 70 % in 31 minutes;
  this comes after 9); not known: what a failed converter's total does. From 3 points down
  it samples every `early_s`. `rundown` (`when lowest last-said times`) drives
  the follow-up (`rundown_note`): the same car's 12V died a month after the repair with
  normal readings until the evening before.
- **Relearning** (`miss_tick`): no 12V level for 10 minutes with the car on, on a car that
  had one (`ever12v`, or a drive history): state `relearning`, since `gone`. When the level
  is back (`relearned`) the previous drive is dropped and falls while parked don't warn for
  a day. `replaced` is the app's **12V battery replaced** button.
- While the display is on it samples every `interval_s` (300 s), and every
  `early_s` (60 s) during the first `early_min` (15) minutes of a drive, so the
  analysis can measure how quickly the 12V recovers (charge acceptance). That
  adds about 12 lines per drive.

The script is written for the head unit's shell, **mksh R43 (2013)**, and
KitKat's toolbox:

- No `(` inside `${...}` patterns or `case` patterns that R43 can mis-parse.
  An earlier version that matched on `Parcel(` failed with
  `syntax error: '{' unmatched`. The binder reply is split on whitespace instead.
- No `0x`/`16#` arithmetic (hex is converted by hand), no `mv -f`, no `tail`.
- Falls back to uptime if `date +%s` isn't supported.

CI fetches Debian's 2013 build of mksh R43 and runs `tests/test_service.sh`
under it, plus `sh` and a current mksh.

## Extra getters (logged raw)

Besides the 12V reading, the service logs five more read-only getters from the
same telematics interface, **only when the app found their numbers by name on
this firmware**. Not from `known_firmware.txt` or a manual override, so a
number from another build is never called. The values are logged as returned
(the reply's first word, as a number), because what they mean isn't settled
yet.

| Column | Getter | Expected use |
|---|---|---|
| `sns_state` | `getBATSNSRState` | the 12V battery sensor's state (recalibrating, settling) |
| `sns_invalid` | `getBATSNSRInvalid` | the 12V reading isn't valid now: skip it, or explain a sudden jump |
| `sns_error` | `getBATSNSRError` | the sensor reports a fault: the 12V reading can't be trusted |
| `aux_opt` | `get_BAT_AuxBattOpt` | Auxiliary Battery Saver+ setting: whether recharges while parked can happen |
| `chg_status` | `getChargingStatus` | main battery charging: the 12V is kept up while plugged in |

**The 12V converter** (part of the ICCU; 0.8.2, NEMESIS version only: HMG-API doesn't offer these yet), on the EV
service (`com.hkmc.micom.hev`, interface `com.hkmc.hev.IHEVService`), read-only through `getHEVStatus(number)`. The
call's number and each reading's (`HEVManager$HEVFlag`) are looked up by name, never for an override, and called only
when `service list` shows that interface.

| Column | Reading | What seven logs from Kilowatch show (healthy cars) |
|---|---|---|
| `ldc_on` | `CF_LDC_12VCHARGE` | 1 with the car READY (all but one of about 6,100 readings) and while AC charging, else mostly 0 |
| `ldc_sum` | `LDC_LOADPWRSUMVAL` | the converter's energy this drive, it seems in 10 Wh: one step every 1-2 minutes, starting again with each drive |
| `ev_rdy` | `EV_RDY` | 1 = READY |

They're only logged and shown in Diagnostics. How they read with a failed ICCU isn't known, so no warning uses them yet.
The hope: READY with `ldc_on` 0, or `ldc_sum` standing still for minutes, says it sooner than the 12V level falling.

The app saves these numbers in `txn` next to `soc`/`hv`/`soh` (with `ext=1`
once looked up). A `txn` saved by an older version is looked up again once.
Diagnostics shows them on the "logged too (by name)" line.

## Storage writes

Writes happen only at a sample (every `interval_s` while the display is on)
and at a drive start: one ~60-byte line appended to `log.csv`, and small
rewrites of `status` and `last`. The line counter is saved every 50 samples.
Command output is parsed in memory (newline `IFS`), not through temp files or
here-documents. Polling the display, logcat and the climate dump only reads.
Estimated well under 1 GB of physical writes a year at typical use, a tiny
fraction of an eMMC's rated endurance.

## Files on the head unit

Package: `/data/nemesis/apps/battery.watchdog/`.
Service log: `/data/nemesis/logs/battery.watchdog/watch.log`
(`nemesis log service battery.watchdog/watch`).
NEMESIS's own log: `/data/nemesis/nemesis.log`.

State and settings: `/data/nemesis/state/battery.watchdog/`

| file | contents |
|---|---|
| `log.csv` | `epoch,event,raw_hex,pct10,soh_raw,hv10,temp_c,sns_state,sns_invalid,sns_error,aux_opt,chg_status[,ldc_on,ldc_sum,ev_rdy]` (the last three only where they're read; `event` = `start`/`sample`). The last five are raw (see "Extra getters"), empty when not looked up. Older lines have only the first seven. Rotates to `log.old.csv` at `max_lines` (4000). **Settings → Tools → Export to USB** converts it to `readings.csv` and `drives.csv` |
| `sessions` | one line per finished drive: `start_epoch minutes start_pct10 end_pct10` |
| `warnings` | every warning raised, timestamped |
| `status` | latest state, read by the app |
| `sess_start`, `last` | first and most recent sample of the current drive |
| one-value files | settings: `enabled`, `warn_pct`, `drop_pct`, `interval_s`, `toast_start`, and optional `live_drop`, `live_min`, `bms_diag` (0 = don't read the battery controller's diagnosis), `low_again` (points further down before "12V battery low" pops up again, default 5; state in `low_warned`), `min_off_s`, `poll_s`, `gap_s`, `settle_s`, `max_lines`, `early_s`, `early_min` |

`pct10` and `hv10` are tenths of a percent (`725` = 72.5 %).

## Porting to another car or firmware

For owners:

1. Install the package and open the app. If Diagnostics shows
   `verification: resolved (…)`, the numbers were found by name and the
   monitor runs. Please still file a
   [firmware report](https://github.com/zpoon/gen5w-BatteryWatchdog/issues/new?template=firmware-report.yml) so the
   compatibility table grows.
2. If it shows **Paused**, check the numbers **offline**, without calling them:
   - put the two files from `research/odex-dump/` on the root of a USB drive,
     insert it with the car on and parked, approve, and wait a few minutes
     (files land in `odex-dump/` on the drive; nothing is sent to the car);
   - on a computer, run `python3 tools/check_firmware.py <drive>/odex-dump`.
   - Paste its output into a firmware report. Don't attach the firmware files.

For maintainers, adding a build:

1. Take the `known_firmware.txt line:` printed by `check_firmware.py` and
   fill in the car and firmware version in the comment.
2. Sanity-check: `getBatSoc` must be present; the interface line must say
   `tm_hscan_service is …ITM_HSCANService`.
3. Append the line to `package/known_firmware.txt`, add a row to the README
   compatibility table, push, and publish a release (the `VERSION` file sets
   the version). CI runs the service and resolver tests on every push.

`os=any` in `package/NEMESIS.data`: the Package Store shows every firmware as compatible, as the
numbers are looked up by name on the unit. A firmware where that fails shows **Paused** and nothing
is read, so listing versions there protected nothing.

Builds where the app reports `resolved` don't need a `known_firmware.txt`
entry (the lookup already works), but one doesn't hurt as a fallback.

Only after the numbers are confirmed should anyone run `research/probe-12v/`,
which calls them directly. Its raw replies decode like this: a small number
such as `00000053` is an integer (1 raw = 1 %); something like `42b40000` would be a float (the monitor tells them apart itself; there's no Decode setting since 0.8.1, issue #28);
`00000000` every time means the firmware doesn't fill it.

## NEMESIS "giving up"

If NEMESIS's log shows `giving up on battery.watchdog/<service>`, it stopped
launching that service after it crashed repeatedly. On the reference car this
persisted across package updates **and** a head-unit reboot, and
`nemesis service start` didn't clear it. Renaming the service (`monitor` →
`watch` in v0.2.6) gave it a clean slate. **Settings → Tools → Test run** runs the
script directly, outside NEMESIS, to tell a script problem from a NEMESIS one.

## Testing

```
tests/test_service.sh            # sh
tests/test_service.sh mksh       # any shell
BT=<build-tools dir with dx> tests/test_resolver.sh   # TxnResolver + check_firmware.py
python3 tests/test_analyze.py    # tools/analyze.py on simulated healthy / failing cars
```

It mocks `service`, `am`, `dumpsys` and `logcat`, runs two drives (83 % → 64 %
with the display off in between), and checks the status file, the log and the
parked-drop toast.

## Offline analysis (experimental)

`tools/analyze.py` is where new health heuristics are tried before they go
into the app. Run it on an Export to USB folder:

```
python3 tools/analyze.py BatteryWatchdog-export-<date> [--csv features.csv] [--plot report.png]
python3 tools/analyze.py BatteryWatchdog-export-<date> --share data.zip
```

`--share` writes the zip for a data submission: `raw/log.csv`,
`raw/log.old.csv`, `raw/sessions`, `raw/warnings` and three settings, with every
epoch moved back by one random whole number of weeks, plus `info.txt` with the
app, verification and shell lines from Diagnostics. The analysis reads that zip,
once extracted, the same way as an export.

It splits the log into drives (stops under 10 min are merged, as in the app)
and parked periods, and works out for each:

| feature | meaning | why |
|---|---|---|
| charge acceptance | rise per 10 min over the first 15 min of a drive | a worn battery takes charge slowly |
| ceiling | highest level on drives of 30+ min | sulfation lowers the level it can reach |
| parked drain | points lost per day parked | parasitic drain or high self-discharge |
| recharges | parks where the level went up (Auxiliary Battery Saver+) | it tops up more often when the battery is weak |
| start level | level at each drive start | slow downward drift |
| jumps | changes of 8+ points between samples | the sensor recalibrating, not a trend |

"Normal" is learned from the car's first 14 days (median and MAD, so a single
odd reading doesn't move it). The last 7 days are then compared with it, and
the script prints Normal, Watch or Check battery with its reasons. Parks where
the main battery was below 20 % are left out of the drain figures, since the
car may stop charging the 12V from it there (owners' reports: 20 %, 10 % after
an update; the manual only says it depends on the high-voltage battery's
condition). A 12V warning under 20 % suggests plugging in (`MAIN_LOW`,
`LowMain`). The thresholds are starting points
to tune on real exports, not validated limits; `tests/test_analyze.py` only
proves that the logic separates simulated healthy and failing batteries.

Diagnostics also lists the battery-related function names in the telematics
interface (names only; nothing is called), to see what else could be logged.
