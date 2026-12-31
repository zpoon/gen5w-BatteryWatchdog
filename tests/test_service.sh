#!/bin/sh
# Desktop test of package/svc/watchdog.sh with mocked service/am/dumpsys/logcat/getprop.
# Usage: tests/test_service.sh [shell]   (default: sh; CI also runs it under mksh R43)
# The cases run at the same time (about 20 s); a failing one prints its output and
# the run ends with FAILED and its names.
set -e
SH=${1:-sh}
ROOT=$(cd "$(dirname "$0")/.." && pwd)
KNOWN_FW=eng.vmadmin.20260507.094910
IFACE=com.hkmc.telematics.hscan.tm_interface.ITM_HSCANService

"$SH" -n "$ROOT/package/svc/watchdog.sh"

# setup <dir>: mock bin + defaults (known firmware, real interface, 83 %, display on)
setup() {
    T=$1
    mkdir -p "$T/state" "$T/bin"
    # the head unit's toolbox mv: no options ("mv -f a b" fails there)
    printf '#!/bin/sh\nfor a; do case "$a" in -*) echo "failed on '"'"'$a'"'"' - No such file or directory" >&2; exit 255;; esac; done\nexec %s "$@"\n' "$(command -v mv)" > "$T/bin/mv"
    cat > "$T/bin/service" <<EOT
#!/bin/sh
case "\$1" in
check) if [ -e $T/svc_down ]; then echo "Service \$2: not found"; else echo "Service \$2: found"; fi; exit 0;;
list)  [ -e $T/svc_down ] && exit 0; echo "17	tm_hscan_service: [\$(cat $T/iface)]"
       [ -e $T/bcm_iface ] && echo "30	com.hkmc.micom.bcm: [\$(cat $T/bcm_iface)]"
       [ -e $T/sys_iface ] && echo "31	com.hkmc.micom.system: [\$(cat $T/sys_iface)]"
       [ -e $T/hev_iface ] && echo "32	com.hkmc.micom.hev: [\$(cat $T/hev_iface)]"; exit 0;;
esac
if [ "\$2" = com.hkmc.micom.hev ]; then
    echo "hev:\$3 \$4 \$5" >> $T/calls
    case "\$3 \$4 \$5" in
    "3 i32 59") echo "Result: Parcel(00000000 00000001   '........')";;
    "3 i32 73") echo "Result: Parcel(00000000 0000002a   '*.......')";;
    "3 i32 44") echo "Result: Parcel(00000000 00000001   '........')";;
    *)  echo "Result: Parcel(00000000 ffffffff   '........')";;
    esac
    exit 0
fi
if [ "\$2" = com.hkmc.micom.system ]; then
    echo "sys:\$3" >> $T/calls
    case "\$3" in
    83) echo "Result: Parcel(00000000 \$(cat $T/boot 2>/dev/null || echo 00000001)   '........')";;
    *)  echo "Result: Parcel(00000000 00000000   '........')";;
    esac
    exit 0
fi
if [ "\$2" = com.hkmc.micom.bcm ]; then
    echo "bcm:\$3" >> $T/calls
    case "\$3" in
    17) echo "Result: Parcel(00000000 \$(cat $T/ign 2>/dev/null || echo 00000001)   '........')";;
    50) echo "Result: Parcel(00000000 \$(cat $T/bcm_m 2>/dev/null || echo ffffffff)   '........')";;
    51) echo "Result: Parcel(00000000 \$(cat $T/bcm_st 2>/dev/null || echo ffffffff)   '........')";;
    *)  echo "Result: Parcel(00000000 00000000   '........')";;
    esac
    exit 0
fi
echo "\$3" >> $T/calls
case "\$3" in
\$(cat $T/txn_soc)) echo "Result: Parcel(00000000 \$(cat $T/socval)   '....S...')";;
214) echo "Result: Parcel(00000000 00000064   'd...')";;
74)  echo "Result: Parcel(00000000 \$(cat $T/hvval)   '.......B')";;
140) echo "Result: Parcel(00000000 00000002   '........')";;
141) echo "Result: Parcel(00000000 00000000   '........')";;
142) echo "Result: Parcel(00000000 00000001   '........')";;
225) echo "Result: Parcel(00000000 00000001   '........')";;
86)  echo "Result: Parcel(00000000 00000003   '........')";;
*)   echo "Result: Parcel(00000000 00000000   '........')";;
esac
EOT
    printf '#!/bin/sh\necho "$*" >> %s/am\n[ "$2 $3" = "--user 0" ] || { echo "Error: no --user 0 (a broadcast to all users is refused)" >> %s/am_bad; exit 1; }\ncase "$5" in *PANEL_REFRESH) exit 0;; esac\necho "$8" >> %s/toasts\n' "$T" "$T" "$T" > "$T/bin/am"
    printf '#!/bin/sh\ncase "$1" in power) cat %s/disp;; com.hkmc.micom.datc) cat %s/datc 2>/dev/null;; esac\n' "$T" "$T" > "$T/bin/dumpsys"
    printf '#!/bin/sh\ncase "$1" in sys.boot_completed) cat %s/booted;; ro.build.product) cat %s/product 2>/dev/null;; *) cat %s/fw;; esac\n' "$T" "$T" "$T" > "$T/bin/getprop"
    echo 1 > "$T/booted"
    printf '#!/bin/sh\ncat %s/logcat 2>/dev/null\n' "$T" > "$T/bin/logcat"
    printf '10-29 18:42:18.630 I/ECO( 548): {"speed":0,"outTemperature":12,"x":1}\n' > "$T/logcat"
    chmod +x "$T/bin/"*
    echo 00000053 > "$T/socval"; echo 137 > "$T/txn_soc"
    echo 428d0000 > "$T/hvval"
    echo "mWakefulness=Awake" > "$T/disp"
    echo "$KNOWN_FW" > "$T/fw"; echo "$IFACE" > "$T/iface"
    echo 0 > "$T/state/bms_diag"   # no background MicomD reader unless a case wants one (M1, M2)
    : > "$T/calls"
}
run() {   # run <dir> <loops>
    BWD_TEST_PATH="$1/bin" BWD_STATE="$1/state" BWD_TEST=1 BWD_TEST_LOOPS=$2 "$SH" "$ROOT/package/svc/watchdog.sh" > "$1/out" 2>&1
}
fail() { echo "FAIL: $*"; [ -n "$T" ] && { cat "$T/out" 2>/dev/null; cat "$T/state/status" 2>/dev/null; }; exit 1; }

# A: known firmware, two drives with the display off in between
t_A() {
    T=$(mktemp -d); setup "$T"
    ( sleep 4; echo "mWakefulness=Asleep" > "$T/disp"; sleep 3; echo 00000040 > "$T/socval"; echo "mWakefulness=Awake" > "$T/disp" ) &
    run "$T" 12; wait
    grep -q '^state=ok' "$T/state/status" || fail "A: status not ok"
    grep -q '^verify=known_firmware$' "$T/state/status" || fail "A: should use the known-firmware numbers"
    grep -q '^pct10=640' "$T/state/status" || fail "A: last reading should be 64.0%"
    [ "$(grep -c ',start,' "$T/state/log.csv")" -eq 2 ] || fail "A: expected 2 sessions"
    grep -q '00000053,830' "$T/state/log.csv" || fail "A: first reading should be 83.0%"
    grep -q 'dropped 19.0 pts while parked: 83.0% -> 64.0%, outside 12C' "$T/toasts" || fail "A: expected parked-drop warning toast"
    grep -q '^hv10=705$' "$T/state/status" || fail "A: main battery SOC should be 70.5%"
    grep -q '^temp_c=12$' "$T/state/status" || fail "A: outside temp should be 12 C"
    grep -q '^parked_min=0$' "$T/state/status" || fail "A: parked minutes should be recorded"
    grep -q ',705,12,,,,,$' "$T/state/log.csv" || fail "A: log rows should carry hv10 and temp (extras empty on known firmware)"
    grep -q PANEL_REFRESH "$T/am" 2>/dev/null && fail "A: no panel refresh outside HMG-API"
    rm -rf "$T"; echo "  A known firmware: ok"
}

# A2: hand-verified firmware (no lookup by name) never calls the extra getters
t_A2() {
    T=$(mktemp -d); setup "$T"; run "$T" 3
    grep -qE '^(140|141|142|225|86)$' "$T/calls" && fail "A2: known_firmware must not call extra getters"
    rm -rf "$T"; echo "  A2 known firmware calls no extras: ok"
}

# B: unknown firmware, nothing resolved -> no binder calls at all
t_B() {
    T=$(mktemp -d); setup "$T"; echo eng.other.20990101.000000 > "$T/fw"
    run "$T" 3
    grep -q '^state=unverified' "$T/state/status" || fail "B: should be unverified"
    grep -q '^verify=unverified_firmware$' "$T/state/status" || fail "B: reason should be unverified_firmware"
    [ ! -s "$T/calls" ] || fail "B: made binder calls on unverified firmware: $(cat "$T/calls" | tr '\n' ' ')"
    [ ! -s "$T/state/log.csv" ] || fail "B: logged readings on unverified firmware"
    rm -rf "$T"; echo "  B unknown firmware: no calls"
}

# C: unknown firmware with numbers resolved by name for THIS firmware
t_C() {
    T=$(mktemp -d); setup "$T"; echo eng.other.20990101.000000 > "$T/fw"; echo 140 > "$T/txn_soc"
    printf 'fw=eng.other.20990101.000000\nsoc=140\nhv=74\nsoh=214\nsource=test\n' > "$T/state/txn"
    run "$T" 3
    grep -q '^state=ok' "$T/state/status" || fail "C: should run with resolved numbers"
    grep -q '^verify=resolved_by_name$' "$T/state/status" || fail "C: reason should be resolved_by_name"
    grep -q '^pct10=830' "$T/state/status" || fail "C: should read 83% via txn 140"
    grep -q '^137$' "$T/calls" && fail "C: must not call the built-in 137"
    rm -rf "$T"; echo "  C resolved numbers: ok"
}

# D: resolved numbers from a DIFFERENT firmware are ignored
t_D() {
    T=$(mktemp -d); setup "$T"; echo eng.other.20990101.000000 > "$T/fw"
    printf 'fw=eng.older.20250101.000000\nsoc=137\n' > "$T/state/txn"
    run "$T" 3
    grep -q '^state=unverified' "$T/state/status" || fail "D: stale txn file must not be used"
    [ ! -s "$T/calls" ] || fail "D: made binder calls with a stale txn file"
    rm -rf "$T"; echo "  D stale numbers: ignored"
}

# E: known firmware but the service isn't the expected interface
t_E() {
    T=$(mktemp -d); setup "$T"; echo com.example.ISomethingElse > "$T/iface"
    run "$T" 3
    grep -q '^verify=interface_mismatch$' "$T/state/status" || fail "E: should detect interface mismatch"
    [ ! -s "$T/calls" ] || fail "E: made binder calls on the wrong interface"
    rm -rf "$T"; echo "  E wrong interface: no calls"
}

# F: a build listed in known_firmware.txt with its own numbers
t_F() {
    T=$(mktemp -d); setup "$T"; echo eng.kia.20270101.000000 > "$T/fw"; echo 141 > "$T/txn_soc"
    mkdir -p "$T/pkg"
    printf '# test table\neng.vmadmin.20260507.094910  137  74  214  # reference\neng.kia.20270101.000000  141  -  214  # other build\n' > "$T/pkg/known_firmware.txt"
    BWD_PKG="$T/pkg" BWD_TEST_PATH="$T/bin" BWD_STATE="$T/state" BWD_TEST=1 BWD_TEST_LOOPS=3 "$SH" "$ROOT/package/svc/watchdog.sh" > "$T/out" 2>&1
    grep -q '^verify=known_firmware$' "$T/state/status" || fail "F: should use the table entry"
    grep -q '^pct10=830' "$T/state/status" || fail "F: should read 83% via txn 141"
    grep -q '^74$' "$T/calls" && fail "F: hv is '-' for this build, must not call 74"
    grep -q '^137$' "$T/calls" && fail "F: must not call the reference build's 137"
    rm -rf "$T"; echo "  F per-build numbers from known_firmware.txt: ok"

    # G-J: outside temperature sources (context only)
}

temp_case() {   # temp_case <name> <datc file content or ''> <logcat content> <want temp_c> <want src>
    T=$(mktemp -d); setup "$T"
    if [ -n "$2" ]; then printf '%s\n' "$2" > "$T/datc"; fi
    printf '%s\n' "$3" > "$T/logcat"
    run "$T" 2
    grep -q "^temp_c=$4\$" "$T/state/status" || fail "$1: temp_c should be $4"
    grep -q "^temp_src=$5\$" "$T/state/status" || fail "$1: temp_src should be $5"
    rm -rf "$T"; echo "  $1: ok"
}
temp_case "G climate dump as on the car: C invalid, F raw 0x6e = 70F" "  OutTempC : 0xff
  OutTempF : 0x6e" "" 21 climate
temp_case "H climate dump, C raw 0x78 = 20C preferred over F" "OutTempC : 0x78
OutTempF : 0x6e" "" 20 climate
temp_case "H2 ECO log preferred over the climate dump" "OutTempF : 0x6e" '{"outTemperature":19}' 19 eco_log
temp_case "I UI log in Fahrenheit" "" "10-30 08:00:00.000 D/Climate( 99): setOutsideTempUIAdvanced::temp = 50 F" 10 ui_log
temp_case "J both raw values invalid, ECO log used" "OutTempC : 0xff
OutTempF : 0xfe" '{"outTemperature":-3}' -3 eco_log
temp_case "K decimal or unknown keys ignored" "OutTemp = 77 *glob*
OutTempF : 41
OutTempSnsr : 0x64" '{"outTemperature":5}' 5 eco_log
temp_case "I2 UI log in Celsius (car set to C)" "" "10-30 08:00:00.000 D/Climate( 99): setOutsideTempUIAdvanced::temp = 10 C" 10 ui_log
temp_case "L newest ECO line wins" "" '{"outTemperature":1}
{"outTemperature":7}' 7 eco_log

unit_case() {   # unit_case <name> <datc file content or ''> <ro.build.product> <want unit> <want src>
    T=$(mktemp -d); setup "$T"
    if [ -n "$2" ]; then printf '%s\n' "$2" > "$T/datc"; fi
    printf '%s\n' "$3" > "$T/product"
    run "$T" 2
    grep -q "^temp_unit=$4\$" "$T/state/status" || fail "$1: temp_unit should be $4 ($(grep temp_unit "$T/state/status" | tr '\n' ' '))"
    grep -q "^temp_unit_src=$5\$" "$T/state/status" || fail "$1: temp_unit_src should be $5"
    rm -rf "$T"; echo "  $1: ok"
}
unit_case "U1 car set to Celsius (TempUnit 1)" "  TempUnit : 0x1
  OutTempC : 0x50
  OutTempF : 0x6e" NEEV23.USA.0000.V016.010.260903 C car_setting
unit_case "U2 car set to Fahrenheit (TempUnit 2)" "  TempUnit : 0x2
  OutTempC : 0xff
  OutTempF : 0x6e" CVEV.CAN.0000.V016.010.260206 F car_setting
unit_case "U3 no TempUnit, the car fills OutTempC" "OutTempC : 0x50
OutTempF : 0xff" NEEV23.USA.0000.V016.010.260903 C climate
unit_case "U4 no TempUnit, only OutTempF valid (US car as seen)" "  OutTempC : 0xff
  OutTempF : 0x6e" NEEV.CAN.0000.V016.010.260903 F climate
unit_case "U5 no climate dump, US head unit" "" NEEV23.USA.0000.V016.010.260903 F region
unit_case "U6 no climate dump, Canadian head unit" "" NEEV.CAN.0000.V016.010.260206 C region
unit_case "U7 TempUnit 0 not trusted, falls to the region" "TempUnit : 0x0" CEEV.USA.0000.V016.010.260903 F region

# N: temperature is kept when the log line ages out between samples
t_N() {
    T=$(mktemp -d); setup "$T"
    ( sleep 3; : > "$T/logcat" ) &
    run "$T" 8; wait
    grep -q '^temp_c=12$' "$T/state/status" || fail "N: last temperature should be kept"
    rm -rf "$T"; echo "  N temperature kept between log lines: ok"
}

# W: started early in the boot (telematics not registered, Android not booted): waits, then verifies
t_W() {
    T=$(mktemp -d); setup "$T"; : > "$T/svc_down"; echo 0 > "$T/booted"
    ( sleep 3; rm -f "$T/svc_down"; sleep 2; echo 1 > "$T/booted" ) &
    run "$T" 3; wait
    grep -q 'interface_mismatch' "$T/out" && fail "W: checked the interface before the service was up"
    grep -q 'verify=known_firmware .*waited=[1-9]' "$T/out" || fail "W: should wait, then verify"
    grep -q '^state=ok' "$T/state/status" || fail "W: status not ok"
    rm -rf "$T"; echo "  W early boot: waits for telematics and boot: ok"
}

# X: the 12V collapses while parked, twice, and recovers in between (how a failing battery looked)
t_X() {
    T=$(mktemp -d); setup "$T"
    off() { echo "mWakefulness=Asleep" > "$T/disp"; }
    on()  { echo "mWakefulness=Awake" > "$T/disp"; }
    (   sleep 3; off; sleep 3; echo 00000006 > "$T/socval"; on      # 83 -> 6: first collapse
        sleep 3; echo 00000055 > "$T/socval"; sleep 2; off; sleep 3; on   # 85 -> 85: no collapse
        sleep 3; off; sleep 3; echo 00000005 > "$T/socval"; on      # 85 -> 5: second
        sleep 3; off; sleep 3; on                                   # 5 -> 5: still low, not a new one
    ) &
    run "$T" 40; wait
    [ "$(wc -l < "$T/state/dips")" -eq 2 ] || fail "X: expected 2 collapses, got $(wc -l < "$T/state/dips")"
    grep -q 'collapsed while parked to 6.0% (was 83.0%): a weak battery does this' "$T/toasts" || fail "X: first collapse warning"
    grep -q 'collapsed while parked 2 times in 30 days, now 5.0% (was 85.0%): this often comes before it fails' "$T/toasts" || fail "X: repeat warning"
    grep -q 'dropped .* pts while parked: 83.0% -> 6.0%' "$T/toasts" && fail "X: a collapse should replace the plain drop warning"
    grep -q '^dips=2$' "$T/state/status" || fail "X: status dips=2"
    rm -rf "$T"; echo "  X collapses while parked: warned, counted: ok"
}

# LW: "12V battery low" pops up once, not at every start: again only after a further
# drop of 5 points, or once the 12V was back at the warning level (#33)
t_LW() {
    T=$(mktemp -d); setup "$T"; echo 00000038 > "$T/socval"          # 56 %
    off() { echo "mWakefulness=Asleep" > "$T/disp"; }
    on()  { echo "mWakefulness=Awake" > "$T/disp"; }
    (   sleep 3; off; sleep 3; on                                     # 56 again: no pop-up
        sleep 3; off; sleep 3; echo 00000034 > "$T/socval"; on        # 52: not 5 lower yet
        sleep 3; off; sleep 3; echo 00000032 > "$T/socval"; on        # 50: 6 lower, pops up
        sleep 3; off; sleep 3; echo 00000041 > "$T/socval"; on        # 65: recovered
        sleep 3; off; sleep 3; echo 00000039 > "$T/socval"; on        # 57: low again, pops up
    ) &
    run "$T" 60; wait
    n=$(grep -c '12V battery low' "$T/toasts" 2>/dev/null)
    [ "$n" = 3 ] || fail "LW: expected 3 low pop-ups (56, 50, 57), got $n: $(tr '\n' '|' < "$T/toasts")"
    grep -q '12V battery low: 56.0%' "$T/toasts" || fail "LW: first low pop-up"
    grep -q '12V battery low: 52.0%' "$T/toasts" && fail "LW: 52 is less than 5 points below 56"
    grep -q '12V battery low: 50.0%' "$T/toasts" || fail "LW: 50 is 6 points below 56"
    grep -q '12V battery low: 57.0%' "$T/toasts" || fail "LW: after a recovery the next low pops up again"
    [ "$(grep -c 'battery low' "$T/state/warnings")" = 3 ] || fail "LW: the warning list should have the 3 shown"
    grep -q 'low again, already warned at 56.0%' "$T/out" || fail "LW: the log should say why there was no pop-up"
    rm -rf "$T"; echo "  LW low warning once until it drops further or recovers: ok"
}

# MB: with the main battery under 20 %, a 12V warning says to plug in; the outside temperature
# is rounded as in the app, and in the car's unit
t_MB() {
    for _c in "F 10F" "C -12C"; do
        T=$(mktemp -d); setup "$T"; echo 0000003b > "$T/socval"; echo 41180000 > "$T/hvval"     # 59 %, 9.5 %
        [ "${_c%% *}" = C ] && _u=0x1 || _u=0x2
        printf '  TempUnit : %s\n  OutTempC : 0x38\n' "$_u" > "$T/datc"; : > "$T/logcat"      # -12 C
        run "$T" 3
        grep -q "12V battery low: 59.0%, outside ${_c#* }. Main battery 9.5%: plug in" "$T/toasts" || fail "MB: ${_c%% *}: $(cat "$T/toasts")"
        grep -q '^warn=.*Main battery' "$T/state/status" && fail "MB: the status leaves it to the app"
        rm -rf "$T"
    done
    T=$(mktemp -d); setup "$T"; echo 0000003b > "$T/socval"; run "$T" 3                            # main battery 70.5 %
    grep -q '12V battery low: 59.0%' "$T/toasts" || fail "MB: low warning"
    grep -q 'Main battery' "$T/toasts" && fail "MB: nothing about a main battery at 70.5 %"
    rm -rf "$T"
    T=$(mktemp -d); setup "$T"; echo 41180000 > "$T/hvval"; run "$T" 3                             # 12V fine
    grep -q 'Main battery' "$T/toasts" 2>/dev/null && fail "MB: no pop-up for the main battery alone"
    rm -rf "$T"; echo "  MB low main battery with a 12V warning: says to plug in: ok"
}

# I1: with the ignition known, the head unit waking itself while parked (screen on,
# ignition off) is a "wake", not a drive; the drive starts when the car is switched on (#33)
ign_txn() {   # T: body control's ignition and the system service's start reason, resolved by name
    printf 'fw=%s\nsoc=137\nhv=74\nsoh=214\nsource=/system/framework/x.odex\next=1\nbcm_ign=17\nsys_bootmode=83\nbcm=2\n' "$KNOWN_FW" > "$T/state/txn"
    echo com.hkmc.bcm.IBCMService > "$T/bcm_iface"; echo com.hkmc.micom.ISystemService > "$T/sys_iface"
}
t_I1() {
    T=$(mktemp -d); setup "$T"; ign_txn; echo 00000000 > "$T/ign"; echo 000000ff > "$T/boot"
    ( sleep 5; echo 00000001 > "$T/ign"; echo 00000001 > "$T/boot" ) &
    run "$T" 10; wait
    grep -q ',wake,' "$T/state/log.csv" || fail "I1: the wake-up should be logged as a wake"
    [ "$(grep -c ',start,' "$T/state/log.csv")" = 1 ] || fail "I1: one drive, from when the ignition came on: $(grep -c ',start,' "$T/state/log.csv")"
    [ "$(grep -n ',wake,' "$T/state/log.csv" | cut -d: -f1)" -lt "$(grep -n ',start,' "$T/state/log.csv" | cut -d: -f1)" ] || fail "I1: the wake comes before the drive"
    grep -q 'awake with the car off (start: rtc_wakeup): 12V 83.0%, not a drive' "$T/out" || fail "I1: wake log line"
    grep -q 'session \[.*start=normal' "$T/out" || fail "I1: the drive's start reason"
    grep -q '^car_on_src=ignition$' "$T/state/status" || fail "I1: drives from the ignition"
    grep -q '^wakes=1$' "$T/state/status" || fail "I1: one wake-up counted"
    grep -q '^last_wake=[0-9]* 830 rtc_wakeup$' "$T/state/status" || fail "I1: last wake"
    rm -rf "$T"; echo "  I1 wake-up while parked isn't a drive; the ignition starts one: ok"
}
# I2: the ignition's number without its interface in the service list: not called
t_I2() {
    T=$(mktemp -d); setup "$T"; ign_txn; rm "$T/bcm_iface" "$T/sys_iface"
    run "$T" 3
    grep -q '^bcm:\|^sys:' "$T/calls" && fail "I2: called body control or the system service without their interfaces"
    grep -q ',start,' "$T/state/log.csv" || fail "I2: drives from the screen as before"
    grep -q '^car_on_src=screen$' "$T/state/status" || fail "I2: drives from the screen"
    rm -rf "$T"; echo "  I2 no interface: screen as before, no calls: ok"
}

# M1/M2: HV health from the battery controller's answers in MicomD's log (#31, Creta EV)
bms_frames() {   # bms_frames <byte 31 hex> > logcat file: the 05 block (layout a), three cell blocks, a VIN answer
    bms_frames_at "25=03 26=d0 28=0f 29=a0 31=$1"
}
bms_frames_at() {   # bms_frames_at "<pos>=<hex> ..." > logcat file: a 05 block with those bytes (others 00), the rest as above
    _d=""; i=1; while [ $i -le 44 ]; do
        b=00; for _pv in $1; do [ "${_pv%%=*}" = "$i" ] && b=${_pv#*=}; done; _d="$_d $b"; i=$((i + 1)); done
    echo "12-14 10:00:01.000 D/MicomD(  210): ReceivedData len 47 m => c : ff 40 c7 80 c0 ad 00 2f 62 01 05$_d"
    for p in 02 03 04; do
        _c=" 00 00 00"; i=1; while [ $i -le 32 ]; do
            b=af; [ "$p" = 02 ] && [ $i = 7 ] && b=ad; [ "$p" = 04 ] && [ $i = 11 ] && b=b0; _c="$_c $b"; i=$((i + 1)); done
        echo "12-14 10:00:02.000 D/MicomD(  210): ReceivedData len 38 m => c : ff 40 c7 80 c0 ad 00 26 62 01 $p$_c"
    done
    echo "12-14 10:00:03.000 D/MicomD(  210): ReceivedData len 20 m => c : ff 40 c7 80 c0 ad 00 14 62 f1 90 4b 4d 48 58 58 54 45 53 54 56 49 4e 30 30 30 30 31"
    echo "12-14 10:00:04.000 D/MicomD(  210): send_data: c => m : ff c7 40 80 40 ad 00 04 22 01 05 37"
}
t_M1() {
    T=$(mktemp -d); setup "$T"; echo 1 > "$T/state/bms_diag"; bms_frames 8d > "$T/logcat"          # 0x8d / 2 = 70.5 %, the car's hv
    run "$T" 4
    grep -q '^bms_soh10=976$' "$T/state/status" || fail "M1: SOH 97.6 from bytes 25-26"
    grep -q '^bms_check=ok$' "$T/state/status" || fail "M1: its battery level matches the car's"
    grep -q '^bms_layout=a$' "$T/state/status" || fail "M1: layout a"
    grep -q '^cell_min_mv=3460$' "$T/state/status" || fail "M1: lowest cell 3.46 V: $(grep cell_min "$T/state/status")"
    grep -q '^cell_max_mv=3520$' "$T/state/status" || fail "M1: highest cell 3.52 V"
    grep -q '^cells=96$' "$T/state/status" || fail "M1: 96 cells in three answers"
    grep -q '^[0-9]*,976,705,8000,3460,3520,96$' "$T/state/bms.csv" || fail "M1: bms.csv line: $(cat "$T/state/bms.csv" 2>/dev/null)"
    grep -q "HV health from the battery controller's diagnosis: 97.6%" "$T/out" || fail "M1: log line"
    # the VIN in the same poll, as ASCII and as hex: nowhere in our files or our log
    grep -rq 'KMHXXTESTVIN\|4b 4d 48 58\|62 f1 90\|MicomD' "$T/state" "$T/out" && fail "M1: a MicomD line or the VIN was written"
    rm -rf "$T"; echo "  M1 HV health and cells from the battery controller's answers, nothing raw kept: ok"
}
t_M2() {
    T=$(mktemp -d); setup "$T"; echo 1 > "$T/state/bms_diag"; bms_frames 64 > "$T/logcat"          # 0x64 / 2 = 50 %: not this car's 70.5 %
    run "$T" 4
    grep -q '^bms_soh10=$' "$T/state/status" || fail "M2: a block whose battery level doesn't match isn't used"
    grep -q '^bms_check=mismatch$' "$T/state/status" || fail "M2: check should say mismatch"
    [ -s "$T/state/bms.csv" ] && fail "M2: nothing logged"
    rm -rf "$T"; echo "  M2 diagnosis that doesn't match the car isn't used: ok"
}

t_M3() {   # a Creta EV's layout (#36): everything one byte further on
    T=$(mktemp -d); setup "$T"; echo 1 > "$T/state/bms_diag"; bms_frames_at "26=03 27=c8 29=0f 30=a0 32=8d" > "$T/logcat"
    run "$T" 4
    grep -q '^bms_soh10=968$' "$T/state/status" || fail "M3: SOH 96.8 from bytes 26-27: $(grep bms_ "$T/state/status")"
    grep -q '^bms_check=ok$' "$T/state/status" || fail "M3: its battery level (byte 32) matches the car's"
    grep -q '^bms_layout=b$' "$T/state/status" || fail "M3: layout b"
    grep -q '^[0-9]*,968,705,8000,' "$T/state/bms.csv" || fail "M3: bms.csv line: $(cat "$T/state/bms.csv" 2>/dev/null)"
    grep -q "HV health from the battery controller's diagnosis: 96.8% (layout b," "$T/out" || fail "M3: log line"
    rm -rf "$T"; echo "  M3 the shifted (Creta) layout is read: ok"
}
t_M4() {   # both layouts fit the car's battery level, with different health: neither is used
    T=$(mktemp -d); setup "$T"; echo 1 > "$T/state/bms_diag"; bms_frames_at "25=03 26=03 27=c0 31=8d 32=8c" > "$T/logcat"
    run "$T" 4
    grep -q '^bms_soh10=$' "$T/state/status" || fail "M4: an answer that fits both layouts isn't used"
    grep -q '^bms_check=ambiguous$' "$T/state/status" || fail "M4: check should say ambiguous: $(grep bms_check "$T/state/status")"
    [ -s "$T/state/bms.csv" ] && fail "M4: nothing logged"
    rm -rf "$T"; echo "  M4 an answer that fits both layouts with different health isn't used: ok"
}

# S: an old scale_x10 file (the setting is gone) doesn't change the reading: 1 raw = 1 %
t_S() {
    T=$(mktemp -d); setup "$T"; echo 5 > "$T/state/scale_x10"
    run "$T" 3
    grep -q '00000053,830' "$T/state/log.csv" || fail "S: 0x53 should read 83.0%, whatever scale_x10 says"
    rm -rf "$T"; echo "  S scale setting ignored: ok"
}

# Z1: the car answers 0 for the 12V and the main battery (a 2024 Niro, not an EV, and
# right after a long sleep): no reading, not "12V battery low: 0.0%", no collapse
t_Z1() {
    T=$(mktemp -d); setup "$T"; echo 00000000 > "$T/socval"; echo 00000000 > "$T/hvval"
    echo "1700000000 830" > "$T/state/last"
    run "$T" 3
    grep -q '^state=no_reading' "$T/state/status" || fail "Z1: a 0 should be no reading"
    grep -q '^hv10=$' "$T/state/status" || fail "Z1: a main battery of 0 should be no reading"
    grep -q 'no valid 12V reading, raw=00000000' "$T/out" || fail "Z1: should log the 0 as no reading"
    grep -qi 'low\|collapsed\|dropped' "$T/toasts" 2>/dev/null && fail "Z1: warned about a 0: $(cat "$T/toasts")"
    [ -s "$T/state/dips" ] && fail "Z1: counted a 0 as a collapse"
    rm -rf "$T"; echo "  Z1 a 12V and main battery of 0 are no reading: ok"
}

# Z2: a real 12V, but no main battery (0): the 12V works, the main battery stays unknown
t_Z2() {
    T=$(mktemp -d); setup "$T"; echo 00000000 > "$T/hvval"
    run "$T" 3
    grep -q '^state=ok' "$T/state/status" || fail "Z2: status not ok"
    grep -q '^pct10=830' "$T/state/status" || fail "Z2: 12V should be 83.0%"
    grep -q '^hv10=$' "$T/state/status" || fail "Z2: main battery should be unknown"
    rm -rf "$T"; echo "  Z2 no main battery: ok"
}

# Z3: a 0 left by an older version as the last reading and drive start: not used as
# the previous reading (no "dropped" or collapse, no drive logged with 0)
t_Z3() {
    T=$(mktemp -d); setup "$T"
    echo "1700000000 0" > "$T/state/last"; echo "1699990000 0" > "$T/state/sess_start"
    run "$T" 3
    grep -q '^state=ok' "$T/state/status" || fail "Z3: status not ok"
    grep -qi 'dropped\|collapsed\|did not recover' "$T/toasts" 2>/dev/null && fail "Z3: warned from an old 0: $(cat "$T/toasts")"
    grep -q ' 0 0$' "$T/state/sessions" 2>/dev/null && fail "Z3: logged a drive of 0s"
    [ -s "$T/state/dips" ] && fail "Z3: counted a collapse from an old 0"
    rm -rf "$T"; echo "  Z3 an old 0 isn't the previous reading: ok"
}

# Z4: an old Decode setting of Float (issue #28) is ignored: 0x5f is 95%, not 0
t_Z4() {
    T=$(mktemp -d); setup "$T"; echo 0000005f > "$T/socval"; echo 2 > "$T/state/decode"
    run "$T" 3
    grep -q '^pct10=950$' "$T/state/status" || fail "Z4: Float setting must be ignored (95.0%)"
    rm -rf "$T"; echo "  Z4 old Decode=Float ignored: ok"
}

# B1-B5: body control's 12V level when the sensor has none (a Creta EV answers 0 from
# getBatSoc every time; the car's own telematics then reads getBatSoc_M, then getSocStatus)
bcm_txn() {   # T: the sensor's and body control's numbers, resolved by name on this firmware
    printf 'fw=%s\nsoc=137\nhv=74\nsoh=214\nsource=/system/framework/x.odex\next=1\nbcm_soc_m=50\nbcm_soc_status=51\nbcm=1\n' "$KNOWN_FW" > "$T/state/txn"
    echo com.hkmc.bcm.IBCMService > "$T/bcm_iface"
}
t_B1() {
    T=$(mktemp -d); setup "$T"; bcm_txn; echo 00000000 > "$T/socval"; echo 0000004c > "$T/bcm_m"
    run "$T" 3
    grep -q '^state=ok' "$T/state/status" || fail "B1: should read body control's value"
    grep -q '^pct10=760$' "$T/state/status" || fail "B1: 12V should be 76.0% from body control"
    grep -q '^soc_src=bcm$' "$T/state/status" || fail "B1: source should be bcm"
    [ "$(grep -c '^137$' "$T/calls")" -le 3 ] || fail "B1: retried the empty sensor"
    rm -rf "$T"; echo "  B1 sensor 0, body control's value used: ok"
}
t_B2() {
    T=$(mktemp -d); setup "$T"; bcm_txn; echo 00000000 > "$T/socval"; echo ffffffff > "$T/bcm_m"; echo 00000048 > "$T/bcm_st"
    run "$T" 3
    grep -q '^pct10=720$' "$T/state/status" || fail "B2: 12V should be 72.0% from the body bus"
    grep -q '^soc_src=bcm_status$' "$T/state/status" || fail "B2: source should be bcm_status"
    rm -rf "$T"; echo "  B2 body control none, body bus used: ok"
}
t_B3() {
    T=$(mktemp -d); setup "$T"; bcm_txn; echo 00000050 > "$T/bcm_m"
    run "$T" 3
    grep -q '^pct10=830$' "$T/state/status" || fail "B3: the sensor's 83% comes first"
    grep -q '^soc_src=sensor$' "$T/state/status" || fail "B3: source should be sensor"
    grep -q '^bcm_soc_m=80$' "$T/state/status" || fail "B3: body control's value logged raw"
    rm -rf "$T"; echo "  B3 sensor first, body control logged: ok"
}
t_B4() {
    T=$(mktemp -d); setup "$T"; bcm_txn; rm "$T/bcm_iface"; echo 00000000 > "$T/socval"; echo 0000004c > "$T/bcm_m"
    run "$T" 3
    grep -q '^bcm:' "$T/calls" && fail "B4: called body control without its interface in service list"
    grep -q '^state=no_reading' "$T/state/status" || fail "B4: no reading"
    rm -rf "$T"; echo "  B4 body control unverified: not called"
}
t_B5() {
    T=$(mktemp -d); setup "$T"; bcm_txn; echo 00000000 > "$T/socval"; echo 00000000 > "$T/bcm_m"; echo ffffffff > "$T/bcm_st"
    run "$T" 3
    grep -q '^state=no_reading' "$T/state/status" || fail "B5: every source empty: no reading"
    grep -q '^ever12v=0$' "$T/state/status" || fail "B5: never had a 12V reading"
    [ "$(cat "$T/state/no12v")" -ge 1 ] || fail "B5: readings without a 12V level counted"
    [ "$(cat "$T/state/no12v_drives")" -ge 1 ] || fail "B5: drives without one counted"
    echo 00000053 > "$T/socval"; run "$T" 3
    grep -q '^ever12v=1$' "$T/state/status" || fail "B5: a real reading sets ever12v"
    rm -rf "$T"; echo "  B5 a car with no 12V level is counted: ok"
}

# B6: a sensor value that doesn't decode (here 0x1234) is shown as no reading, not
# covered up by body control's value
t_B6() {
    T=$(mktemp -d); setup "$T"; bcm_txn; echo 00001234 > "$T/socval"; echo 0000004c > "$T/bcm_m"
    run "$T" 3
    grep -q '^state=no_reading' "$T/state/status" || fail "B6: should be no reading"
    grep -q '^soc_src=$' "$T/state/status" || fail "B6: no source"
    grep -q '^bcm_soc_m=76$' "$T/state/status" || fail "B6: body control still logged raw"
    rm -rf "$T"; echo "  B6 sensor value that doesn't decode: not covered up: ok"
}

# O: a short stop (screen off < min_off_s) stays the same drive
t_O() {
    T=$(mktemp -d); setup "$T"
    ( sleep 4; echo "mWakefulness=Asleep" > "$T/disp"; sleep 3; echo "mWakefulness=Awake" > "$T/disp" ) &
    BWD_TEST_MIN_OFF=600 run "$T" 12; wait
    [ "$(grep -c ',start,' "$T/state/log.csv")" -eq 1 ] || fail "O: short stop should not start a new drive"
    grep -q 'short stop' "$T/out" || fail "O: should log the short stop"
    rm -rf "$T"; echo "  O short stop: same drive"
}

# Q: extra getters resolved by name are called and logged raw (columns 8-12)
t_Q() {
    T=$(mktemp -d); setup "$T"
    printf 'fw=%s\nsoc=137\nhv=74\nsoh=214\nsns_state=140\nsns_invalid=141\nsns_error=142\naux_opt=225\nchg_status=86\nsource=/system/framework/x.odex\next=1\n' "$KNOWN_FW" > "$T/state/txn"
    run "$T" 3
    grep -q '^verify=resolved_by_name$' "$T/state/status" || fail "Q: should use the resolved numbers"
    line=$(grep ',sample,' "$T/state/log.csv" | head -n 1)
    case "$line" in *,2,0,1,1,3) ;; *) fail "Q: expected the extras at the end of the line, got: $line";; esac
    for n in 140 141 142 225 86; do grep -q "^$n\$" "$T/calls" || fail "Q: txn $n not called"; done
    for f in sns_state=2 sns_invalid=0 sns_error=1 aux_opt=1; do grep -q "^$f\$" "$T/state/status" || fail "Q: $f in the status, for Diagnostics"; done
    rm -rf "$T"; echo "  Q extra getters logged: ok"
}

# Q2: the 12V converter's readings (columns 13-15), and never without the EV service's own interface
t_Q2() {
    T=$(mktemp -d); setup "$T"; echo com.hkmc.hev.IHEVService > "$T/hev_iface"
    t="fw=$KNOWN_FW\nsoc=137\nhv=74\nsoh=214\nchg_status=86\nhev_status=3\nldc_on=59\nldc_sum=73\nev_rdy=44\next=1"
    printf "$t\nsource=/system/framework/x.odex\n" > "$T/state/txn"
    run "$T" 3
    line=$(grep ',sample,' "$T/state/log.csv" | head -n 1)
    case "$line" in *,,,,,3,1,42,1) ;; *) fail "Q2: expected the converter's columns, got: $line";; esac
    for f in ldc_on=1 ldc_sum=42 ev_rdy=1; do grep -q "^$f\$" "$T/state/status" || fail "Q2: $f in the status"; done
    [ "$(grep '^hev:' "$T/calls" | sort -u | wc -l)" -eq 3 ] || fail "Q2: only these three may be asked for: $(grep '^hev:' "$T/calls" | sort -u)"
    : > "$T/calls"; echo other.Interface > "$T/hev_iface"; run "$T" 2
    grep -q '^hev:' "$T/calls" && fail "Q2: called a service with another interface"
    : > "$T/calls"; echo com.hkmc.hev.IHEVService > "$T/hev_iface"; printf "$t\nsource=manual-override\n" > "$T/state/txn"; run "$T" 2
    grep -q '^hev:' "$T/calls" && fail "Q2: an override must not call it"
    rm -rf "$T"; echo "  Q2 the 12V converter's readings: ok"
}

# R: an override never calls extra getters, even if the file lists them
t_R() {
    T=$(mktemp -d); setup "$T"
    printf 'fw=%s\nsoc=137\nhv=74\nsoh=214\nsns_state=140\nsns_error=142\nsource=manual-override\n' "$KNOWN_FW" > "$T/state/txn"
    run "$T" 3
    grep -qE '^(140|142)$' "$T/calls" && fail "R: an override must not call the extra getters"
    line=$(grep ',sample,' "$T/state/log.csv" | head -n 1)
    case "$line" in *,,,,,) ;; *) fail "R: extras should be empty, got: $line";; esac
    rm -rf "$T"; echo "  R override calls no extras: ok"
}

# P: denser sampling at the start of a drive
t_P() {
    T=$(mktemp -d); setup "$T"
    BWD_TEST_INTERVAL=600 BWD_TEST_EARLY_S=1 run "$T" 8
    n=$(grep -c ',sample,' "$T/state/log.csv")
    [ "$n" -ge 3 ] || fail "P: expected several early samples, got $n"
    rm -rf "$T"; echo "  P early sampling: $n samples"
}

# M: nothing temporary left behind in the state dir
t_M() {
    T=$(mktemp -d); setup "$T"; printf '  mOutTempC = 4\n' > "$T/datc"; run "$T" 3
    ls -a "$T/state" | grep -E '\.tmp$|^\.datc|^\.temp' && fail "M: temp files left in the state dir"
    rm -rf "$T"; echo "  M no temp files: ok"
}

# ---- HMG-API mode (battery-watchdog/): readings by name through a mocked hmgapid ----
# hm_setup <dir>: mock hmgapid answering from one file per reading ("-" = unknown)
hm_setup() {
    setup "$1"
    mkdir -p "$1/hm"
    cat > "$1/bin/hmgapid" <<EOT
#!/bin/sh
if [ "\$1" = setting-get ]; then cat "$1/settings.json" 2>/dev/null || echo '{}'; exit 0; fi
[ "\$1" = vehicle ] || exit 2
shift
for n; do v=\$(cat "$1/hm/\$n" 2>/dev/null); echo "\$n \${v:--}"; done
EOT
    chmod +x "$1/bin/hmgapid"
    echo 83 > "$1/hm/battery12v.soc"; echo 70.5 > "$1/hm/hv.soc"; echo 96 > "$1/hm/hv.health"
    echo 1 > "$1/hm/hv.ready"; echo 0 > "$1/hm/charging"; echo 12.5 > "$1/hm/outside_temp"
    : > "$1/logcat"
}
hm_run() {   # hm_run <dir> <loops>: data dir from HMG-API, no BWD_STATE
    HMGAPI_MOD=battery-watchdog HMGAPI_DATA="$1/state" HMGAPI_MOD_DIR="$1/mod" BWD_TEST_PATH="$1/bin" BWD_TEST=1 BWD_TEST_LOOPS=$2 "$SH" "$ROOT/package/svc/watchdog.sh" > "$1/out" 2>&1
}

# HA1: readings by name, no binder calls, same log format; car off/on = two drives
t_HA1() {
    T=$(mktemp -d); hm_setup "$T"; echo eng.other.20990101.000000 > "$T/fw"
    ( sleep 4; echo 0 > "$T/hm/hv.ready"; sleep 3; echo 64 > "$T/hm/battery12v.soc"; echo 1 > "$T/hm/hv.ready" ) &
    hm_run "$T" 12; wait
    grep -q '^state=ok' "$T/state/status" || fail "HA1: status not ok"
    grep -q '^verify=hmgapi$' "$T/state/status" || fail "HA1: reason should be hmgapi"
    [ ! -s "$T/calls" ] || fail "HA1: made service calls under HMG-API: $(tr '\n' ' ' < "$T/calls")"
    grep -q '^pct10=640' "$T/state/status" || fail "HA1: last reading should be 64.0%"
    grep -q '^hv10=705$' "$T/state/status" || fail "HA1: main battery should be 70.5%"
    grep -q '^temp_c=12$' "$T/state/status" || fail "HA1: outside temp should be 12 C"
    [ "$(grep -c ',start,' "$T/state/log.csv")" -eq 2 ] || fail "HA1: expected 2 drives from hv.ready"
    grep -q ',start,83,830,96,705,12,,,,,0$' "$T/state/log.csv" || fail "HA1: first row should be 83,830,96,705,12 and charging 0"
    grep -q 'PANEL_REFRESH -n com.nemesis.batterywatchdog/.PanelWidget' "$T/am" || fail "HA1: should refresh the panel page"
    rm -rf "$T"; echo "  HA1 HMG-API readings: ok"
}

# HA9: files left by another user: a readable one is taken over (content kept), an
# unreadable one is moved aside, never deleted. Needs a non-root run (CI): root can
# write anything, so nothing would be left to take over.
t_HA9() {
    if [ "$(id -u)" = 0 ]; then echo "  HA9 another user's files: skipped (running as root)"; return 0; fi
    T=$(mktemp -d); hm_setup "$T"
    echo 75 > "$T/state/warn_pct"; chmod 444 "$T/state/warn_pct"
    echo "1700000000 1 800 820" > "$T/state/sessions"; chmod 000 "$T/state/sessions"
    hm_run "$T" 2
    [ -w "$T/state/warn_pct" ] || fail "HA9: warn_pct should be this service's now"
    grep -q 'took over warn_pct' "$T/out" || fail "HA9: should log the take-over"
    [ -e "$T/state/sessions.unreadable" ] || fail "HA9: the unreadable sessions should be moved aside, not deleted"
    grep -q 'moved sessions aside' "$T/out" || fail "HA9: should log the move"
    chmod 644 "$T/state/sessions.unreadable"
    grep -q '^1700000000 1 800 820$' "$T/state/sessions.unreadable" || fail "HA9: moved file keeps its content"
    rm -rf "$T"; echo "  HA9 another user's files: taken over or moved aside: ok"
}

# HA10: HMG-API gives 0 for the 12V and the main battery: no reading, no warning
t_HA10() {
    T=$(mktemp -d); hm_setup "$T"; echo 0 > "$T/hm/battery12v.soc"; echo 0 > "$T/hm/hv.soc"
    hm_run "$T" 3
    grep -q '^state=ok' "$T/state/status" && fail "HA10: a 0 shouldn't be a reading"
    grep -q '^hv10=$' "$T/state/status" || fail "HA10: a main battery of 0 should be unknown"
    grep -qi 'low\|collapsed' "$T/toasts" 2>/dev/null && fail "HA10: warned about a 0"
    grep -q ',start,0,0,' "$T/state/log.csv" 2>/dev/null && fail "HA10: logged 0% as a reading"
    rm -rf "$T"; echo "  HA10 HMG-API 0s are no reading: ok"
}

# HA2: no 12V reading from HMG-API: "waiting" for the first minutes after a start
t_HA2() {
    # (readings can take a minute after an install), then unverified; nothing logged
    T=$(mktemp -d); hm_setup "$T"; rm "$T/hm/battery12v.soc"
    hm_run "$T" 3
    grep -q '^state=waiting' "$T/state/status" || fail "HA2: should be waiting right after a start"
    grep -q 'no 12V reading from HMG-API' "$T/out" || fail "HA2: should log HMG-API's answer"
    export BWD_WAIT_S=0; hm_run "$T" 3; unset BWD_WAIT_S
    grep -q '^state=unverified' "$T/state/status" || fail "HA2: should be unverified"
    grep -q '^verify=hmgapi_no_reading$' "$T/state/status" || fail "HA2: reason should be hmgapi_no_reading"
    [ ! -s "$T/state/log.csv" ] || fail "HA2: logged readings without a 12V value"
    rm -rf "$T"; echo "  HA2 no reading: unverified"
}

# HA3: decimals, negative temperature, unknown extras
t_HA3() {
    T=$(mktemp -d); hm_setup "$T"; echo 77.25 > "$T/hm/battery12v.soc"; echo -3.5 > "$T/hm/outside_temp"
    rm "$T/hm/hv.soc" "$T/hm/hv.health"
    hm_run "$T" 3
    grep -q '^pct10=772$' "$T/state/status" || fail "HA3: 77.25 should be 772"
    grep -q '^temp_c=-3$' "$T/state/status" || fail "HA3: -3.5 C should be -3"
    grep -q ',start,77.25,772,,,-3,,,,,0$' "$T/state/log.csv" || fail "HA3: unknown readings should be empty columns"
    rm -rf "$T"; echo "  HA3 decimals and unknowns: ok"
}

# HA8: -40 (the car's "no value yet", seen right after a wake) isn't a temperature; -39 is
t_HA8() {
    T=$(mktemp -d); hm_setup "$T"; echo -40 > "$T/hm/outside_temp"
    hm_run "$T" 3
    grep -q '^temp_c=$' "$T/state/status" || fail "HA8: -40 should be no temperature"
    echo -39.5 > "$T/hm/outside_temp"; hm_run "$T" 3
    grep -q '^temp_c=-39$' "$T/state/status" || fail "HA8: -39.5 C is a real (very cold) reading"
    rm -rf "$T"; echo "  HA8 -40 is no reading: ok"
}

# HA4: hv.ready unknown -> falls back to the screen state
t_HA4() {
    T=$(mktemp -d); hm_setup "$T"; rm "$T/hm/hv.ready"
    ( sleep 4; echo "mWakefulness=Asleep" > "$T/disp"; sleep 3; echo "mWakefulness=Awake" > "$T/disp" ) &
    hm_run "$T" 12; wait
    [ "$(grep -c ',start,' "$T/state/log.csv")" -eq 2 ] || fail "HA4: screen fallback should give 2 drives"
    rm -rf "$T"; echo "  HA4 screen fallback: ok"
}

# HA5: the sensor flags and saver option, once mod.json asks for them (not before)
t_HA5() {
    T=$(mktemp -d); hm_setup "$T"
    echo 1 > "$T/hm/battery12v.sensor_state"; echo 0 > "$T/hm/battery12v.sensor_invalid"
    echo 0 > "$T/hm/battery12v.sensor_error"; echo 2 > "$T/hm/battery12v.saver"
    mkdir -p "$T/mod"; echo '{"vehicle": {"read": ["battery12v.soc"]}}' > "$T/mod/mod.json"
    hm_run "$T" 3
    grep -q ',start,83,830,96,705,12,,,,,0$' "$T/state/log.csv" || fail "HA5: unlisted readings must not be asked for"
    rm -f "$T/state/log.csv"
    echo '{"vehicle": {"read": ["battery12v.soc", "battery12v.sensor_state", "battery12v.sensor_invalid", "battery12v.sensor_error", "battery12v.saver"]}}' > "$T/mod/mod.json"
    hm_run "$T" 3
    grep -q ',start,83,830,96,705,12,1,0,0,2,0$' "$T/state/log.csv" || fail "HA5: flags and saver should fill columns 8-11"
    rm -rf "$T"; echo "  HA5 sensor flags from HMG-API: ok"
}

# G1: the HMG-API mod is installed and on -> the native copy stays idle (no
t_G1() {
    # calls, no log rows); turned off -> it monitors again
    T=$(mktemp -d); setup "$T"; mkdir -p "$T/mods/battery-watchdog"; echo '{}' > "$T/mods/battery-watchdog/mod.json"
    export BWD_HMGAPI_MODS="$T/mods"; run "$T" 3
    grep -q '^state=other_install' "$T/state/status" || fail "G1: should be idle while the mod is on"
    grep -q '^[0-9]*,start,' "$T/state/log.csv" 2>/dev/null && fail "G1: logged a drive while the mod is on"
    grep -q 'stays idle' "$T/out" || fail "G1: should say why it's idle"
    : > "$T/mods/battery-watchdog/.disabled"
    run "$T" 4; unset BWD_HMGAPI_MODS
    grep -q '^state=ok' "$T/state/status" || fail "G1: should monitor while the mod is turned off"
    rm -rf "$T"; echo "  G1 idle while the HMG-API mod is on: ok"
}

# G2: the package's install check refuses only while the mod is installed and on
t_G2() {
    T=$(mktemp -d); mkdir -p "$T/mods/battery-watchdog"
    BWD_HMGAPI_MODS="$T/mods" "$SH" "$ROOT/package/scripts/pre.sh" > "$T/o" 2>&1 || fail "G2: no mod should install"
    echo '{}' > "$T/mods/battery-watchdog/mod.json"
    BWD_HMGAPI_MODS="$T/mods" "$SH" "$ROOT/package/scripts/pre.sh" > "$T/o" 2>&1 && fail "G2: should refuse while the mod is on"
    grep -q 'already installed as an HMG-API mod' "$T/o" || fail "G2: should say why"
    : > "$T/mods/battery-watchdog/.disabled"
    BWD_HMGAPI_MODS="$T/mods" "$SH" "$ROOT/package/scripts/pre.sh" > "$T/o" 2>&1 || fail "G2: a turned-off mod shouldn't block"
    rm -rf "$T"; echo "  G2 install check: ok"
}

# G3: the mod itself never idles for its own folder
t_G3() {
    T=$(mktemp -d); hm_setup "$T"; mkdir -p "$T/mods/battery-watchdog"; echo '{}' > "$T/mods/battery-watchdog/mod.json"
    export BWD_HMGAPI_MODS="$T/mods"; hm_run "$T" 3; unset BWD_HMGAPI_MODS
    grep -q '^state=ok' "$T/state/status" || fail "G3: the mod should monitor"
    rm -rf "$T"; echo "  G3 the mod ignores the check: ok"
}

# HA7: a refused broadcast (pop-up or panel refresh) is logged, once per kind
t_HA7() {
    T=$(mktemp -d); hm_setup "$T"; echo 1 > "$T/state/toast_start"
    printf '#!/bin/sh\necho "java.lang.SecurityException: Permission Denial: not allowed"\n' > "$T/bin/am"; chmod +x "$T/bin/am"
    hm_run "$T" 4
    [ "$(grep -c 'toast broadcast refused: java.lang.SecurityException' "$T/out")" -eq 1 ] || fail "HA7: the refused pop-up should be logged once"
    [ "$(grep -c 'panel broadcast refused' "$T/out")" -eq 1 ] || fail "HA7: the refused panel refresh should be logged once"
    grep -q '^state=ok' "$T/state/status" || fail "HA7: monitoring goes on"
    rm -rf "$T"; echo "  HA7 refused broadcasts logged: ok"
}

# HA6: settings from HMG-API's page land in the monitor's files, clamped; only changes are written
t_HA6() {
    T=$(mktemp -d); hm_setup "$T"
    echo '{"enabled":true,"warn_pct":95,"drop_pct": 12 ,"toast_start":"every","interval_s":"60"}' > "$T/settings.json"
    hm_run "$T" 3
    [ "$(cat "$T/state/warn_pct")" = 90 ] || fail "HA6: warn_pct 95 should clamp to 90"
    [ "$(cat "$T/state/drop_pct")" = 12 ] || fail "HA6: drop_pct should be 12"
    [ "$(cat "$T/state/toast_start")" = 1 ] || fail "HA6: every start should be toast_start=1"
    [ "$(cat "$T/state/interval_s")" = 60 ] || fail "HA6: interval should be 60"
    [ "$(cat "$T/state/enabled")" = 1 ] || fail "HA6: enabled should be 1"
    [ "$(grep -c 'from HMG-API' "$T/out")" -eq 5 ] || fail "HA6: should log each change once"
    echo '{"enabled":false,"warn_pct":"abc"}' > "$T/settings.json"
    hm_run "$T" 3
    [ "$(cat "$T/state/enabled")" = 0 ] || fail "HA6: turned off in HMG-API"
    [ "$(cat "$T/state/warn_pct")" = 90 ] || fail "HA6: a bad number keeps the last value"
    grep -q '^state=disabled' "$T/state/status" || fail "HA6: should be disabled"
    rm -rf "$T"; echo "  HA6 settings from HMG-API: ok"
}

# Run the cases side by side, at most $JOBS at a time (BWD_TEST_JOBS, default 12): each has
# its own temp dir, and most of their time is spent in sleeps standing in for the car's
# screen going off and on, but too many at once on a small machine (CI runs three shells
# together) makes the service miss those short gaps. Output is kept per case and printed
# in order.
JOBS=${BWD_TEST_JOBS:-12}
# O2: a second copy started on the same state (an install's restart while the first
# still runs): the newer one takes over, the older one stops, one drive is logged
t_O2() {
    T=$(mktemp -d); setup "$T"
    BWD_TEST_PATH="$T/bin" BWD_STATE="$T/state" BWD_TEST=1 BWD_TEST_LOOPS=40 "$SH" "$ROOT/package/svc/watchdog.sh" > "$T/out1" 2>&1 &
    p1=$!; sleep 3
    run "$T" 6
    i=0; while kill -0 "$p1" 2>/dev/null && [ "$i" -lt 10 ]; do sleep 1; i=$((i + 1)); done
    kill -0 "$p1" 2>/dev/null && { kill "$p1"; fail "O2: the older copy kept running"; }
    grep -q 'a newer copy of the monitor started' "$T/out1" || { cat "$T/out1"; fail "O2: the older copy should say why it stopped"; }
    grep -q 'a newer copy' "$T/out" && fail "O2: the newer copy stopped"
    rm -rf "$T"; echo "  O2 a second copy takes over, the first stops: ok"
}

# L1: the 12V falls while the car is on (READY known): warned at once, once, and it says
# ICCU; then the car charges again and the follow-up asks for a battery test, once
t_L1() {
    T=$(mktemp -d); hm_setup "$T"; echo 91 > "$T/hm/battery12v.soc"
    ( for v in 89 87 85 84 83 82 80 79; do sleep 2; echo $v > "$T/hm/battery12v.soc"; done ) &
    BWD_LIVE_S=3 BWD_TEST_INTERVAL=1 hm_run "$T" 26; wait
    [ "$(grep -c "isn't being charged" "$T/toasts")" -eq 1 ] || fail "L1: expected one warning: $(cat "$T/toasts" 2>/dev/null)"
    grep -q "12V isn't being charged: 91.0% -> 8[23].0% in 1 min. Park somewhere safe and have the ICCU checked$" "$T/toasts" || fail "L1: wrong text: $(cat "$T/toasts")"
    grep -q "^warn=12V isn't being charged" "$T/state/status" || fail "L1: the app should show it"
    read -r a b c d < "$T/state/rundown"; [ "$b $c $d" = "790 0 0" ] || fail "L1: rundown should keep the lowest level: $b $c $d"
    # ten days later, charging again
    n=$(date +%s); echo "$((n - 864000)) 700 0 0" > "$T/state/rundown"; echo "$((n - 90000)) 930" > "$T/state/last"; echo "$((n - 91000)) 930" > "$T/state/sess_start"
    echo 93 > "$T/hm/battery12v.soc"; : > "$T/toasts"; hm_run "$T" 3
    grep -q "12V stopped charging 10 days ago (fell to 70.0%). That can damage the battery: have it tested, even if it reads fine now$" "$T/toasts" || fail "L1: expected the follow-up: $(cat "$T/toasts")"
    : > "$T/toasts"; hm_run "$T" 3; [ -s "$T/toasts" ] && fail "L1: the follow-up again right away: $(cat "$T/toasts")"
    echo "$((n - 2000000)) 700 $((n - 1300000)) 1" > "$T/state/rundown"; hm_run "$T" 3
    grep -q "stopped charging 23 days ago" "$T/toasts" || fail "L1: expected it once more after two weeks"
    : > "$T/toasts"; echo "$((n - 864000)) 700 0 0" > "$T/state/rundown"; echo "$((n - 100))" > "$T/state/replaced"; hm_run "$T" 3
    [ -s "$T/toasts" ] && fail "L1: a replaced battery needs no follow-up: $(cat "$T/toasts")"
    [ -e "$T/state/rundown" ] && fail "L1: rundown should be gone after a replacement"
    rm -rf "$T"; echo "  L1 not charging while on, and the follow-up: ok"
}

# L2: no pop-up in the whole monitor: the sensor jumping once; the same fall as in L1 when
# the car isn't READY (accessory mode), and when it doesn't say
t_L2() {
    T=$(mktemp -d); hm_setup "$T"; echo 91 > "$T/hm/battery12v.soc"
    ( sleep 3; echo 81 > "$T/hm/battery12v.soc"; for v in 80 79 78 77; do sleep 2; echo $v > "$T/hm/battery12v.soc"; done ) &
    BWD_LIVE_S=3 BWD_TEST_INTERVAL=1 hm_run "$T" 16; wait
    grep -q "being charged" "$T/toasts" 2>/dev/null && fail "L2: warned about one jump: $(cat "$T/toasts")"
    grep -q 'jumped 91.0% -> 81.0%' "$T/out" || fail "L2: should log the jump"
    rm -rf "$T"
    for rdy in 0 -; do
        T=$(mktemp -d); hm_setup "$T"; echo $rdy > "$T/hm/hv.ready"; echo 91 > "$T/hm/battery12v.soc"
        ( for v in 89 87 85 83 81 79; do sleep 2; echo $v > "$T/hm/battery12v.soc"; done ) &
        BWD_LIVE_S=3 BWD_TEST_INTERVAL=1 hm_run "$T" 18; wait
        grep -q "being charged" "$T/toasts" 2>/dev/null && fail "L2: warned with READY '$rdy': $(cat "$T/toasts")"
        rm -rf "$T"
    done
    echo "  L2 no pop-up for a jump, or without READY: ok"
}

# L3: the trigger by itself, on readings minute by minute: <s>:<12V %>[:<READY>[:<converter
# total>[:<source>]]]; "off" is the display going off. First the log of the car this comes
# from (2023, ICCU failed 2026-11-23), then everything that must stay quiet
live() {   # hmgapi(1/"") readings... -> the pop-ups, each with its time
    _h=$1; shift
    cat > "$T/r.sh" <<EOT
STATE=$T; LIVE_DROP=8; LIVE_MIN=30; INTERVAL=300; HMGAPI=$_h; HM_READY=""; X_RDY=""; X_LDC_SUM=""; WARN_TEXT=""
fmt10() { echo "\$((\$1 / 10)).\$((\$1 % 10))"; }
put() { _f=\$1; shift; echo "\$*" > "\$_f"; }
log() { echo "\$1" >> "$T/live.log"; }; toast() { echo "\$N \$1"; }; now() { echo "\$N"; }
. "$T/f.sh"
for x in $*; do
    [ "\$x" = off ] && { live_clear; continue; }
    IFS=:; set -- \$x; unset IFS
    N=\$((1000000 + \$1)); S_PCT10=\$((\$2 * 10)); HM_READY=\${3-1}; X_RDY=\${3-1}; X_LDC_SUM=\$4; S_SRC=\${5:-sensor}
    live_check
done
EOT
    : > "$T/live.log"; "$SH" "$T/r.sh" 2>&1
}
t_L3() {
    T=$(mktemp -d)
    sed -n '/^LIVE_REST=/,/^# The follow-up/p' "$ROOT/package/svc/watchdog.sh" > "$T/f.sh"
    r="0:91 65:89 132:89 197:89 261:87 327:85 394:84 461:83 528:82 594:81 661:79 728:78 794:77 858:77 1163:75 1714:72 1776:71 1845:70"
    o=$(live 1 $r)
    [ "$o" = "1000528 12V isn't being charged: 91.0% -> 82.0% in 8 min. Park somewhere safe and have the ICCU checked" ] || fail "L3: the failed ICCU: $o"
    # the same with the converter's total standing still, or up one step as it stopped
    f=""; for x in $r; do f="$f $x:1:40"; done
    live "" $f | grep -q "^1000528 " || fail "L3: a converter that stopped: $(live "" $f)"
    f=""; n=40; for x in $r; do f="$f $x:1:$n"; n=41; done
    live "" $f | grep -q "^1000[56]" || fail "L3: a converter that stopped just after: $(live "" $f)"
    quiet() { _w=$1; shift; o=$(live "$@"); [ -z "$o" ] || fail "L3: $_w: $o"; }
    # the converter still giving energy, at the lowest rate healthy cars showed (3 steps in 8 minutes)
    f=""; for x in $r; do f="$f $x:1:$((40 + ${x%%:*} / 160))"; done
    quiet "the converter is working" "" $f; grep -q "converter gave" "$T/live.log" || fail "L3: it should be logged"
    # not READY, or not known, in either version
    f=""; g=""; for x in $r; do f="$f $x:0"; g="$g $x:-"; done
    quiet "accessory mode" 1 $f; quiet "READY unknown" 1 $g; quiet "accessory mode, NEMESIS" "" $f; quiet "READY unknown, NEMESIS" "" $g
    # it fell in accessory mode, then the car goes READY and drives off
    quiet "fell before READY" 1 0:91:0 60:88:0 120:85:0 180:82:0 240:81 300:81 600:81 900:82
    # sensor corrections seen on healthy cars (81 to 74, 100 to 83, 97 to 83), then creeping down
    quiet "7 in a step" 1 0:81 60:81 120:74 180:74 480:73 540:73 600:72 660:72
    quiet "17 in a step" 1 0:100 60:100 120:83 180:83 480:82 780:81
    quiet "14 in a step" 1 0:97 60:97 120:83 180:82 480:81 780:80
    # a wrong reading or two, another source's scale, a short stop, a long gap, too quick
    quiet "one wrong reading" 1 0:91 60:91 360:90 420:70 480:91 540:90
    quiet "another source" "" 0:91:1::sensor 300:89:1::sensor 360:85:1::bcm 420:82:1::bcm 480:80:1::bcm 540:80:1::bcm
    quiet "a short stop" 1 0:91 60:90 120:88 off 600:84 660:83 720:82 780:82
    quiet "a long gap" 1 0:91 60:89 120:87 900:83 960:82 1020:81
    quiet "within five minutes" 1 0:91 30:88 60:86 90:84 120:82 150:82
    quiet "slowly over an hour" 1 $(i=0; while [ $i -le 12 ]; do echo $((i * 300)):$((91 - i)); i=$((i + 1)); done)
    # further down: again only 15 points on
    o=$(live 1 $r 1910:68 1970:67 2030:65 2090:64 2150:63 2210:62 2270:61); [ "$(echo "$o" | wc -l)" -eq 2 ] || fail "L3: once more, 15 points further down: $o"
    rm -rf "$T"; echo "  L3 the trigger: the failed ICCU's own readings after 9 minutes, and nothing else: ok"
}

# K1: HMG-API gives everything but the 12V after a battery swap: relearning, not "paused",
# kept over a restart; when it's back nothing is compared with the old battery
t_K1() {
    T=$(mktemp -d); hm_setup "$T"; n=$(date +%s)
    echo "$((n - 9000)) 20 820 830" > "$T/state/sessions"; echo "$((n - 7000)) 830" > "$T/state/last"; echo "$((n - 8000)) 820" > "$T/state/sess_start"
    rm "$T/hm/battery12v.soc"
    BWD_WAIT_S=0; BWD_GONE_S=3; export BWD_WAIT_S BWD_GONE_S
    hm_run "$T" 2; grep -q '^state=waiting' "$T/state/status" || fail "K1: should wait at first"
    hm_run "$T" 8; grep -q '^state=relearning' "$T/state/status" || fail "K1: should be relearning"
    grep -q '^gone_since=[1-9]' "$T/state/status" || fail "K1: should say since when"
    hm_run "$T" 2; grep -q '^state=relearning' "$T/state/status" || fail "K1: still relearning after a restart"
    echo 60 > "$T/hm/battery12v.soc"; hm_run "$T" 4; unset BWD_WAIT_S BWD_GONE_S
    grep -q '^state=ok' "$T/state/status" || fail "K1: should read again"
    [ -e "$T/state/gone" ] && fail "K1: gone should be cleared"
    grep -q 'while parked' "$T/toasts" 2>/dev/null && fail "K1: compared the new battery with the old: $(cat "$T/toasts")"
    grep -q '^parked_drop10=$' "$T/state/status" || fail "K1: no parked change across the gap"
    rm -rf "$T"; echo "  K1 the sensor relearning after a swap (HMG-API): ok"
}

# K2: the same in the NEMESIS version, where the readings go on without a 12V level; a
# short miss isn't relearning; a car that never had a level never is
t_K2() {
    T=$(mktemp -d); setup "$T"; echo 1 > "$T/state/ever12v"; echo 000000ff > "$T/socval"
    export BWD_GONE_S=3 BWD_TEST_INTERVAL=1
    run "$T" 1; grep -q '^state=no_reading' "$T/state/status" || fail "K2: a short miss is no reading"
    run "$T" 3; grep -q '^state=relearning' "$T/state/status" || fail "K2: should be relearning"
    echo 00000050 > "$T/socval"; run "$T" 3; grep -q '^state=ok' "$T/state/status" || fail "K2: should read again"
    rm -rf "$T/state/ever12v" "$T/state/sessions" "$T/state/relearned"; echo ffffffff > "$T/socval"
    run "$T" 3; unset BWD_GONE_S BWD_TEST_INTERVAL
    grep -q '^state=relearning' "$T/state/status" && fail "K2: a car that never had a level isn't relearning"
    rm -rf "$T"; echo "  K2 relearning (NEMESIS): ok"
}

# K3: a drive that starts without a level is compared once the level comes, from there
t_K3() {
    T=$(mktemp -d); setup "$T"; n=$(date +%s); echo 1 > "$T/state/ever12v"; echo 00000000 > "$T/socval"
    echo "$((n - 30000)) 830" > "$T/state/sess_start"; echo "$((n - 28000)) 850" > "$T/state/last"
    ( sleep 14; echo 00000053 > "$T/socval" ) &
    BWD_TEST_INTERVAL=1 run "$T" 12; wait
    grep -q '^parked_drop10=20$' "$T/state/status" || fail "K3: should compare with the last drive once there's a level"
    grep -q 'did not recover' "$T/toasts" 2>/dev/null && fail "K3: mixed two drives: $(cat "$T/toasts")"
    rm -rf "$T"; echo "  K3 a level that comes late: ok"
}

# K4: the owner said the 12V was replaced: no comparison, and old collapses don't count
t_K4() {
    T=$(mktemp -d); setup "$T"; n=$(date +%s)
    echo "$((n - 9000)) 950" > "$T/state/sess_start"; echo "$((n - 8000)) 950" > "$T/state/last"
    echo "$((n - 90000)) 800 100" > "$T/state/dips"; echo "$((n - 1000))" > "$T/state/replaced"; echo 00000040 > "$T/socval"
    run "$T" 3
    grep -q '^dips=0$' "$T/state/status" || fail "K4: the old battery's collapse shouldn't count"
    [ -s "$T/toasts" ] && fail "K4: compared with the old battery: $(cat "$T/toasts")"
    rm -rf "$T"; echo "  K4 a replaced 12V starts fresh: ok"
}

CASES="A A2 B C D E F N O O2 Q Q2 R P M HA1 HA2 HA3 HA4 HA5 G1 G2 G3 HA6 HA7 HA8 W X LW MB S HA9 Z1 Z2 Z3 HA10 Z4 B1 B2 B3 B4 B5 B6 I1 I2 M1 M2 M3 M4 L1 L2 L3 K1 K2 K3 K4"
OUT=$(mktemp -d)
FAILED=""
set -- $CASES
while [ $# -gt 0 ]; do
    batch=""; n=0
    while [ $# -gt 0 ] && [ $n -lt "$JOBS" ]; do
        c=$1; shift; n=$((n + 1)); batch="$batch $c"
        ( "t_$c" ) > "$OUT/$c" 2>&1 &
        echo $! > "$OUT/$c.pid"
    done
    for c in $batch; do
        wait "$(cat "$OUT/$c.pid")" || FAILED="$FAILED $c"
        cat "$OUT/$c"
    done
done
rm -rf "$OUT"
[ -z "$FAILED" ] || { echo "FAILED ($SH):$FAILED"; exit 1; }
echo "PASS ($SH)"
