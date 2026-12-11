#!/system/bin/sh
# ============================================================================
# PRIME GAMING — probe.sh (Phase 0, Master Prompt v3.0)
# Path (device):    /data/local/tmp/probe.sh
# Path (workspace): ~/workspace/gaming-module/probe/probe.sh
# Purpose:
#   Read-only hardware forensics probe for TECNO Spark 40 (KM5).
#   Discovers the real sysfs/proc nodes, governors, PPM/GED/FPSGO paths,
#   thermal zones, power rails, display and HiOS state that later phases
#   (daemon / tuning engine) may use — without assuming any of them.
#   Every path is probed (exists? readable?) and recorded as present or
#   absent. Nothing is hardcoded as "usually present".
# READ-ONLY:
#   This script only READS system state. It never writes to any sysfs,
#   proc or device node and never changes any setting. The ONLY writes it
#   performs are to its own output bundle directory (single OUT_DIR
#   variable below). Run it as root (KernelSU) so read-only nodes that
#   require root are visible; it still writes nothing to the system.
#   All stderr discards go through the single DEVNULL variable.
# Usage:
#   sh probe.sh idle              # phone idle, charger unplugged, HiOS game mode off
#   sh probe.sh game              # Free Fire Max running (30 s time-series)
#   sh probe.sh hios_on           # HiOS game mode ON, game running
#   sh probe.sh charging          # charger plugged in
#   sh probe.sh idle [OUT_BASE]   # optional custom bundle parent directory
# Output:
#   A bundle directory probe-<phase>-<timestamp>/ under OUT_BASE
#   (default /sdcard/Download/prime_game_turbo, fallbacks below),
#   one file per data source + MANIFEST.txt with per-source OK/N/A status.
# Reference:
#   PRIME GAMING Master Prompt v3.0 — audit-fix #1 (binary-independent,
#   timeout/base64 auto-detect, no prime_gamed dependency), #7 (overlay
#   opacity source), #8 (FPSGO dynamic resolution), #10 (units calibrated),
#   #13 (game phase: nice -n 19, /proc/<pid> stat/cgroup/cmdline only,
#   30 s time-series). Item 15 (OS Thermal IPC bridge) is a Phase 4
#   concern; this probe only records the sysfs thermal sources it needs.
#   No prime_gamed is needed; if it exists, its probe-json is OPTIONAL
#   and is NOT used here (bundle stays self-contained).
# Privacy (rule 7):
#   No IMEI, serial, Android ID, MAC, phone number, account, contact or
#   location is ever collected. getprop and settings dumps use an
#   allowlist / denylist filter (see collect_device, collect_hios).
# ============================================================================

PROBE_VERSION="probe.sh v1.0.0 (Phase 0, PRIME GAMING v3.0)"
MODID="prime_game_turbo"
GAME_PKG="com.dts.freefiremax"
SAMPLE_SECS=30
SAMPLE_INTERVAL=2
SAMPLE_COUNT=15

# --- globals (set during the run) -------------------------------------------
PHASE=""
OUT_BASE=""
OUT_DIR=""
DEVNULL=/dev/null
HAS_TIMEOUT=""
HAS_BASE64=""
HAS_BUSYBOX=""
HAS_TOYBOX=""
NICE_APPLIED="no"
OK_COUNT=0
NA_COUNT=0
BIG_FREQ_PATH=""
LITTLE_FREQ_PATH=""
GPU_FREQ_PATH=""
GAME_PID=""
HOT_ZONE=""
HOT_TEMP=""

# --- usage ------------------------------------------------------------------
usage() {
    echo "Usage: sh probe.sh idle|game|hios_on|charging [OUT_BASE]" >&2
    echo "  idle      phone idle, charger unplugged, HiOS game mode off" >&2
    echo "  game      Free Fire Max running (30 s time-series sampling)" >&2
    echo "  hios_on   HiOS game mode ON, game running" >&2
    echo "  charging  charger plugged in" >&2
    exit 2
}

# --- logging ----------------------------------------------------------------
log() {
    # log <text> — stdout only, never to the bundle
    printf '%s\n' "$1"
}

status_add() {
    # status_add <file> <OK|N/A> <detail> — appends one manifest line,
    # counts OK / N/A for the final summary. Bundle write goes through
    # the single OUT_DIR variable.
    printf '%-28s | %-3s | %s\n' "$1" "$2" "$3" >> "$OUT_DIR/MANIFEST.txt"
    if [ "$2" = "OK" ]; then
        OK_COUNT=$((OK_COUNT + 1))
    else
        NA_COUNT=$((NA_COUNT + 1))
    fi
}

manifest_add() {
    # manifest_add <text> — appends a free line to MANIFEST.txt
    printf '%s\n' "$1" >> "$OUT_DIR/MANIFEST.txt"
}

# --- read helpers (read-only) -----------------------------------------------
read_first() {
    # read_first <path> — prints the first line of a readable file, else empty
    if [ -r "$1" ]; then
        head -n 1 "$1" 2>"$DEVNULL"
    else
        printf ''
    fi
}

read_num() {
    # read_num <path> — prints the digits of the first line (or empty).
    # For non-negative numeric nodes (frequencies, temperatures, counts).
    if [ -r "$1" ]; then
        head -n 1 "$1" 2>"$DEVNULL" | tr -dc '0-9'
    else
        printf ''
    fi
}

show() {
    # show <path> <label> — prints "label: value" or "label: N/A (path)"
    v=$(read_first "$1")
    if [ -n "$v" ]; then
        printf '%s: %s\n' "$2" "$v"
    else
        printf '%s: N/A (%s missing or unreadable)\n' "$2" "$1"
    fi
}

run_t() {
    # run_t <secs> <command...> — run a command with timeout when available,
    # otherwise run it directly. Read-only commands only.
    secs=$1
    shift
    if [ -n "$HAS_TIMEOUT" ]; then
        timeout "$secs" "$@"
    else
        "$@"
    fi
}

# --- game process discovery (read-only: /proc/*/cmdline only) ---------------
find_game_pid() {
    # Sets GAME_PID (empty when the game is not running). Never ptrace,
    # never reads process memory — only /proc/<pid>/cmdline.
    GAME_PID=""
    for d in /proc/[0-9]*; do
        [ -d "$d" ] || continue
        pid=${d#/proc/}
        c=$(tr '\0' ' ' < "$d/cmdline" 2>"$DEVNULL")
        case "$c" in
            *"$GAME_PKG"*)
                GAME_PID=$pid
                return 0
                ;;
        esac
    done
    return 1
}

game_pid_alive() {
    # True (0) when GAME_PID is still the game process.
    [ -n "$GAME_PID" ] || return 1
    [ -d "/proc/$GAME_PID" ] || return 1
    c=$(tr '\0' ' ' < "/proc/$GAME_PID/cmdline" 2>"$DEVNULL")
    case "$c" in
        *"$GAME_PKG"*) return 0 ;;
        *) return 1 ;;
    esac
}

game_cpu_times() {
    # Prints "utime stime" of GAME_PID from /proc/<pid>/stat (fields after
    # the last ')'), or empty when unavailable. Read-only.
    s=$(cat "/proc/$GAME_PID/stat" 2>"$DEVNULL") || return 1
    rest=${s##*)}
    # rest fields: 1=state 2=ppid 3=pgrp 4=session 5=tty_nr 6=tpgid
    # 7=flags 8=minflt 9=cminflt 10=majflt 11=cmajflt 12=utime 13=stime
    set -- $rest
    printf '%s %s' "${12:-}" "${13:-}"
}

hottest_temp() {
    # Prints the highest thermal_zone temp (decidegree) found, or empty.
    best=""
    for z in /sys/class/thermal/thermal_zone*; do
        [ -d "$z" ] || continue
        t=$(read_num "$z/temp")
        case "$t" in
            ''|*[!0-9]*) continue ;;
        esac
        if [ -z "$best" ] || [ "$t" -gt "$best" ]; then
            best=$t
        fi
    done
    printf '%s' "$best"
}

upd_minmax() {
    # upd_minmax <value> <min_var> <max_var> — numeric min/max tracker.
    # Value is validated as digits-only first, so eval is safe here.
    v=$1
    case "$v" in
        ''|*[!0-9]*) return 0 ;;
    esac
    eval "cur_min=\$$2"
    eval "cur_max=\$$3"
    if [ -z "$cur_min" ] || [ "$v" -lt "$cur_min" ]; then
        eval "$2=$v"
    fi
    if [ -z "$cur_max" ] || [ "$v" -gt "$cur_max" ]; then
        eval "$3=$v"
    fi
}

# ============================================================================
# SECTION 00 — device identity (no private identifiers)
# ============================================================================
collect_device() {
    f="00-device.txt"
    {
        printf '== PRIME GAMING probe — device identity ==\n'
        printf 'probe: %s\n' "$PROBE_VERSION"
        printf 'phase: %s\n' "$PHASE"
        printf 'date: %s\n' "$(date '+%Y-%m-%d %H:%M:%S %Z' 2>"$DEVNULL")"
        printf 'uid: %s\n' "$(id -u 2>"$DEVNULL")"
        printf 'kernel: %s\n' "$(uname -r 2>"$DEVNULL")"
        printf 'arch: %s\n' "$(uname -m 2>"$DEVNULL")"
        printf 'uptime: %s\n' "$(read_first /proc/uptime)"
        if command -v getprop >/dev/null 2>&1; then
            printf '\n== getprop (allowlist only — no serial/IMEI/ID) ==\n'
            getprop 2>"$DEVNULL" | grep -E '^\[ro\.product\.(model|brand|device|board|manufacturer|name)\]|^\[ro\.hardware\]|^\[ro\.board\.platform\]|^\[ro\.build\.version\.(release|sdk|security_patch)\]|^\[ro\.product\.cpu\.abi\]|^\[ro\.build\.id\]|^\[ro\.build\.display\.id\]|^\[ro\.mediatek|^\[persist\.sys\.timezone\]|hios|tecno|transsion' || printf '(no matching properties)\n'
        else
            printf '\ngetprop: N/A (command not found)\n'
        fi
        printf '\n== root manager (directory presence, read-only) ==\n'
        if [ -d /data/adb/ksud ]; then printf 'KernelSU: /data/adb/ksud present\n'; else printf 'KernelSU: /data/adb/ksud absent\n'; fi
        if [ -d /data/adb/magisk ]; then printf 'Magisk: /data/adb/magisk present\n'; else printf 'Magisk: /data/adb/magisk absent\n'; fi
        if [ -d /data/adb/apd ]; then printf 'APatch: /data/adb/apd present\n'; else printf 'APatch: /data/adb/apd absent\n'; fi
        if [ -d "/data/adb/modules/$MODID" ]; then printf 'module dir: /data/adb/modules/%s present\n' "$MODID"; else printf 'module dir: /data/adb/modules/%s absent (expected in Phase 0)\n' "$MODID"; fi
    } > "$OUT_DIR/$f" 2>"$DEVNULL"
    status_add "$f" "OK" "device identity (allowlisted getprop only)"
}

# ============================================================================
# SECTION 01 — tool availability (audit-fix #1)
# ============================================================================
detect_tools() {
    if command -v timeout >/dev/null 2>&1; then HAS_TIMEOUT=1; else HAS_TIMEOUT=""; fi
    if command -v base64 >/dev/null 2>&1; then HAS_BASE64=1; else HAS_BASE64=""; fi
    if command -v busybox >/dev/null 2>&1; then HAS_BUSYBOX=1; else HAS_BUSYBOX=""; fi
    if command -v toybox >/dev/null 2>&1; then HAS_TOYBOX=1; else HAS_TOYBOX=""; fi
}

collect_tools() {
    f="01-tools.txt"
    {
        printf '== tool availability (audit-fix #1: auto-detect, degrade gracefully) ==\n'
        printf 'shell: %s\n' "$0"
        if [ -n "$HAS_BUSYBOX" ]; then printf 'busybox: yes (%s)\n' "$(command -v busybox)"; else printf 'busybox: no\n'; fi
        if [ -n "$HAS_TOYBOX" ]; then printf 'toybox: yes (%s)\n' "$(command -v toybox)"; else printf 'toybox: no\n'; fi
        if [ -n "$HAS_TIMEOUT" ]; then printf 'timeout: yes (dumpsys/pm calls are time-bounded)\n'; else printf 'timeout: no (commands run unbounded — note if a call hangs)\n'; fi
        if [ -n "$HAS_BASE64" ]; then printf 'base64: yes (reserved for offline bundle conversion)\n'; else printf 'base64: no (bundle stays plain text)\n'; fi
        printf 'nice (game phase): %s\n' "$NICE_APPLIED"
        for t in dumpsys settings getprop ps pidof nice su tar cat grep head tr cut id uname date sleep; do
            if command -v "$t" >/dev/null 2>&1; then
                printf '%s: yes\n' "$t"
            else
                printf '%s: no\n' "$t"
            fi
        done
        printf '\n== prime_gamed (OPTIONAL only — bundle must not need it) ==\n'
        if command -v prime_gamed >/dev/null 2>&1; then
            printf 'prime_gamed: found in PATH (probe-json NOT used — bundle is self-contained)\n'
        elif [ -x "/data/adb/modules/$MODID/bin/gamed" ]; then
            printf 'prime_gamed: found at /data/adb/modules/%s/bin/gamed (probe-json NOT used)\n' "$MODID"
        else
            printf 'prime_gamed: absent (expected in Phase 0 — bundle is self-contained)\n'
        fi
    } > "$OUT_DIR/$f" 2>"$DEVNULL"
    status_add "$f" "OK" "tool availability recorded"
}

# ============================================================================
# SECTION 02 — process list with SELinux domains
# ============================================================================
collect_ps() {
    f="02-ps-az.txt"
    run_t 20 ps -AZ > "$OUT_DIR/$f" 2>"$DEVNULL"
    rc=$?
    if [ $rc -eq 0 ] && [ -s "$OUT_DIR/$f" ]; then
        status_add "$f" "OK" "ps -AZ"
    else
        run_t 20 ps -A > "$OUT_DIR/$f" 2>"$DEVNULL"
        rc=$?
        if [ $rc -eq 0 ] && [ -s "$OUT_DIR/$f" ]; then
            status_add "$f" "OK" "ps -AZ unsupported, fell back to ps -A"
        else
            printf 'N/A: ps produced no output (exit=%s)\n' "$rc" > "$OUT_DIR/$f"
            status_add "$f" "N/A" "ps produced no output"
        fi
    fi
}

# ============================================================================
# SECTION 03 — SELinux state
# ============================================================================
collect_selinux() {
    f="03-selinux.txt"
    {
        printf '== SELinux ==\n'
        if command -v getenforce >/dev/null 2>&1; then
            printf 'getenforce: %s\n' "$(getenforce 2>"$DEVNULL")"
        else
            printf 'getenforce: N/A (command not found)\n'
        fi
        show /sys/fs/selinux/enforce "enforce flag (1=enforcing, 0=permissive)"
        printf 'own domain (/proc/self/attr/current): %s\n' "$(read_first /proc/self/attr/current)"
        if [ -d /sys/fs/selinux ]; then
            printf 'selinuxfs: present\n'
        else
            printf 'selinuxfs: N/A (/sys/fs/selinux absent)\n'
        fi
    } > "$OUT_DIR/$f" 2>"$DEVNULL"
    status_add "$f" "OK" "SELinux mode + own domain"
}

# ============================================================================
# SECTION 04 — cpufreq policies (CPU clusters, governors, frequencies)
# ============================================================================
collect_cpufreq() {
    f="04-cpufreq.txt"
    {
        printf '== CPU topology ==\n'
        show /sys/devices/system/cpu/present "present"
        show /sys/devices/system/cpu/possible "possible"
        show /sys/devices/system/cpu/online "online"
        show /sys/devices/system/cpu/offline "offline"
        printf '\n== cpufreq policies ==\n'
        found=""
        for pol in /sys/devices/system/cpu/cpufreq/policy*; do
            [ -d "$pol" ] || continue
            found="$found ${pol##*/}"
            printf '\n-- %s --\n' "$pol"
            show "$pol/related_cpus" "  related_cpus"
            show "$pol/scaling_available_governors" "  scaling_available_governors"
            show "$pol/scaling_governor" "  scaling_governor"
            show "$pol/scaling_available_frequencies" "  scaling_available_frequencies (kHz)"
            show "$pol/scaling_min_freq" "  scaling_min_freq (kHz)"
            show "$pol/scaling_max_freq" "  scaling_max_freq (kHz)"
            show "$pol/scaling_cur_freq" "  scaling_cur_freq (kHz)"
            show "$pol/cpuinfo_max_freq" "  cpuinfo_max_freq (kHz)"
            show "$pol/cpuinfo_min_freq" "  cpuinfo_min_freq (kHz)"
        done
        if [ -z "$found" ]; then
            printf 'N/A: no /sys/devices/system/cpu/cpufreq/policy* directory found\n'
        fi
    } > "$OUT_DIR/$f" 2>"$DEVNULL"
    # Remember big/little current-frequency paths for the time-series.
    if [ -r /sys/devices/system/cpu/cpufreq/policy6/scaling_cur_freq ]; then
        BIG_FREQ_PATH=/sys/devices/system/cpu/cpufreq/policy6/scaling_cur_freq
    else
        # Fall back to the highest-numbered policy as "big".
        for pol in /sys/devices/system/cpu/cpufreq/policy*; do
            [ -d "$pol" ] || continue
            BIG_FREQ_PATH="$pol/scaling_cur_freq"
        done
    fi
    if [ -r /sys/devices/system/cpu/cpufreq/policy0/scaling_cur_freq ]; then
        LITTLE_FREQ_PATH=/sys/devices/system/cpu/cpufreq/policy0/scaling_cur_freq
    else
        for pol in /sys/devices/system/cpu/cpufreq/policy*; do
            [ -d "$pol" ] || continue
            LITTLE_FREQ_PATH="$pol/scaling_cur_freq"
            break
        done
    fi
    if [ -n "$found" ]; then
        status_add "$f" "OK" "policies:$found (big=$BIG_FREQ_PATH little=$LITTLE_FREQ_PATH)"
    else
        status_add "$f" "N/A" "no cpufreq policies found"
    fi
}

# ============================================================================
# SECTION 05 — MediaTek PPM (/proc/ppm)
# ============================================================================
collect_ppm() {
    f="05-ppm.txt"
    {
        printf '== MediaTek PPM (/proc/ppm) ==\n'
        if [ -d /proc/ppm ]; then
            printf 'top level:\n'
            ls /proc/ppm 2>"$DEVNULL" || printf '(unreadable)\n'
            for sub in /proc/ppm/*; do
                if [ -f "$sub" ]; then
                    printf '\n== %s ==\n' "$sub"
                    cat "$sub" 2>"$DEVNULL" || printf '(unreadable)\n'
                fi
                if [ -d "$sub" ]; then
                    printf '\n== %s/ ==\n' "$sub"
                    ls "$sub" 2>"$DEVNULL" || printf '(unreadable)\n'
                    for leaf in "$sub"/*; do
                        [ -f "$leaf" ] || continue
                        printf '\n-- %s --\n' "$leaf"
                        cat "$leaf" 2>"$DEVNULL" || printf '(unreadable)\n'
                    done
                fi
            done
        else
            printf 'N/A: /proc/ppm not present (no MediaTek PPM interface found)\n'
        fi
    } > "$OUT_DIR/$f" 2>"$DEVNULL"
    if [ -d /proc/ppm ]; then
        status_add "$f" "OK" "/proc/ppm present"
    else
        status_add "$f" "N/A" "/proc/ppm absent"
    fi
}

# ============================================================================
# SECTION 06 — uclamp (top-app cgroup, read-only discovery)
# ============================================================================
collect_uclamp() {
    f="06-uclamp.txt"
    {
        printf '== uclamp (top-app / foreground cgroups, read-only) ==\n'
        printf 'Note: values are read, never written. Absent nodes are normal\n'
        printf 'on kernels without cgroup uclamp support.\n'
        for cand in /dev/cpuctl/top-app/cpu.uclamp.min /dev/cpuctl/top-app/cpu.uclamp.max /dev/cpuctl/foreground/cpu.uclamp.min /dev/cpuctl/foreground/cpu.uclamp.max /dev/cpuctl/cpu.uclamp.min /dev/cpuctl/cpu.uclamp.max /sys/fs/cgroup/top-app/cpu.uclamp.min /sys/fs/cgroup/top-app/cpu.uclamp.max /sys/fs/cgroup/cpu.uclamp.min /sys/fs/cgroup/cpu.uclamp.max; do
            show "$cand" "  $cand"
        done
        printf '\n== cgroup mounts ==\n'
        if [ -r /proc/mounts ]; then
            grep -E 'cgroup|cpuctl' /proc/mounts 2>"$DEVNULL" || printf '(no cgroup/cpuctl mounts listed)\n'
        else
            printf 'N/A: /proc/mounts unreadable\n'
        fi
        printf '\n== /dev/cpuctl listing ==\n'
        if [ -d /dev/cpuctl ]; then
            ls /dev/cpuctl 2>"$DEVNULL" || printf '(unreadable)\n'
        else
            printf 'N/A: /dev/cpuctl absent\n'
        fi
        printf '\n== game process cgroup (if running) ==\n'
        if find_game_pid; then
            show "/proc/$GAME_PID/cgroup" "  /proc/$GAME_PID/cgroup"
        else
            printf 'game not running (no %s process found)\n' "$GAME_PKG"
        fi
    } > "$OUT_DIR/$f" 2>"$DEVNULL"
    status_add "$f" "OK" "uclamp candidates probed (see file for present/absent)"
}

# ============================================================================
# SECTION 07 — GED (GPU) + devfreq
# ============================================================================
collect_ged() {
    f="07-ged-devfreq.txt"
    {
        printf '== GED (/sys/kernel/ged) ==\n'
        if [ -d /sys/kernel/ged ]; then
            ls /sys/kernel/ged 2>"$DEVNULL" || printf '(unreadable)\n'
            for leaf in /sys/kernel/ged/*; do
                [ -f "$leaf" ] || continue
                printf '\n-- %s --\n' "$leaf"
                cat "$leaf" 2>"$DEVNULL" || printf '(unreadable)\n'
            done
        else
            printf 'N/A: /sys/kernel/ged absent\n'
        fi
        printf '\n== GPU devfreq (/sys/class/devfreq) ==\n'
        if [ -d /sys/class/devfreq ]; then
            for dev in /sys/class/devfreq/*; do
                [ -d "$dev" ] || continue
                printf '\n-- %s --\n' "$dev"
                show "$dev/name" "  name"
                show "$dev/governor" "  governor"
                show "$dev/available_governors" "  available_governors"
                show "$dev/available_frequencies" "  available_frequencies (Hz)"
                show "$dev/cur_frequency" "  cur_frequency (Hz)"
                show "$dev/min_freq" "  min_freq (Hz)"
                show "$dev/max_freq" "  max_freq (Hz)"
            done
        else
            printf 'N/A: /sys/class/devfreq absent\n'
        fi
        printf '\n== /proc/gpufreq* ==\n'
        ls -d /proc/gpufreq* 2>"$DEVNULL" || printf 'N/A: no /proc/gpufreq* entry\n'
    } > "$OUT_DIR/$f" 2>"$DEVNULL"
    # Remember the GPU current-frequency path for the time-series:
    # first devfreq device whose name mentions gpu/mali/ged.
    GPU_FREQ_PATH=""
    if [ -d /sys/class/devfreq ]; then
        for dev in /sys/class/devfreq/*; do
            [ -d "$dev" ] || continue
            nm=$(read_first "$dev/name" | tr 'A-Z' 'a-z')
            case "$nm" in
                *gpu*|*mali*|*ged*)
                    if [ -r "$dev/cur_frequency" ]; then
                        GPU_FREQ_PATH="$dev/cur_frequency"
                        break
                    fi
                    ;;
            esac
        done
    fi
    if [ -d /sys/kernel/ged ] || [ -d /sys/class/devfreq ]; then
        status_add "$f" "OK" "ged/devfreq probed (gpu_freq_path=${GPU_FREQ_PATH:-none})"
    else
        status_add "$f" "N/A" "no GED and no devfreq found"
    fi
}

# ============================================================================
# SECTION 08 — FPSGO discovery (audit-fix #8: path varies by kernel)
# ============================================================================
collect_fpsgo() {
    f="08-fpsgo.txt"
    {
        printf '== FPSGO discovery (path varies by kernel — discovered at runtime) ==\n'
        found=""
        for cand in /sys/kernel/fpsgo /proc/fpsgo /sys/module/fpsgo /sys/kernel/mtk_fpsgo /sys/kernel/fpsgo_v2; do
            if [ -d "$cand" ]; then
                found="$found $cand"
                printf '\n== %s/ ==\n' "$cand"
                ls "$cand" 2>"$DEVNULL" || printf '(unreadable)\n'
            fi
        done
        printf '\n== name scan: /sys/kernel ==\n'
        ls /sys/kernel 2>"$DEVNULL" | grep -i 'fpsgo\|fps' || printf '(no fpsgo/fps entry under /sys/kernel)\n'
        printf '\n== name scan: /sys/module ==\n'
        ls /sys/module 2>"$DEVNULL" | grep -i 'fpsgo\|fps' || printf '(no fpsgo/fps entry under /sys/module)\n'
        printf '\n== name scan: /proc (top level) ==\n'
        ls /proc 2>"$DEVNULL" | grep -i 'fpsgo\|fps' || printf '(no fpsgo/fps entry under /proc)\n'
        if [ -z "$found" ]; then
            printf '\nN/A: no FPSGO directory found in any candidate path.\n'
            printf 'Later phases must fall back to SurfaceFlinger --latency.\n'
        fi
    } > "$OUT_DIR/$f" 2>"$DEVNULL"
    if [ -n "$found" ]; then
        status_add "$f" "OK" "FPSGO found:$found"
    else
        status_add "$f" "N/A" "no FPSGO path found (SurfaceFlinger fallback)"
    fi
}

# ============================================================================
# SECTION 09 — thermal zones + cooling devices + battery temp
# ============================================================================
collect_thermal() {
    f="09-thermal.txt"
    {
        printf '== thermal zones (temperatures in decidegree Celsius, /10 = degC) ==\n'
        if [ -d /sys/class/thermal ]; then
            HOT_ZONE=""
            HOT_TEMP=""
            for z in /sys/class/thermal/thermal_zone*; do
                [ -d "$z" ] || continue
                printf '\n-- %s --\n' "$z"
                show "$z/type" "  type"
                show "$z/temp" "  temp (decidegree C)"
                show "$z/mode" "  mode"
                i=0
                while [ $i -le 7 ]; do
                    if [ -r "$z/trip_point_${i}_temp" ]; then
                        show "$z/trip_point_${i}_temp" "  trip_point_${i}_temp (decidegree C)"
                        show "$z/trip_point_${i}_type" "  trip_point_${i}_type"
                    fi
                    i=$((i + 1))
                done
                t=$(read_num "$z/temp")
                case "$t" in
                    ''|*[!0-9]*) ;;
                    *)
                        if [ -z "$HOT_TEMP" ] || [ "$t" -gt "$HOT_TEMP" ]; then
                            HOT_TEMP=$t
                            HOT_ZONE=$z
                        fi
                        ;;
                esac
            done
            printf '\nhottest zone: %s = %s decidegree C\n' "${HOT_ZONE:-none}" "${HOT_TEMP:-N/A}"
        else
            printf 'N/A: /sys/class/thermal absent\n'
        fi
        printf '\n== cooling devices ==\n'
        if [ -d /sys/class/thermal ]; then
            for c in /sys/class/thermal/cooling_device*; do
                [ -d "$c" ] || continue
                printf '\n-- %s --\n' "$c"
                show "$c/type" "  type"
                show "$c/cur_state" "  cur_state"
                show "$c/max_state" "  max_state"
            done
        else
            printf 'N/A: /sys/class/thermal absent\n'
        fi
    } > "$OUT_DIR/$f" 2>"$DEVNULL"
    if [ -d /sys/class/thermal ]; then
        status_add "$f" "OK" "thermal zones scanned (hottest=${HOT_ZONE:-none} ${HOT_TEMP:-} decidegree)"
    else
        status_add "$f" "N/A" "/sys/class/thermal absent"
    fi
}

# ============================================================================
# SECTION 10 — power supply (battery current/voltage/charge; units noted)
# ============================================================================
collect_power() {
    f="10-power.txt"
    {
        printf '== power supply ==\n'
        printf 'Units: temp in decidegree C (/10 = degC); voltage_now in uV;\n'
        printf 'current_now in uA (negative = discharging); charge_counter in uAh;\n'
        printf 'capacity in percent. (audit-fix #10: units probe-calibrated.)\n'
        if [ -d /sys/class/power_supply ]; then
            ls /sys/class/power_supply 2>"$DEVNULL" || printf '(unreadable)\n'
            for ps in /sys/class/power_supply/*; do
                [ -d "$ps" ] || continue
                printf '\n-- %s --\n' "$ps"
                show "$ps/type" "  type"
                show "$ps/status" "  status"
                show "$ps/health" "  health"
                show "$ps/capacity" "  capacity (%)"
                show "$ps/temp" "  temp (decidegree C)"
                show "$ps/voltage_now" "  voltage_now (uV)"
                show "$ps/current_now" "  current_now (uA)"
                show "$ps/charge_counter" "  charge_counter (uAh)"
                show "$ps/cycle_count" "  cycle_count"
                show "$ps/technology" "  technology"
                show "$ps/present" "  present"
            done
        else
            printf 'N/A: /sys/class/power_supply absent\n'
        fi
        printf '\n== BMS (if present) ==\n'
        if [ -d /sys/class/power_supply/bms ]; then
            ls /sys/class/power_supply/bms 2>"$DEVNULL" || printf '(unreadable)\n'
        else
            printf 'N/A: no bms entry\n'
        fi
    } > "$OUT_DIR/$f" 2>"$DEVNULL"
    if [ -d /sys/class/power_supply ]; then
        status_add "$f" "OK" "power_supply scanned"
    else
        status_add "$f" "N/A" "/sys/class/power_supply absent"
    fi
}

# ============================================================================
# SECTION 11 — display (size, density, refresh, obscuring opacity)
# ============================================================================
collect_display() {
    f="11-display.txt"
    {
        printf '== display (read-only dumpsys; no window-manager writes) ==\n'
        if command -v dumpsys >/dev/null 2>&1; then
            printf '\n-- dumpsys display (first 300 lines) --\n'
            run_t 20 dumpsys display 2>"$DEVNULL" | head -n 300 || printf '(dumpsys display failed)\n'
            printf '\n-- maximum_obscuring_opacity_for_touch (dumpsys window) --\n'
            run_t 20 dumpsys window 2>"$DEVNULL" | grep -i -m 5 'maximum_obscuring_opacity_for_touch' || printf '(key not found in dumpsys window output)\n'
        else
            printf 'dumpsys: N/A (command not found)\n'
        fi
        printf '\n-- display-related settings (global, filtered) --\n'
        if command -v settings >/dev/null 2>&1; then
            run_t 20 settings list global 2>"$DEVNULL" | grep -i -E 'display|refresh|fps|peak_refresh|user_refresh|force.*fps|animator|window_animation' || printf '(no display-related global settings found)\n'
        else
            printf 'settings: N/A (command not found)\n'
        fi
        printf '\n-- framebuffer modes (/sys/class/graphics) --\n'
        if [ -d /sys/class/graphics ]; then
            ls /sys/class/graphics 2>"$DEVNULL" || printf '(unreadable)\n'
            for fb in /sys/class/graphics/fb*; do
                [ -d "$fb" ] || continue
                show "$fb/modes" "  $fb/modes"
                show "$fb/mode" "  $fb/mode"
            done
        else
            printf 'N/A: /sys/class/graphics absent\n'
        fi
    } > "$OUT_DIR/$f" 2>"$DEVNULL"
    if command -v dumpsys >/dev/null 2>&1; then
        status_add "$f" "OK" "dumpsys display + obscuring opacity probed"
    else
        status_add "$f" "N/A" "dumpsys not found"
    fi
}

# ============================================================================
# SECTION 12 — SurfaceFlinger (--list + --latency availability)
# ============================================================================
collect_sf() {
    f="12-surfaceflinger.txt"
    if command -v dumpsys >/dev/null 2>&1; then
        # Byte-capped (not line-capped): on some devices --list is ignored and
        # dumpsys falls back to a full state dump whose single lines can be
        # megabytes; head -n 200 once let such a dump grow a 1.2 GB file.
        # 100 KB is far more than a real --list (a few KB of layer names).
        run_t 15 dumpsys SurfaceFlinger --list 2>"$DEVNULL" | head -c 100000 > "$OUT_DIR/$f" 2>"$DEVNULL"
        if [ -s "$OUT_DIR/$f" ]; then
            {
                printf '\n-- game layer (match on %s) --\n' "$GAME_PKG"
                grep -i -F "$GAME_PKG" "$OUT_DIR/$f" || printf '(no layer name matches %s in the captured output)\n' "$GAME_PKG"
            } >> "$OUT_DIR/$f" 2>"$DEVNULL"
            status_add "$f" "OK" "SurfaceFlinger --list captured (byte-capped at 100 KB)"
        else
            printf 'N/A: dumpsys SurfaceFlinger --list produced no output\n' > "$OUT_DIR/$f"
            status_add "$f" "N/A" "--list produced no output"
        fi
        # --latency availability (usage text only, no layer argument).
        # Byte-capped like --list above (a single huge line must not grow the file).
        run_t 10 dumpsys SurfaceFlinger --latency 2>&1 | head -c 10000 > "$OUT_DIR/12-surfaceflinger-latency.txt" 2>"$DEVNULL"
        status_add "12-surfaceflinger-latency.txt" "OK" "--latency usage captured (flag availability)"
    else
        printf 'N/A: dumpsys not found\n' > "$OUT_DIR/$f"
        status_add "$f" "N/A" "dumpsys not found"
    fi
}

# ============================================================================
# SECTION 13 — power_app_cfg.xml (MediaTek power config, if present)
# ============================================================================
collect_powercfg() {
    f="13-power-app-cfg.txt"
    {
        printf '== power_app_cfg.xml (read-only copy when present) ==\n'
        found=""
        for cand in /vendor/etc/power_app_cfg.xml /system/etc/power_app_cfg.xml /product/etc/power_app_cfg.xml /odm/etc/power_app_cfg.xml /vendor/etc/power/power_app_cfg.xml; do
            if [ -r "$cand" ]; then
                found="$cand"
                printf '\n-- %s (first 200 lines) --\n' "$cand"
                head -n 200 "$cand" 2>"$DEVNULL" || printf '(unreadable)\n'
                break
            fi
        done
        if [ -z "$found" ]; then
            printf 'N/A: power_app_cfg.xml not found in any candidate path\n'
        fi
        printf '\n== powerhint.json (bonus, first 30 lines when present) ==\n'
        if [ -r /vendor/etc/powerhint.json ]; then
            head -n 30 /vendor/etc/powerhint.json 2>"$DEVNULL" || printf '(unreadable)\n'
        else
            printf 'N/A: /vendor/etc/powerhint.json absent\n'
        fi
    } > "$OUT_DIR/$f" 2>"$DEVNULL"
    if grep -q '^-- /' "$OUT_DIR/$f" 2>"$DEVNULL"; then
        status_add "$f" "OK" "power_app_cfg.xml found and copied"
    else
        status_add "$f" "N/A" "power_app_cfg.xml not found"
    fi
}

# ============================================================================
# SECTION 14 — HiOS packages + relevant settings (read-only, filtered)
# ============================================================================
collect_hios() {
    # Full filtered settings lists (privacy: android_id / password / token /
    # account keys are stripped before they reach the bundle).
    if command -v settings >/dev/null 2>&1; then
        for ns in global secure system; do
            run_t 20 settings list "$ns" 2>"$DEVNULL" | grep -v -i -E 'android_id|password|token|account|imei|serial|mac_address' > "$OUT_DIR/14-settings-$ns.txt" 2>"$DEVNULL"
            if [ -s "$OUT_DIR/14-settings-$ns.txt" ]; then
                status_add "14-settings-$ns.txt" "OK" "settings list $ns (filtered)"
            else
                printf 'N/A: settings list %s produced no output\n' "$ns" > "$OUT_DIR/14-settings-$ns.txt"
                status_add "14-settings-$ns.txt" "N/A" "settings list $ns empty"
            fi
        done
    else
        for ns in global secure system; do
            printf 'N/A: settings command not found\n' > "$OUT_DIR/14-settings-$ns.txt"
            status_add "14-settings-$ns.txt" "N/A" "settings command not found"
        done
    fi

    f="14-hios.txt"
    {
        printf '== HiOS / Transsion packages (pm list packages, filtered) ==\n'
        if command -v pm >/dev/null 2>&1; then
            run_t 30 pm list packages 2>"$DEVNULL" | grep -i -E 'tecno|transsion|hios|itel|infinix' || printf '(no tecno/transsion/hios/itel/infinix package found)\n'
            printf '\n== game-related packages ==\n'
            run_t 30 pm list packages 2>"$DEVNULL" | grep -i -E 'game|freefire|dts' || printf '(no game-related package found)\n'
        else
            printf 'pm: N/A (command not found)\n'
        fi
        printf '\n== game / display / freeform settings (from filtered lists) ==\n'
        for ns in global secure system; do
            printf '-- %s --\n' "$ns"
            if [ -r "$OUT_DIR/14-settings-$ns.txt" ]; then
                grep -i -E 'game|freeform|hios|display|refresh|fps|force_resizable|enable_freeform|game_mode|game_space|game_assistant' "$OUT_DIR/14-settings-$ns.txt" || printf '(no matching keys)\n'
            else
                printf '(settings list %s unavailable)\n' "$ns"
            fi
        done
        printf '\n== HiOS properties (getprop allowlist) ==\n'
        if command -v getprop >/dev/null 2>&1; then
            getprop 2>"$DEVNULL" | grep -i -E 'hios|tecno|transsion|ro\.transsion' || printf '(no HiOS/Transsion property found)\n'
        else
            printf 'getprop: N/A (command not found)\n'
        fi
    } > "$OUT_DIR/$f" 2>"$DEVNULL"
    status_add "$f" "OK" "HiOS packages + settings greps"
}

# ============================================================================
# SECTION 15 — game process (read-only: stat/status/cmdline/cgroup only)
# ============================================================================
collect_game_proc() {
    f="15-game-proc.txt"
    {
        printf '== game process (%s) ==\n' "$GAME_PKG"
        printf 'Note: stat/status/cmdline/cgroup only. Never ptrace, never memory.\n'
        if find_game_pid; then
            printf 'pid: %s\n' "$GAME_PID"
            printf '\n-- /proc/%s/cmdline --\n' "$GAME_PID"
            tr '\0' ' ' < "/proc/$GAME_PID/cmdline" 2>"$DEVNULL" || printf '(unreadable)\n'
            printf '\n'
            printf -- '-- /proc/%s/stat (utime/stime) --\n' "$GAME_PID"
            times=$(game_cpu_times)
            printf 'utime stime: %s\n' "${times:-N/A}"
            printf '\n-- /proc/%s/status (selected fields) --\n' "$GAME_PID"
            if [ -r "/proc/$GAME_PID/status" ]; then
                grep -E '^(Name|State|PPid|Uid|Gid|VmRSS|VmSize|Threads|Cpus_allowed_list|oom_score_adj):' "/proc/$GAME_PID/status" 2>"$DEVNULL" || printf '(fields not found)\n'
            else
                printf 'N/A: status unreadable\n'
            fi
            printf '\n-- /proc/%s/cgroup --\n' "$GAME_PID"
            if [ -r "/proc/$GAME_PID/cgroup" ]; then
                cat "/proc/$GAME_PID/cgroup" 2>"$DEVNULL" || printf '(unreadable)\n'
            else
                printf 'N/A: cgroup unreadable\n'
            fi
            printf '\n-- /proc/%s/sched (policy/prio, if readable) --\n' "$GAME_PID"
            if [ -r "/proc/$GAME_PID/sched" ]; then
                grep -E '^(policy|prio|se\.sum_exec_runtime|nr_switches)' "/proc/$GAME_PID/sched" 2>"$DEVNULL" | head -n 10 || printf '(fields not found)\n'
            else
                printf 'N/A: sched unreadable\n'
            fi
            printf '\n-- thread count --\n'
            if [ -d "/proc/$GAME_PID/task" ]; then
                printf 'threads: %s\n' "$(ls "/proc/$GAME_PID/task" 2>"$DEVNULL" | wc -l)"
            else
                printf 'N/A: task dir unreadable\n'
            fi
            printf '\n-- SELinux domain --\n'
            if [ -r "/proc/$GAME_PID/attr/current" ]; then
                cat "/proc/$GAME_PID/attr/current" 2>"$DEVNULL" || printf '(unreadable)\n'
                printf '\n'
            else
                printf 'N/A: attr/current unreadable\n'
            fi
        else
            printf 'game NOT running: no %s process found at probe time\n' "$GAME_PKG"
            printf '(run the game phase while Free Fire Max is in a match)\n'
        fi
    } > "$OUT_DIR/$f" 2>"$DEVNULL"
    if [ -n "$GAME_PID" ]; then
        status_add "$f" "OK" "game pid=$GAME_PID"
    else
        status_add "$f" "N/A" "game not running"
    fi
}

# ============================================================================
# SECTION 16 — game-phase time-series (audit-fix #13, nice -n 19)
# ============================================================================
collect_timeseries() {
    csv="$OUT_DIR/16-timeseries.csv"
    sum="$OUT_DIR/16-timeseries-summary.txt"
    printf 'ts,pid,utime,stime,big_khz,little_khz,gpu_khz,batt_deciC,hotspot_deciC,memavail_kb\n' > "$csv"
    log "Sampling for ${SAMPLE_SECS}s (every ${SAMPLE_INTERVAL}s, nice -n 19) — keep the game running."
    i=0
    min_big=""; max_big=""
    min_gpu=""; max_gpu=""
    min_batt=""; max_batt=""
    samples_with_game=0
    while [ $i -lt $SAMPLE_COUNT ]; do
        ts=$(date +%s 2>"$DEVNULL")
        if ! game_pid_alive; then
            find_game_pid
        fi
        if [ -n "$GAME_PID" ]; then
            samples_with_game=$((samples_with_game + 1))
            times=$(game_cpu_times)
            set -- $times
            utime=${1:-}
            stime=${2:-}
        else
            utime=""
            stime=""
        fi
        big=$(read_num "$BIG_FREQ_PATH")
        little=$(read_num "$LITTLE_FREQ_PATH")
        gpu=$(read_num "$GPU_FREQ_PATH")
        batt=$(read_num /sys/class/power_supply/battery/temp)
        hot=$(hottest_temp)
        mem=$(grep MemAvailable /proc/meminfo 2>"$DEVNULL" | tr -dc '0-9')
        printf '%s,%s,%s,%s,%s,%s,%s,%s,%s,%s\n' "$ts" "$GAME_PID" "$utime" "$stime" "$big" "$little" "$gpu" "$batt" "$hot" "$mem" >> "$csv"
        upd_minmax "$big" min_big max_big
        upd_minmax "$gpu" min_gpu max_gpu
        upd_minmax "$batt" min_batt max_batt
        i=$((i + 1))
        if [ $i -lt $SAMPLE_COUNT ]; then
            sleep "$SAMPLE_INTERVAL"
        fi
    done
    {
        printf '== time-series summary (%s samples over %ss) ==\n' "$SAMPLE_COUNT" "$SAMPLE_SECS"
        printf 'samples with game running: %s / %s\n' "$samples_with_game" "$SAMPLE_COUNT"
        printf 'big cluster freq (kHz): min=%s max=%s\n' "${min_big:-N/A}" "${max_big:-N/A}"
        printf 'GPU freq (Hz): min=%s max=%s\n' "${min_gpu:-N/A}" "${max_gpu:-N/A}"
        printf 'battery temp (decidegree C): min=%s max=%s\n' "${min_batt:-N/A}" "${max_batt:-N/A}"
        printf 'big freq path: %s\n' "${BIG_FREQ_PATH:-N/A}"
        printf 'GPU freq path: %s\n' "${GPU_FREQ_PATH:-N/A}"
        if [ "$samples_with_game" -lt "$SAMPLE_COUNT" ]; then
            printf 'NOTE: game was absent in some samples — rerun the game phase\n'
            printf 'while Free Fire Max is actively in a match for a clean series.\n'
        fi
    } > "$sum" 2>"$DEVNULL"
    status_add "16-timeseries.csv" "OK" "$SAMPLE_COUNT samples over ${SAMPLE_SECS}s (game in $samples_with_game)"
    status_add "16-timeseries-summary.txt" "OK" "min/max summary"
}

# ============================================================================
# MAIN FLOW
# ============================================================================
PHASE=${1:-}
OUT_BASE=${2:-}
case "$PHASE" in
    idle|game|hios_on|charging) ;;
    *) usage ;;
esac

# Game phase must run at the lowest priority (audit-fix #13). Re-exec the
# whole script under nice -n 19 once; the PROBE_NICED guard stops loops.
if [ "$PHASE" = "game" ] && [ -z "${PROBE_NICED:-}" ]; then
    if command -v nice >/dev/null 2>&1; then
        PROBE_NICED=1 exec nice -n 19 sh "$0" "$@"
        log "WARN: nice re-exec failed — game phase runs at normal priority"
    else
        log "WARN: 'nice' not found — game phase runs at normal priority"
    fi
fi
if [ "$PHASE" = "game" ] && [ -n "${PROBE_NICED:-}" ]; then
    NICE_APPLIED="yes (nice -n 19)"
fi

# Pick the first writable bundle parent. (Writes here are the bundle only.)
if [ -z "$OUT_BASE" ]; then
    for cand in /sdcard/Download/prime_game_turbo /data/local/tmp/prime_game_turbo /tmp/prime_game_turbo; do
        if mkdir -p "$cand" 2>"$DEVNULL"; then
            OUT_BASE=$cand
            break
        fi
    done
fi
if [ -z "$OUT_BASE" ]; then
    echo "ERROR: cannot create any output base directory" >&2
    exit 1
fi

TS=$(date +%Y%m%d-%H%M%S 2>"$DEVNULL")
OUT_DIR="$OUT_BASE/probe-$PHASE-$TS"
if ! mkdir -p "$OUT_DIR" 2>"$DEVNULL"; then
    echo "ERROR: cannot create bundle directory $OUT_DIR" >&2
    exit 1
fi

detect_tools

# Manifest header (written first; status lines append below it).
{
    printf 'PRIME GAMING probe — MANIFEST\n'
    printf 'probe: %s\n' "$PROBE_VERSION"
    printf 'phase: %s\n' "$PHASE"
    printf 'started: %s\n' "$(date '+%Y-%m-%d %H:%M:%S %Z' 2>"$DEVNULL")"
    printf 'bundle: %s\n' "$OUT_DIR"
    printf 'game: %s\n' "$GAME_PKG"
    printf 'tools: busybox=%s toybox=%s timeout=%s base64=%s nice=%s\n' \
        "${HAS_BUSYBOX:-no}" "${HAS_TOYBOX:-no}" "${HAS_TIMEOUT:-no}" "${HAS_BASE64:-no}" "$NICE_APPLIED"
    printf '\n-- per-source status (file | OK/N/A | detail) --\n'
} > "$OUT_DIR/MANIFEST.txt" 2>"$DEVNULL"

log "PRIME GAMING probe — phase: $PHASE"
log "Bundle: $OUT_DIR"

collect_device
collect_tools
collect_ps
collect_selinux
collect_cpufreq
collect_ppm
collect_uclamp
collect_ged
collect_fpsgo
collect_thermal
collect_power
collect_display
collect_sf
collect_powercfg
collect_hios
collect_game_proc

if [ "$PHASE" = "game" ]; then
    log "Switch to Free Fire Max NOW — sampling starts in 10 s. Play a match."
    sleep 10
    collect_timeseries
fi

# Manifest footer.
{
    printf '\n-- bundle files --\n'
    ls -l "$OUT_DIR" 2>"$DEVNULL"
    printf '\nended: %s\n' "$(date '+%Y-%m-%d %H:%M:%S %Z' 2>"$DEVNULL")"
    printf 'sources OK: %s, N/A: %s\n' "$OK_COUNT" "$NA_COUNT"
    printf 'READ-ONLY: no system state was modified; output bundle only.\n'
} >> "$OUT_DIR/MANIFEST.txt" 2>"$DEVNULL"

# Human-readable summary on stdout.
log ""
log "Probe done — phase: $PHASE"
log "Bundle: $OUT_DIR"
log "Sources OK: $OK_COUNT, N/A: $NA_COUNT"
log "CPU policies: big=${BIG_FREQ_PATH:-none} little=${LITTLE_FREQ_PATH:-none}"
log "GPU freq path: ${GPU_FREQ_PATH:-none}"
log "Game pid: ${GAME_PID:-not running}"
log "Hottest thermal zone: ${HOT_ZONE:-none} ${HOT_TEMP:-} decidegree C"
log "READ-ONLY: no system state was modified."
exit 0
