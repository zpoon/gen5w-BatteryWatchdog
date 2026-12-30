#!/system/bin/sh
# battery.watchdog - 12V battery monitor for Gen5W (Hyundai/Kia) head units.
#
# READ-ONLY: only calls getters on the telematics hscan service.
#   12V SOC:  service call tm_hscan_service 137   (0x89 getBatSoc, int %, probe-confirmed)
#   HV SOH:   service call tm_hscan_service 214   (0xd6 getXEV_Bms_GDS_SOH, raw byte)
#   12V SOC when the sensor has none: service call com.hkmc.micom.bcm <n>, body control's
#             getBatSoc_M, then getSocStatus (numbers looked up by name, as the car's own
#             telematics does for its 12V level; a Creta EV answers 0 from getBatSoc)
#   Car on:   service call com.hkmc.micom.bcm <n>, getIGNStatus (ignition 1 on, a boolean):
#             a drive is the car switched on, not the screen being on (the head unit wakes
#             itself every ~30 min for ~2 h after the car is parked, screen and all)
#   Why the head unit started: service call com.hkmc.micom.system <n>, getMicomBootMode
#   HV SOH when the car's getter has none: the battery controller's answer to the
#             car's own 5-minute diagnosis (UDS 22 01 05), read from MicomD's log by
#             bms_watch below; nothing is sent to the car
#
# Runs as a NEMESIS mode=restart service (started on install and at boot, kept
# alive). Gen5W usually does NOT reboot between drives (QuickBoot / suspend),
# so a "drive" (session) starts when the display wakes up, or when the wall
# clock jumps forward because the unit was suspended. At each session start it
# compares the reading with the end of the previous session and warns via the
# factory toast. While the display is on it samples every interval_s.
#
# stdout is captured by NEMESIS:  nemesis log service battery.watchdog/watch
# Config: one-value files in $STATE (written by the app / post.sh).
#
# Under HMG-API (the mod in battery-watchdog/: $HMGAPI_MOD set, hmgapid present) the
# same script reads the car through HMG-API's named readings instead
# (`hmgapid vehicle battery12v.soc hv.soc ...`): no transaction numbers, no
# firmware list, no temperature hunting, and "car on" (hv.ready) marks drives.
# State lives in $HMGAPI_DATA; output goes to HMG-API's service log.
export PATH=/data/nemesis/bin:/sbin:/vendor/bin:/system/sbin:/system/bin:/system/xbin:$PATH
export LD_LIBRARY_PATH=/vendor/lib:/system/lib
[ -n "$BWD_TEST_PATH" ] && PATH=$BWD_TEST_PATH:$PATH   # desktop tests only (mock service/am/dumpsys)

VERSION=0.5.0   # stamped at build time by tools/make_package.sh (see VERSION)
TAG=battery.watchdog
HMGAPI=""
[ -n "$HMGAPI_MOD" ] && command -v hmgapid >/dev/null 2>&1 && HMGAPI=1
if [ -n "$HMGAPI" ]; then STATE=${BWD_STATE:-${HMGAPI_DATA:-/data/hmgapi/data/$HMGAPI_MOD}}
else STATE=${BWD_STATE:-/data/nemesis/state/$TAG}; fi
SVC=tm_hscan_service
BCM_SVC=com.hkmc.micom.bcm
BCM_IFACE=com.hkmc.bcm.IBCMService
TX_BCM_M=""; TX_BCM_ST=""; S_SRC=""; X_BCM_M=""; X_BCM_ST=""
TX_BCM_IGN=""
SYS_SVC=com.hkmc.micom.system
SYS_IFACE=com.hkmc.micom.ISystemService
TX_BOOT=""; BOOT_MODE=""
# The EV service: getHEVStatus(number), for the 12V converter (part of the ICCU) and READY
HEV_SVC=com.hkmc.micom.hev
HEV_IFACE=com.hkmc.hev.IHEVService
TX_HEV=""; N_LDC_ON=""; N_LDC_SUM=""; N_RDY=""; X_LDC_ON=""; X_LDC_SUM=""; X_RDY=""
# Transaction numbers are NOT hard-wired: see verify() below.
TX_SOC=""; TX_SOH=""; TX_HVSOC=""
mkdir -p "$STATE" 2>/dev/null
LOG=$STATE/log.csv

# The NEMESIS package and the HMG-API mod share the app, so only one may run.
# The native copy steps aside while the mod is installed and turned on, and
# picks up again if the mod is removed or turned off (its own install refuses
# while the mod is on: scripts/pre.sh).
MOD_ID=battery-watchdog
HM_MODS=${BWD_HMGAPI_MODS:-/data/hmgapi/mods}
mod_active() { [ -z "$HMGAPI" ] && [ -f "$HM_MODS/$MOD_ID/mod.json" ] && [ ! -f "$HM_MODS/$MOD_ID/.disabled" ]; }
IDLE=0

log() { echo "watchdog: $(date 2>/dev/null) $*"; }

cfg() { _f="$STATE/$1"; _d="$2"; if [ -r "$_f" ]; then read -r _v < "$_f" 2>/dev/null; case "$_v" in ''|*[!0-9-]*) echo "$_d";; *) echo "$_v";; esac; else echo "$_d"; fi; }

# the same into a variable, without starting a process: every setting is read again every 15 s, for as long as the head unit is on
cfg_to() {   # cfg_to VARIABLE name default
    _v=""; [ -r "$STATE/$2" ] && read -r _v < "$STATE/$2" 2>/dev/null
    case "$_v" in ''|*[!0-9-]*) _v=$3;; esac
    eval "$1=\$_v"
}

# Under HMG-API the state folder is the service's own (HMG-API hands it to the
# app's user at every start), but files left inside by another user, e.g. from
# an install when the app had a different user id, can't be written: "can't
# create .../status: Permission denied" and the app never sees a reading. The
# folder is ours, so such files can be replaced: copied when readable, else
# removed.
take_over_state() {
    # Files another user left here (an earlier install that ran as root or as another
    # app user). One this service can read is copied into a file of its own; one it
    # can't is renamed aside (<name>.unreadable), never deleted: it may be the only copy
    # of the history. Plain mv: the head unit's toolbox mv takes no options, so the old
    # "mv -f" failed there and the files were deleted instead.
    for _f in "$STATE"/*; do
        [ -f "$_f" ] || continue
        case "$_f" in *.unreadable) continue ;; esac
        [ -w "$_f" ] && continue
        if [ -r "$_f" ] && cat "$_f" > "$_f.new" 2>/dev/null && mv "$_f.new" "$_f" 2>/dev/null; then
            log "took over ${_f##*/} (it belonged to another user)"
        else
            rm -f "$_f.new" 2>/dev/null
            if mv "$_f" "$_f.unreadable" 2>/dev/null; then log "moved ${_f##*/} aside to ${_f##*/}.unreadable: another user's file this service can't read"
            else log "can't write or replace ${_f##*/} in $STATE"; fi
        fi
    done
}

# Broadcasts go to user 0: without --user, am sends to all users, which Android
# refuses from an ordinary app ("requires INTERACT_ACROSS_USERS_FULL"). Under
# NEMESIS the monitor is root and that passed; under HMG-API it's the app's user,
# so the pop-ups and the panel refresh were refused without a word. Now the
# first refusal of each kind is logged.
AM_ERR_LOGGED=""
bcast() {   # what args...
    _w=$1; shift
    _o=$(am broadcast --user 0 "$@" 2>&1)
    case "$_o" in *Exception*|*rror*|*enial*)
        case " $AM_ERR_LOGGED " in *" $_w "*) ;; *) AM_ERR_LOGGED="$AM_ERR_LOGGED $_w"; log "$_w broadcast refused: ${_o%%"$NL"*}";; esac;;
    esac
    return 0
}
toast() {
    # one line each (no backslash continuations): HMG-API's install-time script check reads line by line
    bcast toast -a com.hkmc.intent.action.TOAST -e com.hkmc.intent.extra.TOAST_MESSAGE "$1" --ez com.hkmc.intent.extra.TOAST_POPUPSHOWING true
}

# HMG-API: the split-screen panel page (PanelWidget) redraws from the status file
panel_refresh() {
    [ -n "$HMGAPI" ] || return 0
    bcast panel -a com.nemesis.batterywatchdog.PANEL_REFRESH -n com.nemesis.batterywatchdog/.PanelWidget
}

# wall-clock seconds (keeps counting through suspend). If this date can't do
# +%s, fall back to whole seconds of uptime (no suspend-gap detection then).
uptime_s() { _u=0; [ -r /proc/uptime ] && read -r _u _x < /proc/uptime; echo "${_u%%.*}"; }
CLOCK_OK=0
case "$(date +%s 2>/dev/null)" in ''|*[!0-9]*) ;; *) CLOCK_OK=1;; esac
now() { if [ "$CLOCK_OK" = 1 ]; then date +%s; else uptime_s; fi; }

# fmt10 475 -> 47.5
fmt10() { _n=$1; _s=""; [ "$_n" -lt 0 ] && { _s="-"; _n=$((0 - _n)); }; echo "$_s$((_n / 10)).$((_n % 10))"; }

# hex string -> decimal without relying on 0x/16# arithmetic support.
# Values >= 0x80000000 wrap negative in 32-bit shells; callers treat <0 as invalid.
hex2dec() {
    _h=$1; _r=0
    while [ -n "$_h" ]; do
        _c=${_h%"${_h#?}"}; _h=${_h#?}
        case "$_c" in
            [0-9]) _d=$_c;; [aA]) _d=10;; [bB]) _d=11;; [cC]) _d=12;; [dD]) _d=13;; [eE]) _d=14;; [fF]) _d=15;;
            *) echo -1; return;;
        esac
        _r=$(( _r * 16 + _d ))
    done
    echo "$_r"
}

# atomic-enough write without mv -f (toolbox mv on KitKat takes no options)
# one small write, straight to the file (no temp copy: fewer flash writes; readers
# just retry on their next refresh if they ever catch a half-written file)
put() { _f=$1; shift; echo "$*" > "$_f" 2>/dev/null; }

# Command output is split into lines in memory with a newline IFS (and globbing
# off), instead of going through a temp file or a here-document, which mksh
# also backs with a temp file. Keeps the per-sample writes down.
NL='
'
lines_on() { _oifs=$IFS; IFS=$NL; set -f; }
lines_off() { IFS=$_oifs; set +f; }

# ---- display state (from hkmc-factory82's detector) --------------------------
DUMPSYS=/system/bin/dumpsys
[ -n "$BWD_TEST_PATH" ] && DUMPSYS=dumpsys
display_state() {
    if [ -n "$HMGAPI" ]; then
        # car on (READY) is what charges the 12V; fall back to the screen if unknown
        case "$(hm_one hv.ready)" in 1) echo on; return ;; 0) echo off; return ;; esac
    fi
    # the ignition, where body control reports it: what makes a drive, as READY does under
    # HMG-API. The screen alone also comes on when the head unit wakes itself while parked.
    if [ -n "$TX_BCM_IGN" ]; then
        case "$(xread "$TX_BCM_IGN" "$BCM_SVC")" in 1) echo on; return ;; 0) echo off; return ;; esac
    fi
    screen_state
}

# the screen alone (dumpsys power): on, off or unknown
screen_state() {
    _p=$($DUMPSYS power 2>/dev/null)
    case "$_p" in
        *'mDisplayPowerRequest=policy=OFF'*|*'mDisplayPowerRequest=policy=0'*) echo off; return ;;
        *'mDisplayPowerRequest=policy=BRIGHT'*|*'mDisplayPowerRequest=policy=DIM'*) echo on; return ;;
        *'mScreenOn=false'*|*'mInteractive=false'*|*'mWakefulness=Asleep'*|*'mWakefulness=Dozing'*) echo off; return ;;
        *'mScreenOn=true'*|*'mInteractive=true'*|*'mWakefulness=Awake'*) echo on; return ;;
    esac
    echo unknown
}

# ---- HV battery health from the battery controller's own diagnosis -----------
# On some cars getXEV_Bms_GDS_SOH stays 0 (a Creta EV; a 2022 EV6, #31). The car's own
# diagnosis service (hscand) asks the battery controller for its status block (UDS
# 22 01 05) and the cell voltages (22 01 02/03/04) about every 5 minutes, through the
# MICOM, and MicomD logs the answers:
#   ... m => c : ff 40 c7 80 c0 ad 00 2f 62 01 05 ff fb 74 0f ...
# Counting from the byte after "62 01 05" (1 = the first), two layouts are read:
#   a: bytes 25-26 big-endian SOH x10 (the Kona/Ioniq "2105" layout), byte 31 / 2 the dash's
#      battery level, bytes 28-29 the energy left in 2 Wh steps;
#   b: the same one byte further on (26-27, 32, 29-30): a Creta EV's answers (#36: 39 of 39
#      real answers over four days fit b and none fit a; its SOH matched a service report).
#      Its energy bytes are taken to shift with the rest: TO CHECK.
# Each layout's battery level is checked against the car's (below); the one that matches is
# used, and an answer where both match with different SOH is skipped.
# In 22 01 02/03/04 the cells start at byte 4, one byte each in 0.02 V steps (32 per
# answer). Credit to go-micomd's EV6 notes for the MICOM diagnosis relay.
# Read-only: nothing is sent to the car. bms_watch only reads MicomD's log, and keeps
# numbers only: the same poll also reads the VIN (62 f1 90), so no MicomD line is ever
# written anywhere, not to our log, the state files or the export. The main loop takes a
# value only if its battery level matches the car's own reading (hv10) within 2 points,
# which also catches a car whose answer has another layout.
BMS_SEEN=$STATE/bms_seen      # bms_watch -> main loop: "<time> <soh10> <dsoc10> <energy_wh>" for layout a, then b ("-" where not valid)
BMS_CELLS=$STATE/bms_cells    # "<time> <lowest mV> <highest mV> <cells>"
BMS_SOH10=""; BMS_T=0; BMS_CHECK=""; BMS_SEEN_T=0; BMS_LOGGED_T=0; BMS_ROW=""; BMS_LAYOUT=""
CELL_MIN=""; CELL_MAX=""; CELL_N=""

# bms_byte <n> <bytes...>: the n-th byte (1 = first) as a number, or nothing
bms_byte() {
    _n=$1; shift
    [ "$_n" -le $# ] || return 0
    eval "_x=\${$_n}"
    case "$_x" in [0-9a-fA-F][0-9a-fA-F]) hex2dec "$_x";; esac
}

bms_line() {   # one MicomD line: numbers to $BMS_SEEN / $BMS_CELLS, the line itself to nowhere
    case "$1" in *'m => c'*' 62 01 0'[2345]' '*) ;; *) return 0;; esac
    _l=${1#*'m => c'}
    set -f; set -- $_l; set +f
    while [ $# -ge 3 ]; do
        if [ "$1" = 62 ] && [ "$2" = 01 ]; then case "$3" in 0[2-5]) break;; esac; fi
        shift
    done
    [ $# -ge 3 ] || return 0
    _pid=$3; shift 3
    if [ "$_pid" = 05 ]; then
        _out=""; _any=""
        for _o in 0 1; do   # layout a, then b (one byte further on)
            _a=$(bms_byte $((25 + _o)) "$@"); _b=$(bms_byte $((26 + _o)) "$@"); _d=$(bms_byte $((31 + _o)) "$@")
            _e1=$(bms_byte $((28 + _o)) "$@"); _e2=$(bms_byte $((29 + _o)) "$@")
            _soh=-; _dsoc=-; _e=-
            if [ -n "$_a" ] && [ -n "$_b" ] && [ -n "$_d" ]; then
                _s=$(( _a * 256 + _b )); _p=$(( _d * 5 ))
                if [ "$_s" -ge 500 ] && [ "$_s" -le 1000 ] && [ "$_p" -le 1000 ]; then
                    _soh=$_s; _dsoc=$_p; _any=1
                    [ -n "$_e1" ] && [ -n "$_e2" ] && _e=$(( (_e1 * 256 + _e2) * 2 ))
                fi
            fi
            _out="$_out $_soh $_dsoc $_e"
        done
        [ -n "$_any" ] && put "$BMS_SEEN" "$(now)$_out"
        return 0
    fi
    # cells: bytes 4-35, 0.02 V each; 125-215 (2.5-4.3 V) counts as a cell
    _i=0; _lo=""; _hi=""; _c=0
    for _x in "$@"; do
        _i=$((_i + 1)); [ "$_i" -ge 4 ] || continue; [ "$_i" -le 35 ] || break
        case "$_x" in [0-9a-fA-F][0-9a-fA-F]) ;; *) continue;; esac
        _v=$(hex2dec "$_x")
        [ "$_v" -ge 125 ] && [ "$_v" -le 215 ] || continue
        _c=$((_c + 1))
        { [ -z "$_lo" ] || [ "$_v" -lt "$_lo" ]; } && _lo=$_v
        { [ -z "$_hi" ] || [ "$_v" -gt "$_hi" ]; } && _hi=$_v
    done
    [ "$_c" -gt 0 ] || return 0
    # one answer per block; the three of a poll are combined when the last one comes
    eval "_CB$_pid=\"$(now) $_lo $_hi $_c\""
    _t=$(now); _min=""; _max=""; _n=0; _all=1
    for _p in 02 03 04; do
        eval "_r=\$_CB$_p"
        set -- $_r
        if [ $# -lt 4 ] || [ $((_t - $1)) -gt 180 ]; then _all=""; break; fi
        { [ -z "$_min" ] || [ "$2" -lt "$_min" ]; } && _min=$2
        { [ -z "$_max" ] || [ "$3" -gt "$_max" ]; } && _max=$3
        _n=$((_n + $4))
    done
    [ -n "$_all" ] && put "$BMS_CELLS" "$_t $((_min * 20)) $((_max * 20)) $_n"
    return 0
}

# Runs in the background for the life of the service. A newer service start takes over
# (bms.owner), and the old reader stops at its next line; its logcat then ends too.
bms_watch() {
    _me=$1; _seen=0
    logcat -v time -s MicomD:D 2>/dev/null | while IFS= read -r _line; do
        # MicomD logs a lot, and only a few lines every 5 minutes are ours: no process for the others, and the
        # owner is looked at with ours and with every 200th
        _seen=$((_seen + 1))
        case "$_line" in *'m => c'*' 62 01 0'[2345]' '*) ;; *) [ $((_seen % 200)) = 0 ] || continue;; esac
        _own=""; [ -r "$STATE/bms.owner" ] && read -r _own < "$STATE/bms.owner" 2>/dev/null
        [ "$_own" = "$_me" ] || break
        bms_line "$_line"
    done
}
bms_start() {
    [ "$(cfg bms_diag 1)" = 1 ] || return 0
    _me="$$ $(uptime_s)"
    put "$STATE/bms.owner" "$_me"
    bms_watch "$_me" > /dev/null 2>&1 &
}

# main loop: take what bms_watch saw, if its battery level matches the car's (hv10)
# bms_fits <dsoc10>: a layout's battery level within 2 points of the car's (hv10)
bms_fits() {
    case "$1" in ''|-) return 1;; esac
    [ -n "$HV10" ] && [ $(($1 - HV10)) -le 20 ] && [ $((HV10 - $1)) -le 20 ]
}

bms_take() {
    if [ -r "$BMS_SEEN" ]; then
        read -r _t _sa _da _ea _sb _db _eb < "$BMS_SEEN" 2>/dev/null
        if [ -n "$_t" ] && [ "$_t" != "$BMS_SEEN_T" ] && [ -n "$HV10" ]; then
            BMS_SEEN_T=$_t
            _lay=""
            if bms_fits "$_da"; then _lay=a; fi
            if bms_fits "$_db"; then
                if [ -z "$_lay" ]; then _lay=b
                elif [ "$_sa" != "$_sb" ]; then _lay=both; fi   # both fit and disagree: can't tell
            fi
            case "$_lay" in
                a|b)
                    if [ "$_lay" = a ]; then _soh=$_sa; _dsoc=$_da; _e=$_ea; else _soh=$_sb; _dsoc=$_db; _e=$_eb; fi
                    [ "$_e" = - ] && _e=""
                    { [ "$BMS_CHECK" = ok ] && [ "$BMS_LAYOUT" = "$_lay" ]; } || log "HV health from the battery controller's diagnosis: $(fmt10 "$_soh")% (layout $_lay, its battery level $(fmt10 "$_dsoc")%, the car's $(fmt10 "$HV10")%)"
                    BMS_SOH10=$_soh; BMS_T=$_t; BMS_CHECK=ok; BMS_LAYOUT=$_lay; BMS_ROW="$_t,$_soh,$_dsoc,$_e" ;;
                both)
                    [ "$BMS_CHECK" = ambiguous ] || log "the battery controller's diagnosis fits both layouts with different health ($(fmt10 "$_sa")% / $(fmt10 "$_sb")%), not used"
                    BMS_CHECK=ambiguous ;;
                *)
                    _shown=$_da; [ "$_shown" = - ] && _shown=$_db
                    [ "$BMS_CHECK" = mismatch ] || log "the battery controller's diagnosis doesn't match this car: its battery level $(fmt10 "$_shown")%, the car's $(fmt10 "$HV10")%; not used"
                    BMS_CHECK=mismatch ;;
            esac
        fi
    fi
    _ct=0
    if [ "$BMS_CHECK" = ok ] && [ -r "$BMS_CELLS" ]; then
        read -r _ct CELL_MIN CELL_MAX CELL_N < "$BMS_CELLS" 2>/dev/null
    fi
    # one line every 30 min at most, for the trend and the export: with the same poll's
    # cells once they're in (they come in their own answers), or without after 10 min
    if [ -n "$BMS_ROW" ] && [ $((BMS_T - BMS_LOGGED_T)) -ge 1800 ]; then
        if [ "$_ct" -ge $((BMS_T - 60)) ] 2>/dev/null; then
            echo "$BMS_ROW,$CELL_MIN,$CELL_MAX,$CELL_N" >> "$STATE/bms.csv"; BMS_LOGGED_T=$BMS_T; BMS_ROW=""
        elif [ $(( $(now) - BMS_T )) -ge 600 ]; then
            echo "$BMS_ROW,,," >> "$STATE/bms.csv"; BMS_LOGGED_T=$BMS_T; BMS_ROW=""
        fi
    fi
}

# ---- binder read -------------------------------------------------------------
# `service call` prints e.g.   Result: Parcel<00000000 00000053 '....S...'>
# (with round brackets). Split on whitespace and use the words, so this code
# contains no bracket characters at all: KitKat's mksh failed to parse two
# earlier versions that matched on the bracket ("'{' unmatched" here).
#   word 1 = "Result:"   word 2 = "Parcel" + status   word 3 = value
call_word() {   # txn [service] [number to pass] -> RAW
    RAW=""
    _o=$(service call "${2:-$SVC}" "$1" ${3:+i32 "$3"} 2>/dev/null)
    set -- $_o
    [ "$1" = "Result:" ] || return 1
    case "$2" in *00000000) ;; *) return 1;; esac
    _v=$3
    case "$_v" in [0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]) ;; *) return 1;; esac
    RAW=$_v
}

float10() {   # float bits (hex) -> value x10, or -1
    _b=$(hex2dec "$1")
    [ "$_b" -lt 0 ] && { echo -1; return; }
    [ "$_b" -eq 0 ] && { echo 0; return; }
    _e=$(( ((_b >> 23) & 255) - 127 ))
    [ "$_e" -lt -4 ] && { echo 0; return; }
    [ "$_e" -gt 22 ] && { echo -1; return; }
    _m=$(( _b & 8388607 | 8388608 ))   # & binds tighter than |
    echo $(( (_m * 10) >> (23 - _e) ))
}

decode() {   # RAW -> tenths of a percent, or -1
    _b=$(hex2dec "$1")
    _mode=$DECODE
    if [ "$_mode" = "0" ]; then
        if [ "$_b" -ge 805306368 ] || [ "$_b" -lt 0 ]; then _mode=2; else _mode=1; fi
    fi
    if [ "$_mode" = "2" ]; then
        _v=$(float10 "$1"); [ "$_v" -lt 0 ] && { echo -1; return; }
        _p=$_v
    else
        [ "$_b" -lt 0 ] && { echo -1; return; }
        _p=$(( _b * 10 ))   # 1 raw = 1 %
    fi
    if [ "$_p" -lt 0 ] || [ "$_p" -gt 1000 ]; then echo -1; else echo "$_p"; fi
}

# ---- outside temperature (context only; never used for decisions) ------------
# Sets TEMP_C (whole deg C) and TEMP_SRC, or leaves TEMP_C empty. TEMP_LINE keeps
# the climate-dump line it looked at, for Diagnostics. Sources, in order:
#   1. telematics ECO JSON "outTemperature" in logcat (deg C), as coldstart-heat
#   2. UI log "setOutsideTempUIAdvanced::temp = N" (deg F), coldstart-heat's fallback
#   3. dumpsys of the climate service: OutTempC / OutTempF raw CAN values,
#      decoded as below. Available right away, unlike 1 and 2.
TEMP_SRC=""; TEMP_LINE=""
trim() { _t=$1; while :; do case "$_t" in ' '*) _t=${_t# };; *' ') _t=${_t% };; *) break;; esac; done; echo "$_t"; }
# Believable outdoor range. -40 is left out: it's the raw zero of the car's
# temperature signals (-40 C = -40 F), reported before climate control has a real
# value, e.g. just after the car wakes (seen on an Ioniq 5 through HMG-API).
in_range_c() { [ "$1" -gt -40 ] 2>/dev/null && [ "$1" -le 55 ]; }

# The climate dump shows the raw CAN values in hex, e.g. on a 2023 Ioniq 5:
#     OutTempC : 0xff      (0xff = not available)
#     OutTempF : 0x6e
# Decoded as C = 0.5 x raw - 40 and F = raw - 40. On the car, 0x6e read 70 F
# with the dash at 70 F, and egmp-aa-ev-feat found 0.5 x raw - 40 C matches
# the dash for the same DATC signal. (commaai/opendbc lists offsets of -41 C
# and -42 F for CR_Datc_OutTempC/F, which read 2 F low here.) Only these two
# exact keys with hex values are used; 0xfe/0xff mean "not available".
temp_from_datc() {
    _out=$($DUMPSYS com.hkmc.micom.datc 2>/dev/null | grep -i 'outtemp')
    _tc=""; _tf=""
    lines_on
    for _x in $_out; do
        [ -n "$TEMP_LINE" ] || TEMP_LINE=$_x
        case "$_x" in *:*) ;; *) continue;; esac
        _k=$(trim "${_x%%:*}"); _v=$(trim "${_x#*:}"); _v=${_v%% *}
        case "$_v" in 0x*|0X*) ;; *) continue;; esac
        _n=$(hex2dec "${_v#0[xX]}")
        case "$_n" in ''|-*|*[!0-9]*) continue;; esac
        [ "$_n" -ge 254 ] && continue
        case "$_k" in
            OutTempC) _tc=$(( _n / 2 - 40 ));;
            OutTempF) _tf=$(( (_n - 40 - 32) * 5 / 9 ));;
        esac
    done
    lines_off
    for _c in $_tc $_tf; do
        if in_range_c "$_c"; then TEMP_C=$_c; TEMP_SRC=climate; return 0; fi
    done
    return 1
}

temp_from_logcat() {
    _out=$(logcat -d 2>/dev/null | grep -E 'outTemperature|setOutsideTempUIAdvanced')
    _eco=""; _ui=""
    lines_on
    for _x in $_out; do
        case "$_x" in
            *'"outTemperature":'*) _eco=$_x;;
            *'setOutsideTempUIAdvanced::temp ='*) _ui=$_x;;
        esac
    done
    lines_off
    if [ -n "$_eco" ]; then
        _c=${_eco#*\"outTemperature\":}; _c=${_c%%[!0-9-]*}
        case "$_c" in ''|'-'|*[!0-9-]*) ;; *) if in_range_c "$_c"; then TEMP_C=$_c; TEMP_SRC=eco_log; return 0; fi;; esac
    fi
    if [ -n "$_ui" ]; then
        # "temp = 50 F" or, on a car set to Celsius, "temp = 10 C"
        _f=${_ui#*temp = }; _uu=${_f#* }; _uu=${_uu%% *}; _f=${_f%% *}; _f=${_f%%.*}
        case "$_f" in ''|'-'|*[!0-9-]*) ;; *)
            case "$_uu" in C|c) _c=$_f;; *) _c=$(( (_f - 32) * 5 / 9 ));; esac
            if in_range_c "$_c"; then TEMP_C=$_c; TEMP_SRC=ui_log; return 0; fi;; esac
    fi
    return 1
}

# The ECO log line only shows up every so often (on the car it appeared a few
# minutes into a drive), so keep the last value for up to 30 min instead of
# blanking it between messages.
TEMP_T=0
read_temp() {
    TEMP_LINE=""
    # the logs match the dash exactly but only appear a few minutes into a drive;
    # the climate dump is there from the start, so it fills that gap
    if temp_from_logcat || temp_from_datc; then TEMP_T=$(now); return; fi
    if [ -n "$TEMP_C" ] && [ $(( $(now) - TEMP_T )) -le 1800 ]; then return; fi
    TEMP_C=""; TEMP_SRC=""
}

# ---- the unit the car shows the outside temperature in ----------------------
# Sets TEMP_UNIT (C or F) and TEMP_UNIT_SRC; looked up again every 10 minutes.
#   1. the climate dump's TempUnit: the car's own setting. 1 = Celsius, 2 = Fahrenheit
#      on these cars (DATCService.isUnitCelsius / isUnitValid, firmware 260903; some
#      older models use 0/1, so 0 isn't trusted here).
#   2. which of OutTempC / OutTempF the car fills: it sends the unit it shows (a US
#      Ioniq 5 set to Fahrenheit: OutTempC 0xff, OutTempF valid).
#   3. the head unit's region: a US unit (".USA." in ro.build.product) F, any other C.
TEMP_UNIT=""; TEMP_UNIT_SRC=""; UNIT_T=-100000
read_temp_unit() {
    [ -n "$TEMP_UNIT" ] && [ $(( $(now) - UNIT_T )) -lt 600 ] && return
    UNIT_T=$(now)
    _out=$($DUMPSYS com.hkmc.micom.datc 2>/dev/null | grep -iE 'tempunit|outtemp')
    _u=""; _uc=""; _uf=""
    lines_on
    for _x in $_out; do
        case "$_x" in *:*) ;; *) continue;; esac
        _k=$(trim "${_x%%:*}"); _v=$(trim "${_x#*:}"); _v=${_v%% *}
        case "$_v" in 0x*|0X*) ;; *) continue;; esac
        _n=$(hex2dec "${_v#0[xX]}")
        case "$_n" in ''|-*|*[!0-9]*) continue;; esac
        case "$_k" in TempUnit) _u=$_n;; OutTempC) _uc=$_n;; OutTempF) _uf=$_n;; esac
    done
    lines_off
    case "$_u" in
        1) TEMP_UNIT=C; TEMP_UNIT_SRC=car_setting; return;;
        2) TEMP_UNIT=F; TEMP_UNIT_SRC=car_setting; return;;
    esac
    if [ -n "$_uc" ] && [ "$_uc" -gt 0 ] && [ "$_uc" -lt 254 ]; then TEMP_UNIT=C; TEMP_UNIT_SRC=climate; return; fi
    if [ -n "$_uc" ] && [ -n "$_uf" ] && [ "$_uf" -gt 0 ] && [ "$_uf" -lt 254 ]; then TEMP_UNIT=F; TEMP_UNIT_SRC=climate; return; fi
    case "$(getprop ro.build.product 2>/dev/null)" in
        *.USA.*) TEMP_UNIT=F;;
        *) TEMP_UNIT=C;;
    esac
    TEMP_UNIT_SRC=region
}

# ---- HMG-API readings --------------------------------------------------------
# `hmgapid vehicle a b ...` prints "<name> <value>" pairs; "-" = not known (yet).
HM_NAMES="battery12v.soc hv.soc hv.health hv.ready charging outside_temp"
# The 12V sensor's flags and the saver option (columns 8-11) come from HMG-API
# releases that have these readings; HMG-API refuses a mod that asks for a reading
# it doesn't know, so they're read only once mod.json lists them.
HM_EXTRAS="battery12v.sensor_state battery12v.sensor_invalid battery12v.sensor_error battery12v.saver"
[ -n "$HMGAPI" ] && grep -q '"battery12v.saver"' "${HMGAPI_MOD_DIR:-/nonexistent}/mod.json" 2>/dev/null && HM_NAMES="$HM_NAMES $HM_EXTRAS"
hm_read() {   # sets HM_SOC HM_HV HM_SOH HM_READY HM_CHG HM_TEMP HM_SNS_* HM_SAVER (empty = unknown)
    HM_SOC=""; HM_HV=""; HM_SOH=""; HM_READY=""; HM_CHG=""; HM_TEMP=""
    HM_SNS_STATE=""; HM_SNS_INVALID=""; HM_SNS_ERROR=""; HM_SAVER=""
    set -- $(hmgapid vehicle $HM_NAMES 2>/dev/null)
    while [ $# -ge 2 ]; do
        _v=$2; [ "$_v" = - ] && _v=""
        case "$1" in
            battery12v.soc) HM_SOC=$_v;; hv.soc) HM_HV=$_v;; hv.health) HM_SOH=$_v;;
            hv.ready) HM_READY=$_v;; charging) HM_CHG=$_v;; outside_temp) HM_TEMP=$_v;;
            battery12v.sensor_state) HM_SNS_STATE=$_v;; battery12v.sensor_invalid) HM_SNS_INVALID=$_v;;
            battery12v.sensor_error) HM_SNS_ERROR=$_v;; battery12v.saver) HM_SAVER=$_v;;
        esac
        shift 2
    done
}
hm_one() {   # one reading's value, or nothing
    set -- $(hmgapid vehicle "$1" 2>/dev/null)
    [ $# -ge 2 ] && [ "$2" != - ] && echo "$2"
}
tenths() {   # "70.5" / "83" -> 705 / 830; -1 if not a plain non-negative number
    _v=$1
    case "$_v" in ''|.*|*.*.*|*[!0-9.]*) echo -1; return;; esac
    _i=${_v%%.*}; _f=0
    case "$_v" in *.*) _f=${_v#*.}; _f=${_f%"${_f#?}"}; [ -n "$_f" ] || _f=0;; esac
    echo $(( _i * 10 + _f ))
}
rawnum() {   # a whole number (sign allowed) as given, or nothing
    case "$1" in ''|'-'|*[!0-9-]*|?*-*) return;; esac
    echo "$1"
}
whole() {   # "-3.5" / "12" -> -3 / 12 (whole degrees, toward zero); nothing if not a number
    _v=${1%%.*}
    case "$_v" in ''|'-'|*[!0-9-]*|?*-*) return;; esac
    echo "$_v"
}

SOH_RAW=""; HV10=""; TEMP_C=""
# A 12V of 0 is no reading, not an empty battery: with the car on, the head unit
# can't be running on a 0% 12V. Some cars' firmware never fills the value in
# (seen on a 2024 Kia Niro, which isn't an EV), and right after a long sleep it can
# be empty for a while. Counted as valid, it gave "12V battery low: 0.0%" and could
# count as a collapse while parked. The same for the main battery: 0 is no reading
# (and a car without one, like the Niro, never has one).
sample() {   # sets S_RAW, S_PCT10 (-1 if invalid)
    S_RAW=""; S_PCT10=-1
    read_temp_unit
    if [ -n "$HMGAPI" ]; then
        hm_read
        S_RAW=$HM_SOC; S_PCT10=$(tenths "$HM_SOC")
        { [ "$S_PCT10" -gt 0 ] && [ "$S_PCT10" -le 1000 ]; } || S_PCT10=-1
        [ "$S_PCT10" -gt 0 ] && S_SRC=hmgapi
        _h=$(tenths "$HM_HV"); if [ "$_h" -gt 0 ] && [ "$_h" -le 1000 ]; then HV10=$_h; fi
        case "$HM_SOH" in ''|*[!0-9]*) ;; *) SOH_RAW=$HM_SOH;; esac
        _t=$(whole "$HM_TEMP")
        if [ -n "$_t" ] && in_range_c "$_t"; then TEMP_C=$_t; TEMP_SRC=hmgapi; TEMP_T=$(now)
        elif [ -n "$TEMP_C" ] && [ $(( $(now) - TEMP_T )) -gt 1800 ]; then TEMP_C=""; TEMP_SRC=""; fi
        # columns 8-12, raw: the sensor flags and saver option when mod.json asks for
        # them (empty otherwise); charging is the same getChargingStatus number
        X_SNS_STATE=$(rawnum "$HM_SNS_STATE"); X_SNS_INVALID=$(rawnum "$HM_SNS_INVALID")
        X_SNS_ERROR=$(rawnum "$HM_SNS_ERROR"); X_AUX=$(rawnum "$HM_SAVER"); X_CHG=$(rawnum "$HM_CHG")
        return
    fi
    _try=0; S_SRC=""
    while [ "$_try" -lt 5 ]; do
        [ -n "$TX_SOC" ] || break
        if call_word "$TX_SOC"; then
            S_RAW=$RAW; S_PCT10=$(decode "$RAW"); [ "$S_PCT10" -eq 0 ] && S_PCT10=-1
            [ "$S_PCT10" -gt 0 ] && { S_SRC=sensor; break; }
        fi
        # a car whose sensor never answers (0 every time) has body control's value: don't wait
        [ -n "$TX_BCM_M$TX_BCM_ST" ] && [ "$S_RAW" = 00000000 ] && break
        _try=$((_try + 1)); sleep 2
    done
    # body control's 12V level, then the body bus's: logged raw every time, used when the
    # sensor gave none (1-100 %; 0 and -1 are no value, as for the car's own telematics)
    X_BCM_M=$(xread "$TX_BCM_M" "$BCM_SVC"); X_BCM_ST=$(xread "$TX_BCM_ST" "$BCM_SVC")
    # Only when the sensor itself gave nothing (no answer, 0, or -1): a value it did give
    # that didn't decode is a problem to show, not to cover up with another source.
    case "$S_RAW" in ''|00000000|ffffffff|FFFFFFFF) _fb=1;; *) _fb="";; esac
    if [ "$S_PCT10" -le 0 ] && [ -n "$_fb" ]; then
        for _s in "bcm $X_BCM_M" "bcm_status $X_BCM_ST"; do
            set -- $_s
            case "$2" in ''|*[!0-9]*) continue;; esac
            if [ "$2" -ge 1 ] && [ "$2" -le 100 ]; then S_PCT10=$(( $2 * 10 )); S_RAW=$2; S_SRC=$1; break; fi
        done
    fi
    if [ -n "$TX_SOH" ] && call_word "$TX_SOH"; then SOH_RAW=$(hex2dec "$RAW"); fi
    if [ -n "$TX_HVSOC" ] && call_word "$TX_HVSOC"; then
        _h=$(float10 "$RAW")
        if [ "$_h" -gt 0 ] && [ "$_h" -le 1000 ]; then HV10=$_h; fi
    fi
    # 12V battery sensor flags and context, logged raw (meaning not settled yet);
    # only called when their numbers were resolved by name for this firmware
    X_SNS_STATE=$(xread "$TX_SNS_STATE"); X_SNS_INVALID=$(xread "$TX_SNS_INVALID")
    X_SNS_ERROR=$(xread "$TX_SNS_ERROR"); X_AUX=$(xread "$TX_AUX"); X_CHG=$(xread "$TX_CHG")
    X_LDC_ON=$(hevread "$N_LDC_ON"); X_LDC_SUM=$(hevread "$N_LDC_SUM"); X_RDY=$(hevread "$N_RDY")
    read_temp
}

xread() {   # txn [service] -> the reply's first word as a number, or nothing (no txn / call failed)
    [ -n "$1" ] || return 0
    call_word "$1" "$2" && hex2dec "$RAW"
}

hevread() {   # reading's number -> its value, or nothing
    [ -n "$TX_HEV" ] && [ -n "$1" ] || return 0
    call_word "$TX_HEV" "$HEV_SVC" "$1" && hex2dec "$RAW"
}

# Why the head unit started (MICOM's boot mode, SystemProtocol.BootMode): kept with each
# drive and each wake-up while parked, to tell the car's own checks from a person.
boot_name() {
    case "$1" in
        1) echo normal;; 2) echo door_unlock;; 3) echo alarm;; 4) echo panic;; 5) echo sms;;
        6) echo cd_eject;; 7) echo door_open;; 8) echo charging;; 9) echo update_reservation;;
        10) echo rear_seat_reminder;; 11) echo light_on;; 12) echo 12v_low_alert;; 13) echo trunk_open;;
        14) echo remote_start;; 15) echo battery_alarm;; 16) echo dashcam_alarm;; 17) echo modem_window_end;;
        18) echo download_reservation;; 255) echo rtc_wakeup;; '') echo "";; *) echo "mode_$1";;
    esac
}
read_boot() {   # sets BOOT_MODE (a name, or empty)
    BOOT_MODE=""
    [ -n "$TX_BOOT" ] || return 0
    _b=$(xread "$TX_BOOT" "$SYS_SVC")
    case "$_b" in ''|-*) ;; *) BOOT_MODE=$(boot_name "$_b");; esac
}

append() {   # event raw pct10
    # the 12V converter's columns only where they're read, so other cars' lines stay as they were
    _c=""; [ -n "$X_LDC_ON$X_LDC_SUM$X_RDY" ] && _c=",$X_LDC_ON,$X_LDC_SUM,$X_RDY"
    echo "$(now),$1,$2,$3,$SOH_RAW,$HV10,$TEMP_C,$X_SNS_STATE,$X_SNS_INVALID,$X_SNS_ERROR,$X_AUX,$X_CHG$_c" >> "$LOG"
    LINES=$((LINES + 1))
    if [ "$LINES" -ge "$MAX_LINES" ]; then mv "$LOG" "$STATE/log.old.csv" 2>/dev/null; LINES=0; put "$STATE/lines" 0
    elif [ $((LINES % 50)) -eq 0 ]; then put "$STATE/lines" "$LINES"; fi   # save the count only now and then
}

write_status() {   # state
    {
        echo "state=$1"
        echo "version=$VERSION"
        echo "updated=$(now)"
        echo "pct10=$S_PCT10"
        echo "raw=$S_RAW"
        echo "soc_src=$S_SRC"
        echo "bcm_soc_m=$X_BCM_M"
        echo "bcm_soc_status=$X_BCM_ST"
        echo "sns_state=$X_SNS_STATE"
        echo "sns_invalid=$X_SNS_INVALID"
        echo "sns_error=$X_SNS_ERROR"
        echo "aux_opt=$X_AUX"
        echo "ldc_on=$X_LDC_ON"
        echo "ldc_sum=$X_LDC_SUM"
        echo "ev_rdy=$X_RDY"
        echo "soh_raw=$SOH_RAW"
        echo "display=$DISP"
        if [ -n "$HMGAPI" ]; then echo "car_on_src=hmgapi"; elif [ -n "$TX_BCM_IGN" ]; then echo "car_on_src=ignition"; else echo "car_on_src=screen"; fi
        echo "boot_mode=$BOOT_MODE"
        echo "bms_soh10=$BMS_SOH10"
        echo "bms_t=$BMS_T"
        echo "bms_check=$BMS_CHECK"
        echo "bms_layout=$BMS_LAYOUT"
        echo "cell_min_mv=$CELL_MIN"
        echo "cell_max_mv=$CELL_MAX"
        echo "cells=$CELL_N"
        echo "wakes=$WAKES"
        echo "last_wake=$LAST_WAKE"
        echo "session_start=$SESS_T $SESS_P"
        echo "prev_session=$PREV_LINE"
        echo "hv10=$HV10"
        echo "temp_c=$TEMP_C"
        echo "temp_src=$TEMP_SRC"
        echo "temp_line=$TEMP_LINE"
        echo "temp_unit=$TEMP_UNIT"
        echo "temp_unit_src=$TEMP_UNIT_SRC"
        echo "parked_min=$PARK_MIN"
        echo "parked_drop10=$PARK_DROP10"
        echo "parked_rate10_day=$PARK_RATE10"
        echo "firmware=$FW"
        echo "verify=$VERIFY_WHY"
        echo "warn=$WARN_TEXT"
        echo "dips=$DIPS_N"
        echo "ever12v=$EVER12"
        echo "no12v=$NO12"
        echo "no12v_drives=$NO12D"
        echo "gone_since=$GONE"
        echo "relearned=$RELEARNED"
        [ -n "$HMGAPI" ] && echo "hm_error=$HM_ERR"
    } > "$STATE/status" 2>/dev/null
}

# ---- settings from HMG-API (the mod) -----------------------------------------
# The owner sets them on HMG-API's page for the mod (battery-watchdog/settings.json) or in
# the app, which saves to HMG-API too. Once a minute they're copied into the
# one-value files load_cfg reads, clamped, and only when they changed.
json_val() {   # json key -> the value as text (quotes dropped), or nothing
    case "$1" in *"\"$2\""*) ;; *) return;; esac
    _r=${1#*\"$2\"}; _r=${_r#*:}
    while :; do case "$_r" in ' '*|"$NL"*) _r=${_r#?};; *) break;; esac; done
    case "$_r" in
        '"'*) _r=${_r#\"}; _r=${_r%%\"*};;
        *) _r=${_r%%[,\}]*}; _r=${_r%%"$NL"*}; _r=$(trim "$_r");;
    esac
    echo "$_r"
}
set_cfg() {   # name value: write the one-value file if it differs
    [ -n "$2" ] || return
    [ "$(cfg "$1" x)" = "$2" ] && return
    put "$STATE/$1" "$2" && log "setting $1=$2 (from HMG-API)"
}
clampn() {   # value min max -> whole number within, or nothing if not a number
    _n=${1%%.*}
    case "$_n" in ''|*[!0-9]*) return;; esac
    [ "$_n" -lt "$2" ] && _n=$2; [ "$_n" -gt "$3" ] && _n=$3
    echo "$_n"
}
HM_SET_T=0
hm_settings() {
    [ -n "$HMGAPI" ] || return
    _t=$(uptime_s)
    [ "$HM_SET_T" -gt 0 ] && [ $(( _t - HM_SET_T )) -lt "${BWD_SET_EVERY:-60}" ] && return
    HM_SET_T=$_t; [ "$HM_SET_T" -gt 0 ] || HM_SET_T=1
    _j=$(hmgapid setting-get 2>/dev/null)
    case "$_j" in '{'*) ;; *) return;; esac
    case "$(json_val "$_j" enabled)" in true) set_cfg enabled 1;; false) set_cfg enabled 0;; esac
    set_cfg warn_pct "$(clampn "$(json_val "$_j" warn_pct)" 30 90)"
    set_cfg drop_pct "$(clampn "$(json_val "$_j" drop_pct)" 5 40)"
    case "$(json_val "$_j" toast_start)" in every) set_cfg toast_start 1;; warnings) set_cfg toast_start 0;; esac
    set_cfg interval_s "$(clampn "$(json_val "$_j" interval_s)" 60 900)"
}

load_cfg() {
    hm_settings
    cfg_to ENABLED enabled 1
    cfg_to INTERVAL interval_s 300
    cfg_to EARLY_S early_s 60        # sample this often during the first early_min of a drive,
    cfg_to EARLY_MIN early_min 15    # to measure how quickly the 12V recovers (charge acceptance)
    cfg_to SETTLE settle_s 30
    cfg_to WARN_PCT warn_pct 60
    cfg_to LOW_AGAIN low_again 5     # points further down before "12V battery low" pops up again
    cfg_to DROP_PCT drop_pct 15
    cfg_to DIP_PCT dip_pct 20       # a "collapse": falling below this while parked,
    cfg_to DIP_DROP dip_drop 50     # or by this many points or more
    cfg_to DIP_DAYS dip_days 30     # collapses counted over this many days
    cfg_to LIVE_DROP live_drop 8    # "not charging": falling this many points with the car on,
    cfg_to LIVE_MIN live_min 30     # within this many minutes
    # The Decode setting is gone: on a car that sends the 12V as a whole number (every car
    # so far), Float turned 95% into 0 (issue #28). Auto tells the two apart by the raw value
    # (a whole number 0-100 is far below any float of 1 or more), so the file is ignored.
    DECODE=0
    cfg_to TOAST_START toast_start 0
    cfg_to MAX_LINES max_lines 4000
    cfg_to POLL poll_s 15
    cfg_to MIN_OFF min_off_s 600  # screen off at least this long = parked = a new drive
    cfg_to GAP gap_s "$MIN_OFF"   # wall-clock jump that means "the unit was asleep"
    [ "$INTERVAL" -lt 30 ] 2>/dev/null && INTERVAL=30
    [ "$EARLY_S" -lt 30 ] 2>/dev/null && EARLY_S=30
    if [ -n "$BWD_TEST" ]; then INTERVAL=${BWD_TEST_INTERVAL:-2}; POLL=1; SETTLE=0; MIN_OFF=${BWD_TEST_MIN_OFF:-2}; GAP=600; EARLY_S=${BWD_TEST_EARLY_S:-$INTERVAL}; fi
}

# sampling interval right now: early_s for the first early_min of a drive, then interval_s
cur_interval() {   # -> CUR_INT, how often to sample now
    CUR_INT=$INTERVAL
    if [ "$1" -lt "$FAST_T" ]; then
        [ "$EARLY_S" -lt "$INTERVAL" ] && CUR_INT=$EARLY_S   # the 12V is falling: watch it closely
    elif [ -n "$SESS_T" ] && [ "$SESS_T" -gt 0 ] 2>/dev/null && [ $(( $1 - SESS_T )) -lt $(( EARLY_MIN * 60 )) ]; then
        CUR_INT=$EARLY_S
    fi
    return 0
}

# ---- collapses over the last dip_days (DIPS_N); the file keeps the newest 100 ----
dips_count() {
    DIPS_N=0
    [ -r "$STATE/dips" ] || return
    _since=0
    # with no real clock the times are uptimes: count them all
    [ "$CLOCK_OK" = 1 ] && _since=$(( $(now) - DIP_DAYS * 86400 ))
    _repl=$(cfg replaced 0); [ "$_repl" -gt "$_since" ] && _since=$_repl   # another battery's don't count
    _n=0; _keep=""
    while read -r _t _a _b; do
        case "$_t" in ''|*[!0-9]*) continue;; esac
        _n=$((_n + 1))
        [ "$_t" -ge "$_since" ] && DIPS_N=$((DIPS_N + 1))
    done < "$STATE/dips"
    if [ "$_n" -gt 100 ]; then
        _skip=$((_n - 100)); _i=0
        while read -r _l; do _i=$((_i + 1)); [ "$_i" -gt "$_skip" ] && echo "$_l"; done < "$STATE/dips" > "$STATE/dips.tmp"; mv "$STATE/dips.tmp" "$STATE/dips"
    fi
}

# ---- a car that doesn't report the 12V level -----------------------------------
# Some cars never give a 12V level from any source (seen: a Creta EV's sensor answers 0
# every time). EVER12 is set once any real reading came on this unit; until then the
# readings without one, and the drives, are counted, so the app can say "not reported"
# instead of "no reading" forever (no12v / no12v_drives / ever12v in status).
EVER12=""; NO12=""; NO12D=""
tally12() {   # [drive]
    [ -n "$EVER12" ] || { EVER12=$(cfg ever12v 0); NO12=$(cfg no12v 0); NO12D=$(cfg no12v_drives 0); }
    if [ "$S_PCT10" -gt 0 ]; then
        [ "$EVER12" = 1 ] || { EVER12=1; put "$STATE/ever12v" 1; }
    elif [ "$EVER12" != 1 ]; then
        NO12=$((NO12 + 1)); put "$STATE/no12v" "$NO12"
        [ "$1" = drive ] && { NO12D=$((NO12D + 1)); put "$STATE/no12v_drives" "$NO12D"; }
    fi
}

# ---- the 12V falls while the car is READY: it isn't being charged ---------------
# With the car READY, the ICCU holds the 12V up from the main battery. On a 2023 car whose
# ICCU failed, the 12V went from 91 to 70 % in 31 minutes. This pops up while someone is
# driving, so it must never come by mistake: any doubt means no pop-up. All of this has to
# hold for it:
#   - the car says READY at every reading it looks at. In accessory mode nothing charges the
#     12V and a fall is normal; a car that doesn't say whether it's READY gets no pop-up
#   - LIVE_DROP points down within LIVE_MIN minutes, over LIVE_S seconds at least, all from
#     the same source and with no long gap between readings
#   - a steady fall: LIVE_REST points of it still there without its largest step. The sensor
#     corrects itself in one step (seen on healthy cars, READY: 7, 14 and 17 points)
#   - the 12V converter's energy total stood still, where the car gives it (NEMESIS version).
#     On healthy cars it went up in every 5 minutes of four logs, by 20 Wh or more: still
#     rising, the 12V is being charged, whatever the sensor says
#   - the same at two readings in a row
# Then once, and again only 15 points further down.
LIVE_REST=5; LIVE_S=${BWD_LIVE_S:-300}
LIVE=""; LIVE_LAST=0; LIVE_T=0; LIVE_SRC=""; LIVE_SEEN=""; LIVE_WARNED=""; LIVE_NOTED=""; FAST_T=0
live_clear() { LIVE=""; LIVE_LAST=0; LIVE_T=0; LIVE_SRC=""; LIVE_SEEN=""; }   # look afresh from the next reading
live_reset() { live_clear; LIVE_WARNED=""; LIVE_NOTED=""; FAST_T=0; }           # a new drive
live_check() {   # after a reading with the car on
    [ "$S_PCT10" -gt 0 ] || { LIVE_SEEN=""; return 0; }
    _t=$(now)
    if [ -n "$HMGAPI" ]; then _rdy=$HM_READY; _ldc=""; else _rdy=$X_RDY; _ldc=$X_LDC_SUM; fi
    [ "$_rdy" = 1 ] || { live_clear; return 0; }
    case "$_ldc" in *[!0-9]*|??????*) _ldc="";; esac   # no value: ffffffff
    [ -n "$_ldc" ] && [ "$_ldc" -ge 65535 ] && _ldc=""
    if [ "$LIVE_T" -gt 0 ]; then
        _g=$((_t - LIVE_T))
        { [ "$_g" -lt 0 ] || [ "$_g" -gt $((INTERVAL + 300)) ] || [ "$S_SRC" != "$LIVE_SRC" ]; } && live_clear
    fi
    if [ "$LIVE_LAST" -gt 0 ] && [ $((LIVE_LAST - S_PCT10)) -ge 80 ]; then
        log "12V jumped $(fmt10 "$LIVE_LAST")% -> $(fmt10 "$S_PCT10")% between two readings: the sensor correcting itself or a fall, so it reads more often now"
        live_clear; FAST_T=$((_t + 1800))
    fi
    LIVE_LAST=$S_PCT10; LIVE_T=$_t; LIVE_SRC=$S_SRC
    # the highest level in the window (_hi at _ht, the converter's total then _hl), and the
    # largest single step down since
    _keep=""; _hi=0; _ht=$_t; _hl=""; _p=0; _big=0
    for _e in $LIVE "$_t:$S_PCT10:$_ldc"; do
        _et=${_e%%:*}; _r=${_e#*:}; _ev=${_r%%:*}; _el=${_r#*:}
        [ $((_t - _et)) -le $((LIVE_MIN * 60)) ] || continue
        _keep="$_keep $_e"
        if [ "$_ev" -ge "$_hi" ]; then _hi=$_ev; _ht=$_et; _hl=$_el; _big=0
        elif [ $((_p - _ev)) -gt "$_big" ]; then _big=$((_p - _ev)); fi
        _p=$_ev
    done
    LIVE=$_keep
    _d=$((_hi - S_PCT10)); _dt=$((_t - _ht))
    [ "$_d" -ge 30 ] && [ "$FAST_T" -lt $((_t + 600)) ] && FAST_T=$((_t + 600))
    if [ -n "$LIVE_WARNED" ]; then
        # keep the lowest level for the follow-up after the repair
        _rt=""; _rl=""
        [ -r "$STATE/rundown" ] && read -r _rt _rl _x < "$STATE/rundown"
        [ -n "$_rt" ] && [ "$S_PCT10" -lt "$_rl" ] 2>/dev/null && put "$STATE/rundown" "$_rt $S_PCT10 0 0"
        [ "$S_PCT10" -le $((LIVE_WARNED - 150)) ] || return 0
    fi
    { [ "$_d" -ge $((LIVE_DROP * 10)) ] && [ "$_dt" -ge "$LIVE_S" ]; } || { LIVE_SEEN=""; return 0; }
    _why=""
    if [ $((_d - _big)) -lt $((LIVE_REST * 10)) ]; then _why="mostly one step of $(fmt10 "$_big"), the sensor correcting itself"
    elif [ -n "$_ldc" ] && [ -n "$_hl" ]; then
        if [ "$_ldc" -lt "$_hl" ]; then live_clear; return 0; fi   # its total started again: another start of the car
        [ $(((_ldc - _hl) * 300)) -gt "$_dt" ] && _why="the converter gave $(((_ldc - _hl) * 10)) Wh meanwhile, so the 12V is being charged"
    fi
    if [ -n "$_why" ]; then
        LIVE_SEEN=""
        [ -n "$LIVE_NOTED" ] || log "12V fell $(fmt10 "$_hi")% -> $(fmt10 "$S_PCT10")% in $((_dt / 60)) min while READY, no pop-up: $_why"
        LIVE_NOTED=1; return 0
    fi
    [ -n "$LIVE_SEEN" ] || { LIVE_SEEN=1; return 0; }
    [ -z "$LIVE_WARNED" ] && put "$STATE/rundown" "$_t $S_PCT10 0 0"
    LIVE_WARNED=$S_PCT10; LIVE_SEEN=""
    _m=$((_dt / 60)); [ "$_m" -lt 1 ] && _m=1
    WARN_TEXT="12V isn't being charged: $(fmt10 "$_hi")% -> $(fmt10 "$S_PCT10")% in $_m min. Park somewhere safe and have the ICCU checked"
    log "WARN $WARN_TEXT${_ldc:+ (converter total $_hl -> $_ldc)}"; echo "$_t $WARN_TEXT" >> "$STATE/warnings"; toast "$WARN_TEXT"
}

# The follow-up: a 12V that was run down when it stopped charging can look fine once the
# car charges it again and still fail weeks later (the same car: new ICCU, normal readings
# for a month, then dead overnight). Said at the first drive after it recovered and once
# more two weeks later, when there's nothing else to warn about; forgotten after 60 days or
# once the owner says the 12V was replaced. rundown: <when> <lowest> <last said> <times>
rundown_note() {   # sets WARN_TEXT when it's time
    [ "$CLOCK_OK" = 1 ] && [ -r "$STATE/rundown" ] || return 0
    _rt=0; _rl=0; _rs=0; _rn=0
    read -r _rt _rl _rs _rn < "$STATE/rundown"
    case "$_rt$_rl$_rs$_rn" in ''|*[!0-9]*) rm -f "$STATE/rundown"; return 0;; esac
    _age=$((SESS_T - _rt))
    if [ "$_age" -gt 5184000 ] || [ "$(cfg replaced 0)" -ge "$_rt" ]; then rm -f "$STATE/rundown"; return 0; fi
    [ -z "$WARN_TEXT" ] && [ "$_rn" -lt 2 ] || return 0
    [ "$S_PCT10" -ge 800 ] || [ "$S_PCT10" -ge $((_rl + 100)) ] || return 0
    [ "$_rn" -eq 0 ] || [ $((SESS_T - _rs)) -ge 1209600 ] || return 0
    _dy=$((_age / 86400))
    case "$_dy" in 0) _ago="earlier";; 1) _ago="1 day ago";; *) _ago="$_dy days ago";; esac
    WARN_TEXT="12V stopped charging $_ago (fell to $(fmt10 "$_rl")%). That can damage the battery: have it tested, even if it reads fine now"
    put "$STATE/rundown" "$_rt $_rl $SESS_T $((_rn + 1))"
    NO_TEMP=1
}

# ---- the 12V level goes missing on a car that had one ---------------------------
# After the 12V was replaced, disconnected or went flat, its sensor has to relearn and the
# car gives no level for some hours, up to about a day. GONE is when it went missing, set
# after GONE_S seconds with the car on (right after a long sleep it can be empty for a
# moment). When it's back, it may be another battery: nothing is compared with before, and
# falls while parked aren't warned about for a day while the sensor settles.
GONE=""; RELEARNED=""; MISS_U=""; GONE_S=${BWD_GONE_S:-600}
gone_load() {
    EVER12=$(cfg ever12v 0); NO12=$(cfg no12v 0); NO12D=$(cfg no12v_drives 0)
    # a history from before ever12v was kept (0.8.0): it had readings too
    [ "$EVER12" != 1 ] && [ -s "$STATE/sessions" ] && { EVER12=1; put "$STATE/ever12v" 1; }
    GONE=$(cfg gone 0); [ "$GONE" -gt 0 ] || GONE=""
    RELEARNED=$(cfg relearned 0); [ "$RELEARNED" -gt 0 ] || RELEARNED=""
}
miss_tick() {   # the car is on and there's no 12V level
    [ "$EVER12" = 1 ] && [ -z "$GONE" ] || return 0
    _u=$(uptime_s)
    [ -n "$MISS_U" ] || MISS_U=$_u
    [ $((_u - MISS_U)) -ge "$GONE_S" ] || return 0
    GONE=$(( $(now) - (_u - MISS_U) )); put "$STATE/gone" "$GONE"
    WARN_TEXT=""; PARK_MIN=""; PARK_DROP10=""; PARK_RATE10=""
    log "no 12V level for $((_u - MISS_U)) s on a car that had one: the sensor is relearning (battery replaced, disconnected or flat), or it failed"
}
reading_back() {   # a 12V level came: true when it had gone missing
    MISS_U=""
    [ -n "$GONE" ] || return 1
    log "the 12V level is back after $(( ($(now) - GONE) / 60 )) min: starting the comparisons fresh"
    GONE=""; RELEARNED=$(now); put "$STATE/relearned" "$RELEARNED"
    rm -f "$STATE/gone" "$STATE/last" "$STATE/sess_start" "$STATE/low_warned"
    return 0
}

# ---- a new drive: compare with the previous one and warn -----------------------
session_start() {   # reason
    [ "$SETTLE" -gt 0 ] 2>/dev/null && sleep "$SETTLE"
    still_owner
    sample; tally12 drive; bms_take
    append start "$S_RAW" "$S_PCT10"
    SESS_T=$(now); SESS_P=$S_PCT10; LAST_SAMPLE=$SESS_T
    WARN_TEXT=""; PREV_LINE=""; NO_TEMP=""; live_reset
    if [ "$S_PCT10" -lt 0 ]; then
        log "session [$1]: no valid 12V reading, raw=$S_RAW"
        miss_tick
        if [ -n "$GONE" ]; then write_status relearning; else write_status no_reading; fi
        return
    fi
    reading_back; live_check
    read_boot
    log "session [$1]: 12V $(fmt10 "$S_PCT10")% raw=$S_RAW soh_raw=$SOH_RAW hv10=$HV10 temp_c=$TEMP_C${BOOT_MODE:+ start=$BOOT_MODE}"
    PS_T=""; PS_P=""; PE_T=""; PE_P=""
    [ -r "$STATE/sess_start" ] && read -r PS_T PS_P < "$STATE/sess_start"
    [ -r "$STATE/last" ] && read -r PE_T PE_P < "$STATE/last"

    # the owner said the 12V was replaced: the old one's numbers say nothing about it
    _repl=$(cfg replaced 0)
    [ "$_repl" -gt 0 ] && [ "$PE_T" -le "$_repl" ] 2>/dev/null && { PE_T=""; PE_P=""; PS_T=""; PS_P=""; }
    _settling=""
    [ -n "$RELEARNED" ] && [ $((SESS_T - RELEARNED)) -lt 86400 ] && _settling=1

    PARK_MIN=""; PARK_DROP10=""; PARK_RATE10=""
    # A collapse: the 12V fell below dip_pct while parked (from at or above it), or by
    # dip_drop points or more. A failing battery showed this several times in the weeks
    # before it died, each time looking fine again after the next drive.
    DIP=0; _pe=-1
    [ -n "$PE_P" ] && [ "$PE_P" -gt 0 ] 2>/dev/null && _pe=$PE_P   # 0: an old no-reading
    if [ "$S_PCT10" -lt $((DIP_PCT * 10)) ] && { [ "$_pe" -lt 0 ] || [ "$_pe" -ge $((DIP_PCT * 10)) ]; }; then DIP=1; fi
    [ "$_pe" -ge 0 ] && [ $((_pe - S_PCT10)) -ge $((DIP_DROP * 10)) ] && DIP=1
    if [ "$DIP" = 1 ]; then
        echo "$SESS_T $_pe $S_PCT10" >> "$STATE/dips"
        dips_count
        _was=""; [ "$_pe" -ge 0 ] && _was=" (was $(fmt10 "$_pe")%)"
        if [ "$DIPS_N" -ge 2 ]; then
            WARN_TEXT="12V collapsed while parked $DIPS_N times in $DIP_DAYS days, now $(fmt10 "$S_PCT10")%$_was: this often comes before it fails, have it tested soon"
        else
            WARN_TEXT="12V collapsed while parked to $(fmt10 "$S_PCT10")%$_was: a weak battery does this, have it tested"
        fi
    else
        [ "$S_PCT10" -lt $((WARN_PCT * 10)) ] && WARN_TEXT="12V battery low: $(fmt10 "$S_PCT10")%"
    fi
    # "12V battery low" once, not at every start: again only after a further drop of
    # LOW_AGAIN points, or once the 12V has been back at the warning level (#33: the
    # same 68-70 % warning nine times in a night, mostly the head unit's own wake-ups).
    # The status keeps the warning either way; only the pop-up and the log entry wait.
    LOW_QUIET=""
    if [ "$S_PCT10" -ge $((WARN_PCT * 10)) ]; then
        rm -f "$STATE/low_warned"
    elif [ -n "$WARN_TEXT" ] && [ "$DIP" != 1 ]; then
        _lw=""; [ -r "$STATE/low_warned" ] && read -r _lw < "$STATE/low_warned"
        if [ "$_lw" -gt 0 ] 2>/dev/null && [ "$S_PCT10" -gt $((_lw - LOW_AGAIN * 10)) ]; then
            LOW_QUIET=1
        else
            put "$STATE/low_warned" "$S_PCT10"
        fi
    fi
    if [ -n "$PE_P" ] && [ "$PE_P" -gt 0 ] 2>/dev/null; then
        DROP=$((PE_P - S_PCT10))
        # how long it sat since the last sample of the previous drive
        if [ "$PE_T" -gt 0 ] 2>/dev/null && [ "$SESS_T" -gt "$PE_T" ]; then
            PARK_MIN=$(( (SESS_T - PE_T) / 60 ))
            PARK_DROP10=$DROP
            [ "$PARK_MIN" -ge 60 ] && PARK_RATE10=$(( DROP * 1440 / PARK_MIN ))
        fi
        if [ "$DIP" != 1 ] && [ -z "$_settling" ] && [ "$DROP" -ge $((DROP_PCT * 10)) ]; then
            W="12V dropped $(fmt10 "$DROP") pts while parked: $(fmt10 "$PE_P")% -> $(fmt10 "$S_PCT10")%"
            WARN_TEXT=${WARN_TEXT:+$WARN_TEXT; }$W
        fi
        if [ -n "$PS_P" ] && [ "$PS_P" -gt 0 ] 2>/dev/null && [ "$PS_T" -gt 0 ] 2>/dev/null && [ "$PE_T" -gt "$PS_T" ] 2>/dev/null; then
            DRIVE_MIN=$(( (PE_T - PS_T) / 60 ))
            REC=$((PE_P - PS_P))
            PREV_LINE="$PS_T $DRIVE_MIN $PS_P $PE_P"
            echo "$PREV_LINE" >> "$STATE/sessions"
            if [ -z "$_settling" ] && [ "$DRIVE_MIN" -ge 20 ] && [ "$DRIVE_MIN" -le 1440 ] && [ "$REC" -lt 0 ]; then
                W="12V did not recover on last drive: $(fmt10 "$PS_P")% -> $(fmt10 "$PE_P")% over ${DRIVE_MIN} min"
                WARN_TEXT=${WARN_TEXT:+$WARN_TEXT; }$W
            fi
        fi
    fi
    put "$STATE/sess_start" "$SESS_T $SESS_P"
    put "$STATE/last" "$SESS_T $SESS_P"
    rundown_note
    if [ -n "$WARN_TEXT" ] && [ -n "$LOW_QUIET" ] && [ "$WARN_TEXT" = "12V battery low: $(fmt10 "$S_PCT10")%" ]; then
        log "low again, already warned at $(fmt10 "$_lw")%: $WARN_TEXT (no pop-up)"
    elif [ -n "$WARN_TEXT" ]; then
        [ -n "$TEMP_C" ] && [ -z "$NO_TEMP" ] && WARN_TEXT="$WARN_TEXT, outside $(( TEMP_C * 9 / 5 + 32 ))F"
        log "WARN $WARN_TEXT"; echo "$(now) $WARN_TEXT" >> "$STATE/warnings"; toast "$WARN_TEXT"
    elif [ "$TOAST_START" = "1" ]; then
        toast "12V battery $(fmt10 "$S_PCT10")%"
    fi
    write_status ok
    panel_refresh
}

# ---- firmware / interface verification -----------------------------------------
# Transaction numbers are positions in ITM_HSCANService's method list and can
# shift between firmware builds, where the same number may reach a setter or a
# reset. So they are never used blindly:
#   1. numbers the app resolved BY NAME from this firmware's own interface
#      definition (TRANSACTION_getBatSoc etc.), saved in $STATE/txn together
#      with the firmware id they were resolved on; or
#   2. numbers listed for this exact build in known_firmware.txt (verified by hand).
# With neither, the monitor makes no calls and reports state=unverified.
# The service must also report the expected interface descriptor.
HSCAN_IFACE=com.hkmc.telematics.hscan.tm_interface.ITM_HSCANService
# Hand-verified builds and their numbers: known_firmware.txt in the package root.
PKG_DIR=${BWD_PKG:-${0%/*}/..}
KNOWN_FILE=$PKG_DIR/known_firmware.txt
[ -r "$KNOWN_FILE" ] || KNOWN_FILE=/data/nemesis/apps/battery.watchdog/known_firmware.txt
FW=$(getprop ro.build.version.incremental 2>/dev/null)
VERIFIED=0; VERIFY_WHY=""

isnum() { case "$1" in ''|*[!0-9]*) return 1;; esac; [ "$1" -gt 0 ] && [ "$1" -lt 1000 ]; }

verify() {
    VERIFIED=0; TX_SOC=""; TX_SOH=""; TX_HVSOC=""
    TX_SNS_STATE=""; TX_SNS_INVALID=""; TX_SNS_ERROR=""; TX_AUX=""; TX_CHG=""; TX_BCM_M=""; TX_BCM_ST=""
    TX_BCM_IGN=""; TX_BOOT=""; TX_HEV=""; N_LDC_ON=""; N_LDC_SUM=""; N_RDY=""
    if [ -n "$HMGAPI" ]; then
        # HMG-API's map for this car resolves the readings; no numbers here
        hm_read
        if [ "$(tenths "$HM_SOC")" -gt 0 ]; then VERIFIED=1; VERIFY_WHY=hmgapi; HM_ERR=""
        else
            VERIFY_WHY=hmgapi_no_reading
            # HMG-API's own answer, for Diagnostics: a value of "-", "not declared in
            # mod.json" until an update is applied, "the vehicle service isn't running (yet)"
            _e=$(hmgapid vehicle battery12v.soc 2>&1); _e=${_e%%"$NL"*}
            [ "$_e" != "$HM_ERR" ] && log "no 12V reading from HMG-API: ${_e:-(no answer)}"
            HM_ERR=$_e
        fi
        return
    fi
    if ! service list 2>/dev/null | grep "$SVC" | grep -q "$HSCAN_IFACE"; then
        VERIFY_WHY=interface_mismatch; return
    fi
    if [ -r "$STATE/txn" ]; then
        _fw=""; _soc=""; _hv=""; _soh=""; _ss=""; _si=""; _se=""; _ax=""; _cs=""; _src=""; _bm=""; _bs=""; _bi=""; _bo=""; _hs=""; _lo=""; _ls=""; _er=""
        while IFS='=' read -r _k _v; do
            case "$_k" in fw) _fw=$_v;; soc) _soc=$_v;; hv) _hv=$_v;; soh) _soh=$_v;;
                sns_state) _ss=$_v;; sns_invalid) _si=$_v;; sns_error) _se=$_v;;
                aux_opt) _ax=$_v;; chg_status) _cs=$_v;; source) _src=$_v;;
                bcm_soc_m) _bm=$_v;; bcm_soc_status) _bs=$_v;; bcm_ign) _bi=$_v;; sys_bootmode) _bo=$_v;;
                hev_status) _hs=$_v;; ldc_on) _lo=$_v;; ldc_sum) _ls=$_v;; ev_rdy) _er=$_v;; esac
        done < "$STATE/txn"
        if [ -n "$FW" ] && [ "$_fw" = "$FW" ] && isnum "$_soc"; then
            TX_SOC=$_soc
            isnum "$_hv" && TX_HVSOC=$_hv
            isnum "$_soh" && TX_SOH=$_soh
            # the extra getters only ever come from a lookup by name, never an override
            if [ "$_src" != manual-override ]; then
                isnum "$_ss" && TX_SNS_STATE=$_ss; isnum "$_si" && TX_SNS_INVALID=$_si
                isnum "$_se" && TX_SNS_ERROR=$_se; isnum "$_ax" && TX_AUX=$_ax; isnum "$_cs" && TX_CHG=$_cs
                # body control's getters: only with the service reporting the expected interface
                if { isnum "$_bm" || isnum "$_bs" || isnum "$_bi"; } && service list 2>/dev/null | grep "$BCM_SVC" | grep -q "$BCM_IFACE"; then
                    isnum "$_bm" && TX_BCM_M=$_bm; isnum "$_bs" && TX_BCM_ST=$_bs; isnum "$_bi" && TX_BCM_IGN=$_bi
                fi
                if isnum "$_bo" && service list 2>/dev/null | grep "$SYS_SVC" | grep -q "$SYS_IFACE"; then
                    TX_BOOT=$_bo
                fi
                if isnum "$_hs" && service list 2>/dev/null | grep "$HEV_SVC" | grep -q "$HEV_IFACE"; then
                    TX_HEV=$_hs
                    isnum "$_lo" && N_LDC_ON=$_lo; isnum "$_ls" && N_LDC_SUM=$_ls; isnum "$_er" && N_RDY=$_er
                fi
            fi
            VERIFIED=1; VERIFY_WHY=resolved_by_name; return
        fi
    fi
    if [ -n "$FW" ] && [ -r "$KNOWN_FILE" ]; then
        while read -r _f _s _h _o _rest; do
            case "$_f" in ''|'#'*) continue;; esac
            [ "$_f" = "$FW" ] || continue
            isnum "$_s" || continue
            TX_SOC=$_s
            isnum "$_h" && TX_HVSOC=$_h
            isnum "$_o" && TX_SOH=$_o
            VERIFIED=1; VERIFY_WHY=known_firmware; return
        done < "$KNOWN_FILE"
    fi
    VERIFY_WHY=unverified_firmware
}

# ---- main ----------------------------------------------------------------------
load_cfg
LINES=$(cfg lines 0)
log "v$VERSION start; enabled=$ENABLED interval=${INTERVAL}s poll=${POLL}s gap=${GAP}s decode=$DECODE clock_ok=$CLOCK_OK now=$(now) uptime=$(cat /proc/uptime 2>/dev/null)"

# One monitor at a time: the newest start takes over (watch.owner), and an older copy
# still running stops at its next check. An install's postinstall restarts the service
# while the copy NEMESIS started at install can keep going (seen on a US Ioniq 5,
# 0.8.1-beta.148: two copies logged the same drive, 3 minutes apart).
ME="$$ $(uptime_s)"
put "$STATE/watch.owner" "$ME"
still_owner() {
    _own=""; [ -r "$STATE/watch.owner" ] && read -r _own < "$STATE/watch.owner" 2>/dev/null
    [ "$_own" = "$ME" ] && return 0
    log "a newer copy of the monitor started (pid $(cat "$STATE/watch.owner" 2>/dev/null)), this one (pid $$) stops"
    exit 0
}

# wait (bounded) for Android to finish booting and the telematics service to register.
# NEMESIS can start this service a few seconds into the boot (seen on an Ioniq 6 at
# 3.6 s uptime), long before either. `service check` answers "Service X: not found"
# too, so match ": found" exactly. Under HMG-API the readings go through hmgapid, so
# only the boot is waited for (the mod's service starts with Android anyway).
i=0; WAIT_MAX=${BWD_WAIT_MAX:-300}
[ -n "$HMGAPI" ] && log "HMG-API mod $HMGAPI_MOD; state in $STATE" && take_over_state
while [ "$i" -lt "$WAIT_MAX" ]; do
    still_owner
    if [ "$(getprop sys.boot_completed 2>/dev/null)" = 1 ]; then
        [ -n "$HMGAPI" ] && break
        case "$(service check "$SVC" 2>/dev/null)" in *": found"*) break ;; esac
    fi
    sleep 2; i=$((i + 2))
done
[ "$i" -ge "$WAIT_MAX" ] && log "Android or $SVC not up after ${WAIT_MAX}s; continuing anyway"

verify
log "firmware=$FW verify=$VERIFY_WHY soc=$TX_SOC hv=$TX_HVSOC soh=$TX_SOH sensor=$TX_SNS_STATE/$TX_SNS_INVALID/$TX_SNS_ERROR aux=$TX_AUX chg=$TX_CHG bcm=$TX_BCM_M/$TX_BCM_ST ign=$TX_BCM_IGN boot=$TX_BOOT waited=${i}s uptime=$(cat /proc/uptime 2>/dev/null)"

DISP=$(display_state)
PREV_DISP=$DISP
LAST_TICK=$(now)
LAST_SAMPLE=0
SESS_T=""; SESS_P=""; PREV_LINE=""; WARN_TEXT=""; S_PCT10=-1; S_RAW=""
DIPS_N=0; dips_count
gone_load
PARK_MIN=""; PARK_DROP10=""; PARK_RATE10=""
NEED_SESSION=service_start
OFF_T=0
bms_start
IN_WAKE=""; WAKES=0; LAST_WAKE=""
LOOPS=0
START_UP=$(uptime_s)

while :; do
    still_owner
    load_cfg
    if mod_active; then
        [ "$IDLE" = 1 ] || log "the HMG-API mod $MOD_ID is installed and on: this copy stays idle"
        IDLE=1; WARN_TEXT=""; write_status other_install
        LOOPS=$((LOOPS + 1))
        [ -n "$BWD_TEST" ] && [ "$LOOPS" -ge "${BWD_TEST_LOOPS:-3}" ] && break
        if [ -n "$BWD_TEST" ]; then sleep 1; else sleep 60; fi
        DISP=$(display_state); LAST_TICK=$(now); NEED_SESSION=mod_off; continue
    fi
    [ "$IDLE" = 1 ] && { log "the HMG-API mod is gone or off: monitoring again"; IDLE=0; }
    if [ "$ENABLED" != "1" ]; then
        DISP=$(display_state); write_status disabled
        LOOPS=$((LOOPS + 1))
        [ -n "$BWD_TEST" ] && [ "$LOOPS" -ge "${BWD_TEST_LOOPS:-3}" ] && break
        if [ -n "$BWD_TEST" ]; then sleep 1; else sleep 60; fi
        LAST_TICK=$(now); continue
    fi
    if [ "$VERIFIED" != 1 ]; then
        # make no calls; recheck in a minute in case the app has resolved the numbers
        # under HMG-API, the first minutes after a start or update are "waiting": its
        # readings can take a minute to come up, and that isn't "not supported"
        # HMG-API answers, just without a 12V level, on a car that had one: the sensor is
        # relearning (after a battery swap the head unit starts up like this)
        _ans=""; [ -n "$HMGAPI" ] && [ "$EVER12" = 1 ] && [ "$HM_READY" != 0 ] && [ -n "$HM_HV$HM_READY" ] && _ans=1
        if [ -n "$_ans" ]; then miss_tick; else MISS_U=""; fi
        if [ -n "$GONE" ] && [ -n "$HMGAPI" ]; then write_status relearning
        elif [ -n "$_ans" ]; then write_status waiting
        elif [ -n "$HMGAPI" ] && [ $(( $(uptime_s) - START_UP )) -lt "${BWD_WAIT_S:-300}" ]; then write_status waiting
        else write_status unverified; fi
        LOOPS=$((LOOPS + 1))
        [ -n "$BWD_TEST" ] && [ "$LOOPS" -ge "${BWD_TEST_LOOPS:-3}" ] && break
        if [ -n "$BWD_TEST" ]; then sleep 1; else sleep 60; fi
        _was=$VERIFY_WHY
        verify
        if [ "$VERIFIED" = 1 ]; then
            log "verified: $VERIFY_WHY soc=$TX_SOC hv=$TX_HVSOC soh=$TX_SOH"; NEED_SESSION=verified
        elif [ "$VERIFY_WHY" != "$_was" ]; then
            log "still not verified: $VERIFY_WHY (was $_was)"
        fi
        LAST_TICK=$(now); continue
    fi

    T=$(now)
    DISP=$(display_state)
    [ "$PREV_DISP" != off ] && [ "$DISP" = off ] && OFF_T=$T
    if [ "$PREV_DISP" = off ] && [ "$DISP" != off ] && [ -z "$NEED_SESSION" ]; then
        # a short stop (screen off for less than min_off_s) continues the same drive
        _off=$((T - OFF_T))
        if [ "$CLOCK_OK" != 1 ] || [ "$OFF_T" -le 0 ] || [ "$_off" -ge "$MIN_OFF" ]; then
            NEED_SESSION=display_wake
        else
            log "short stop: screen off ${_off}s, same drive"
        fi
    fi
    if [ "$CLOCK_OK" = 1 ] && [ $((T - LAST_TICK)) -ge "$GAP" ]; then
        _gap=$((T - LAST_TICK))
        [ -z "$NEED_SESSION" ] && NEED_SESSION="resume_after_${_gap}s"
    fi

    cur_interval "$T"; _took=""
    if [ -n "$NEED_SESSION" ] && [ "$DISP" != off ]; then
        _took=1
        session_start "$NEED_SESSION"
        NEED_SESSION=""
    elif [ "$DISP" != off ] && [ $((T - LAST_SAMPLE)) -ge "$CUR_INT" ]; then
        _took=1
        sample; tally12; bms_take
        append sample "$S_RAW" "$S_PCT10"
        LAST_SAMPLE=$T
        if [ "$S_PCT10" -gt 0 ]; then
            # the drive started without a level, or it had gone missing: start from this one
            if reading_back || [ "$SESS_P" -le 0 ] 2>/dev/null; then NEED_SESSION=reading_back
            else
                live_check
                put "$STATE/last" "$(now) $S_PCT10"; write_status ok; panel_refresh
            fi
        else
            miss_tick
            [ -n "$GONE" ] && { write_status relearning; panel_refresh; }
        fi
    fi
    [ "$DISP" = off ] && { MISS_U=""; live_clear; }   # switched off, also for a short stop: nothing is compared across it

    # the head unit awake with the car off (it wakes itself while parked, or for a door,
    # a remote command, a charge): one reading, logged as "wake", never a drive
    if [ "$DISP" = off ] && [ -z "$HMGAPI" ] && [ -n "$TX_BCM_IGN" ]; then
        if [ "$(screen_state)" != off ]; then
            if [ -z "$IN_WAKE" ]; then
                IN_WAKE=1; WAKES=$((WAKES + 1))
                # the status keeps the last drive's reading: the app's current drive is
                # the status's session start up to its "updated" reading
                _sp=$S_PCT10; _sr=$S_RAW
                sample; bms_take; read_boot
                append wake "$S_RAW" "$S_PCT10"
                LAST_WAKE="$(now) $S_PCT10 ${BOOT_MODE:-unknown}"
                log "awake with the car off${BOOT_MODE:+ (start: $BOOT_MODE)}: 12V $(fmt10 "$S_PCT10")%, not a drive"
                S_PCT10=$_sp; S_RAW=$_sr
            fi
        else
            IN_WAKE=""
        fi
    else
        IN_WAKE=""
    fi
    [ "$DISP" != off ] && bms_take
    [ "$DISP" != "$PREV_DISP" ] && log "display $PREV_DISP -> $DISP"
    PREV_DISP=$DISP
    if [ -n "$_took" ]; then LAST_TICK=$(now); else LAST_TICK=$T; fi   # a sample or a new drive can take a while, the rest doesn't
    LOOPS=$((LOOPS + 1))
    [ -n "$BWD_TEST" ] && [ "$LOOPS" -ge "${BWD_TEST_LOOPS:-3}" ] && break
    sleep "$POLL"
done
exit 0
