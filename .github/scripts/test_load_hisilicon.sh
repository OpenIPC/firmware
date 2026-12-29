#!/bin/sh
# Regression test for load_hisilicon's os_mem_size derivation.
#
# Catches #2059: kernel cmdline mem=NM was unconditionally accepted as the
# OS/MMZ split, which broke V4+CMA boards where bootargs pass mem=<totalmem>
# (with the MMZ chunk CMA-reserved within it). Result: os_mem_size=mem_total,
# the existing "[ os_mem >= total ]" guard tripped, script exited before any
# insmod, every camera came up with empty lsmod.
#
# Two-part check:
#   Part 1 — logic test: synthetic harness reproducing the post-fix code.
#            Exercises the parsing rules directly; independent of script files.
#   Part 2 — drift test: every general/package/hisilicon-osdrv-*/.../load_hisilicon
#            must contain the validation block. If someone reverts the fix in any
#            family the drift test fails immediately.
#
# Lightweight: pure shell, no QEMU, runs in a few seconds.

set -eu

fail=0
ok()   { echo "ok   $*"; }
bad()  { echo "FAIL $*"; fail=$((fail + 1)); }
T()    { local exp="$1" act="$2" desc="$3"
         if [ "$exp" = "$act" ]; then ok "$desc"; else bad "$desc -- want '$exp', got '$act'"; fi; }

# ----- Part 1: parsing logic -----
# Mirrors the post-fix block in every load_hisilicon. Any divergence here
# (vs the scripts) is caught by Part 2.
parse_os_mem() {
    cmdline="$1"; mem_total="$2"; osmem_env="$3"
    os_mem_size=$(printf '%s' "$cmdline" | awk 'BEGIN{RS=" "} /^mem=[0-9]+M/{gsub(/^mem=|M.*$/,""); print; exit}')
    if [ -n "$os_mem_size" ] && [ "$os_mem_size" -ge "$mem_total" ]; then
        os_mem_size=""
    fi
    if [ -z "$os_mem_size" ]; then
        os_mem_size="$osmem_env"
    fi
    : "${os_mem_size:=32}"
    printf '%s\n' "$os_mem_size"
}

echo "=== Part 1: os_mem_size derivation logic ==="
# The bug case: V4+CMA cmdline passes mem=<totalmem>. Pre-fix this set
# os_mem_size=128, mem_total=128, then the load_hisilicon guard "[ os_mem
# >= total ]" exited the whole script. Post-fix the validation block
# discards the cmdline value and falls through to the osmem env (32).
T 32 "$(parse_os_mem 'mem=128M mmz_allocator=cma mmz=anonymous,0,0x42000000,96M' 128 32)" \
   "V4+CMA mem=128M, totalmem=128M → fall through to osmem env (#2059)"

# Legacy split: cmdline mem= is strictly less than totalmem, signaling
# a real OS/MMZ split. Use the cmdline value as authoritative.
T 96 "$(parse_os_mem 'mem=96M mmz_allocator=hisi mmz=anonymous,0,0x46000000,32M' 128 32)" \
   "legacy mem=96M, totalmem=128M → use cmdline 96 (PR #2039 intent)"

# No mem= at all — fall back to env.
T 32 "$(parse_os_mem 'console=ttyAMA0,115200 root=/dev/mtdblock3' 64 32)" \
   "no cmdline mem= → fall back to osmem env"

# Neither cmdline nor env — script default of 32.
T 32 "$(parse_os_mem '' 64 '')" \
   "no cmdline mem=, no env → default 32"

# Misconfigured cmdline (mem= over total). Still fall through to env to
# avoid the >= guard later in the script killing the boot.
T 64 "$(parse_os_mem 'mem=256M' 128 64)" \
   "mem=256M > totalmem=128 → fall through (avoid guard)"

# Edge: mem= equals totalmem-1 (legitimate split with 1M for MMZ — silly
# but valid). Should still use cmdline.
T 127 "$(parse_os_mem 'mem=127M' 128 32)" \
   "mem=127M, totalmem=128M → use cmdline 127"

# ----- Part 2: every hisilicon-osdrv-* script contains the validation -----
echo
echo "=== Part 2: validation block present in every load_hisilicon ==="
needle='if \[ -n "\$os_mem_size" \] && \[ "\$os_mem_size" -ge "\$mem_total" \]; then'
scripts=$(find general/package -name 'load_hisilicon' -path '*hisilicon-osdrv-*' | sort)

if [ -z "$scripts" ]; then
    bad "no hisilicon-osdrv-*/files/script/load_hisilicon found — repo layout changed?"
else
    count=$(printf '%s\n' "$scripts" | wc -l)
    echo "scanning $count load_hisilicon copies"
    for s in $scripts; do
        family=$(printf '%s\n' "$s" | sed 's|.*hisilicon-osdrv-||; s|/.*||')
        if grep -qE "$needle" "$s"; then
            ok "$family: validation block present"
        else
            bad "$family: validation block MISSING — fix from #2060 was reverted or not applied"
        fi
    done
fi

# ----- Part 3: hi3516cv100 detection retries the other sensor clocks -----
# #1352: a JXH22 does not answer at the 37.125 MHz the detection probe runs
# at, ipctool then names a TechPoint "TPffff" from the all-ones reads, and
# that name was saved for good. detect_sensor() probes again at 24 and 27 MHz
# when the first answer is not a name insert_sns can load. The functions are
# taken from the script itself, with ipcinfo and devmem stubbed: the stub
# sensor answers only at the clock it is given.
echo
echo "=== Part 3: hi3516cv100 detection clock retry (#1352) ==="
cv100=general/package/hisilicon-osdrv-hi3516cv100/files/script/load_hisilicon
fn() { sed -n "/^$1() {/,/^}/p" "$cv100"; }
# A case label line, once comments are dropped and "\" continuations joined.
labels() { fn "$1" | sed 's/#.*//' | sed -e ':a' -e '/\\$/N; s/\\\n//; ta' |
           grep -E '^[[:space:]]*[a-z0-9_|[:space:]]+\)[[:space:]]*$' |
           tr -d ' \t)' | tr '|' '\n' | sort -u; }
if [ "$(labels insert_sns)" = "$(labels sensor_known)" ]; then
    ok "cv100: sensor_known lists exactly insert_sns's case arms"
else
    bad "cv100: sensor_known and insert_sns disagree: $(labels insert_sns | tr '\n' ' ') vs $(labels sensor_known | tr '\n' ' ')"
fi

eval "$(fn sensor_known)"
eval "$(fn detect_sensor)"
devmem() { clock=$3; writes=$((writes + 1)); }
sleep()  { :; }
logger() { :; }
# Prints what detect_sensor returned and how many clock writes it made, so a
# first-probe hit that still touched the clock fails the test.
probe() {   # $1: what answers at 37.125 MHz, $2: the clock the sensor needs, $3: its name
    at37="$1"; want="$2"; name="$3"; clock=0x6; writes=0
    ipcinfo() { if [ "$clock" = "$want" ]; then echo "$name"; else echo "$at37"; fi; }
    # Not $(detect_sensor): a subshell would keep the write count to itself.
    detect_sensor > "$probe_out"
    echo "$(cat "$probe_out") writes=$writes"
}
probe_out=$(mktemp)
trap 'rm -f "$probe_out"' EXIT
T "jxh22 writes=1"  "$(probe tpffff 0x1 jxh22)"  "JXH22 silent at 37.125 MHz -> found at 24 MHz, one clock write (#1352)"
T "sc1135 writes=2" "$(probe ''     0x5 sc1135)" "nothing at 37.125 MHz -> found at 27 MHz, two clock writes"
T "imx122 writes=0" "$(probe imx122 0x6 imx122)" "IMX122 answers the first probe -> kept, no clock write"
T " writes=2"       "$(probe tpffff 0x9 jxh22)"  "no clock helps -> nothing, so the phantom tpffff is never saved"

# ----- Part 4: hi3519dv500 second sensor from the environment -----
# A sensor on SENSOR1 can be named by `fw_setenv sensor1 <name>` when it needs
# another master clock than SENSOR0's; it sets the second port's sensor type
# for open_sys_config and muxes I2C5. Without it, the port follows SENSOR0 and
# the pads are left to majestic. The functions are taken from
# the script itself, with fw_printenv and devmem stubbed.
echo
echo "=== Part 4: hi3519dv500 SENSOR1 from the environment ==="
dv500=general/package/hisilicon-osdrv-hi3519dv500/files/script/load_hisilicon
fn5() { sed -n "/^$1() {/,/^}/p" "$dv500"; }
eval "$(fn5 sensor1_from_env)"
eval "$(fn5 sensor1_pinmux)"
devmem() { pinmux="$pinmux $1=$3"; }
sensor1() {   # $1: the sensor1 env value, $2: -sensor1 given (1) or not (0)
    env1="$1"; SNS_SET1="$2"; SNS_TYPE1=${3:-sc450ai}; pinmux=""
    fw_printenv() { [ -n "$env1" ] && echo "$env1"; }
    sensor1_from_env
    [ "$SNS_SET1" -eq 0 ] && SNS_TYPE1=os04a10   # what SENSOR0 resolved to
    sensor1_pinmux
    echo "$SNS_TYPE1$pinmux"
}
T "os08a20 0x0EFF0024=0x1752 0x0EFF0028=0x1752" "$(sensor1 os08a20 0)" \
   "sensor1=os08a20 in the environment -> SNS_TYPE1 os08a20, I2C5 muxed"
T "os04a10" "$(sensor1 '' 0)" \
   "no sensor1 -> SNS_TYPE1 follows SENSOR0, SPI1 pins left alone"
T "imx515 0x0EFF0024=0x1752 0x0EFF0028=0x1752" "$(sensor1 os08a20 1 imx515)" \
   "-sensor1 given -> it wins over the environment, I2C5 muxed"

# ----- Part 5: hi3519dv500 re-detects a swapped sensor -----
# The sensors on this board are detachable, so the saved `sensor` variable is
# checked against the bus on every boot: what answers wins and is saved when it
# differs, the saved name stands when nothing answers, and -sensor0 skips the
# probe. resolve_sensor is taken from the script itself, with the environment,
# the probe and the module loading stubbed; probes and writes are counted.
echo
echo "=== Part 5: hi3519dv500 sensor re-detected every boot ==="
eval "$(fn5 resolve_sensor)"
insert_detect() { :; }
remove_detect() { :; }
probe_log=$(mktemp)
trap 'rm -f "$probe_out" "$probe_log"' EXIT
# Not "saved"/"detected": resolve_sensor declares those local, and the stubs
# run inside it. The probe runs in $(...), so it counts into a file.
resolve() {   # $1: saved `sensor`, $2: what answers, $3: SENSOR on entry, $4: -sensor0 given
    env_sensor="$1"; on_bus="$2"; SENSOR="$3"; SNS_SET0=${4:-0}; writes=""
    : > "$probe_log"
    fw_printenv() { [ -n "$env_sensor" ] && echo "$env_sensor"; }
    fw_setenv() { writes="$writes $1=${2:-}"; }
    ipcinfo() { echo x >> "$probe_log"; echo "$on_bus"; }
    resolve_sensor > /dev/null
    echo "$SENSOR probes=$(wc -l < "$probe_log") writes=${writes# }"
}
T "os04a10 probes=1 writes=" "$(resolve os04a10 os04a10 os04a10)" \
   "saved sensor still fitted -> kept, nothing written"
T "os08a10 probes=1 writes=sensor=os08a10" "$(resolve os04a10 os08a10 os04a10)" \
   "sensor swapped -> the one that answers wins and is saved"
T "os04a10 probes=1 writes=" "$(resolve os04a10 '' os04a10)" \
   "nothing answers -> the saved name stands, nothing written"
T "unknown probes=1 writes=" "$(resolve '' '' '')" \
   "nothing saved, nothing answers -> unknown, never saved"
T "os04a10 probes=1 writes=sensor= sensor=os04a10" "$(resolve unknown os04a10 unknown)" \
   "a saved 'unknown' is dropped and the probe's answer saved (#2428)"
T "imx515 probes=0 writes=" "$(resolve os04a10 os08a10 imx515 1)" \
   "-sensor0 given -> taken as given, no probe"

# ----- Part 6: hi3519dv500 video output follows the HDMI bridge -----
# BT.1120 is muxed and the VO modules loaded only when the LT8618SXB answers on
# I2C7 (chip ID 0x17 0x02), or when `vo_intf` in the environment names an
# interface; `none` turns video output off. A bus where nothing answers at
# 0x39 gets no writes, and another chip there gets back what was in the two
# registers the probe wrote. A bridge driver that does not load is reported.
# The functions are taken from the script itself, with the I2C tools, devmem,
# the environment, logger and modprobe stubbed.
echo
echo "=== Part 6: hi3519dv500 video output follows the HDMI bridge ==="
eval "$(fn5 hdmi_bridge_present)"
eval "$(fn5 resolve_vo)"
eval "$(fn5 vo_sys_config_arg)"
eval "$(fn5 insert_vo)"
devmem() { :; }
# 0x39 is modelled as a register file: the ID registers and 0xff/0xee, which
# start at 0x5a/0x3c so a write that is not undone shows.
vo() {   # $1: vo_intf in the environment, $2: chip ID at 0x39 ("" = no ACK), $3: bridge driver fails
    env_vo="$1"; at39="$2"; drv_fails="${3:-0}"; VO_INTF=""; i2c_writes=0; loaded=""; logged=""
    reg_ff=0x5a; reg_ee=0x3c
    fw_printenv() { [ -n "$env_vo" ] && echo "$env_vo"; }
    i2cget() {
        [ -n "$at39" ] || return 1
        case $4 in 0x00) echo "${at39% *}" ;; 0x01) echo "${at39#* }" ;;
            0xff) echo "$reg_ff" ;; 0xee) echo "$reg_ee" ;; esac
    }
    i2cset() {
        i2c_writes=$((i2c_writes + 1))
        case $4 in 0xff) reg_ff=$5 ;; 0xee) reg_ee=$5 ;; esac
    }
    # The bridge driver is loaded inside $(...), to keep what modprobe says,
    # so loads are counted into a file.
    : > "$probe_log"
    modprobe() {
        printf ' %s' "$1" >> "$probe_log"
        [ "$1" = open_lt8618sx ] && [ "$drv_fails" = 1 ] && { echo "no such device" >&2; return 1; }
        return 0
    }
    logger() { case "$*" in *daemon.err*) logged=err ;; esac; }
    resolve_vo
    insert_vo
    loaded=$(cat "$probe_log")
    echo "[$(vo_sys_config_arg)] writes=$i2c_writes regs=$reg_ff/$reg_ee loaded=${loaded# }${logged:+ logged=$logged}"
}
T "[vo_intf=bt1120] writes=2 regs=0x80/0x01 loaded=open_vo_dev open_vo open_lt8618sx" "$(vo '' '0x17 0x02')" \
   "bridge answers -> BT.1120, VO and the bridge driver loaded"
T "[] writes=0 regs=0x5a/0x3c loaded=" "$(vo '' '')" \
   "nothing at 0x39 -> no VO, and nothing written to the bus"
T "[] writes=4 regs=0x5a/0x3c loaded=" "$(vo '' '0x55 0x01')" \
   "another chip at 0x39 -> not the bridge, no VO, its registers put back"
T "[vo_intf=bt1120] writes=2 regs=0x80/0x01 loaded=open_vo_dev open_vo open_lt8618sx logged=err" "$(vo '' '0x17 0x02' 1)" \
   "bridge driver fails to load -> reported, the boot goes on"
T "[] writes=0 regs=0x5a/0x3c loaded=" "$(vo none '0x17 0x02')" \
   "vo_intf=none -> no VO even with the bridge, no probe"
T "[vo_intf=mipi_tx] writes=0 regs=0x5a/0x3c loaded=open_vo_dev open_vo open_mipi_tx" "$(vo mipi_tx '')" \
   "vo_intf=mipi_tx -> taken as given, MIPI TX loaded, no probe"


# ----- Part 7: hi3520dv200 analog decoder -----
# The NVP6134 is probed by loading its driver ("ID OK" in dmesg). A Xiongmai
# DVR holds it in reset on GPIO1_2, so when nothing answers the pin is
# released and the chip probed again; when still nothing answers, the pin is
# put back as it was (its function, direction and level: on an NVR it is
# TEMPER_DQ). A chip found gets VI_ADC_CLK at 27 MHz. On a vigil image
# (vigild in it) vigil drives the chip itself: the driver the probe loaded is
# taken out again and no vendor decoder driver stays loaded; elsewhere the
# NVP6134's driver is loaded again at the chip's clock, or the NVP6114's
# when there is no NVP6134. The functions are taken from the script itself,
# with insmod, rmmod, dmesg, devmem, sleep and the vigild test stubbed.
echo
echo "=== Part 7: hi3520dv200 analog decoder ==="
dv200=general/package/hisilicon-osdrv-hi3520dv200/files/script/load_hisilicon
fn7() { sed -n "/^$1() {/,/^}/p" "$dv200"; }
eval "$(fn7 nvp6134_found)"
eval "$(fn7 nvp6134_clock)"
eval "$(fn7 nvp6134_release)"
eval "$(fn7 load_decoder)"
grep -q '^	\[ -x /usr/bin/vigild \]$' "$dv200" \
    && ok "a vigil image is one with vigild" || bad "a vigil image is one with vigild"
dec() {   # $1: vigil | -; $2: when the chip answers: now | reset | never
    vigil="$1"; when="$2"; ids=0; mods=""
    # The pin starts as an NVR leaves it (another function, an input); the
    # clock as 8D1 sets it. (r_lvl, not lvl: load_decoder keeps its own.)
    r_mux=0x00000001; r_dir=0x000000C0; r_crg=0x5520FF02; reset=0; r_lvl=0; clk=-
    # devmem and dmesg run inside $(...), so state lives in a file.
    put() { printf '%s %s %s %s %s %s\n' "$r_mux" "$r_dir" "$r_crg" "$reset" "$r_lvl" "$clk" > "$probe_log"; }
    st() { read -r r_mux r_dir r_crg reset r_lvl clk < "$probe_log"; }
    put
    vigil_image() { [ "$vigil" = vigil ]; }
    devmem() {
        st
        if [ $# -eq 2 ]; then
            case $1 in 0x200f00c0) echo "$r_mux" ;; 0x20160400) echo "$r_dir" ;; 0x2003002c) echo "$r_crg" ;;
                0x20160010) printf '0x%08X\n' $((r_lvl ? 4 : 0)) ;; esac
            return
        fi
        case $1 in 0x200f00c0) r_mux=$3 ;; 0x20160400) r_dir=$3 ;; 0x2003002c) r_crg=$3 ;;
            0x20160010) r_lvl=$((($3 & 4) != 0))
                # The chip leaves reset at the clock it has then.
                [ "$r_lvl" = 1 ] && [ "$reset" = 0 ] && { reset=1; clk=$(((r_crg >> 18) & 3)); } ;;
        esac
        put
    }
    dmesg() { i=0; while [ $i -lt "$ids" ]; do echo "Device (0x60) ID OK... 90"; i=$((i + 1)); done; }
    insmod() {
        mods="$mods $1"
        st
        case $1 in nvp6134_ex.ko)
            [ "$when" = now ] || { [ "$when" = reset ] && [ "$reset" = 1 ]; } && ids=$((ids + 1)) ;;
        esac
        return 0
    }
    rmmod() { mods="$mods -$1"; return 0; }
    sleep() { :; }
    load_decoder
    st
    printf 'mods=%s mux=%s dir=%s crg=%s lvl=%s clk_at_reset=%s\n' "${mods# }" "$r_mux" \
        "$(printf 0x%x "$r_dir")" "$(printf 0x%x "$r_crg")" "$r_lvl" "$clk"
}
P="nvp6134_ex.ko -open_nvp6134_ex"
T "mods=gpioi2c.ko $P mux=0x00000001 dir=0xc0 crg=0x5524ff02 lvl=0 clk_at_reset=-" "$(dec vigil now)" \
   "vigil, NVP6134 answers -> 27 MHz, the probe's driver taken out, GPIO1_2 untouched"
T "mods=gpioi2c.ko $P $P mux=0 dir=0xc4 crg=0x5524ff02 lvl=1 clk_at_reset=0" "$(dec vigil reset)" \
   "vigil, NVP6134 in reset -> released, 27 MHz, no vendor driver left loaded"
T "mods=gpioi2c.ko $P $P mux=0x00000001 dir=0xc0 crg=0x5520ff02 lvl=0 clk_at_reset=0" "$(dec vigil never)" \
   "vigil, no decoder (an NVR) -> GPIO1_2 put back as it was, no NVP6114 driver, the clock untouched"
T "mods=gpioi2c.ko $P nvp6134_ex.ko mux=0x00000001 dir=0xc0 crg=0x5524ff02 lvl=0 clk_at_reset=-" "$(dec - now)" \
   "no vigil, NVP6134 answers -> 27 MHz, its driver again, GPIO1_2 untouched"
T "mods=gpioi2c.ko $P $P nvp6134_ex.ko mux=0 dir=0xc4 crg=0x5524ff02 lvl=1 clk_at_reset=0" "$(dec - reset)" \
   "no vigil, NVP6134 in reset -> released, 27 MHz, its driver again"
T "mods=gpioi2c.ko $P $P nvp6114_ex.ko mux=0x00000001 dir=0xc0 crg=0x5520ff02 lvl=0 clk_at_reset=0" "$(dec - never)" \
   "no vigil, no NVP6134 -> GPIO1_2 put back, the NVP6114's driver, the clock untouched"


# ----- Part 8: hi3521a analog decoder reset -----
# A Xiongmai DVR holds its decoder in reset on a GPIO (GPIO9_3 on the
# AHB7004T-MH-V2, its pad shared with I2S2_MCLK; GPIO12_3 on the
# AHB7008T-MH-V2), and the chip answers nothing on I2C until the line goes
# high. Only when no decoder answers, each line in turn is pulsed and held
# high, and a line after which none answers is put back as it was (pad
# function, direction, level). ad_reset= names the board's line instead, or
# none. The functions are the script's own, with devmem, i2ctransfer,
# fw_printenv and usleep stubbed.
echo
echo "=== Part 8: hi3521a analog decoder reset ==="
a21=general/package/hisilicon-osdrv-hi3521a/files/script/load_hisilicon
fn8() { sed -n "/^$1() {/,/^}/p" "$a21"; }
AD_TYPE=nvp6124
eval "$(fn8 is_num)"
eval "$(fn8 i2c0_pads)"
eval "$(fn8 i2c0_answers)"
eval "$(fn8 ad_bus)"
eval "$(fn8 ad_answers)"
eval "$(fn8 release_line)"
eval "$(fn8 release_ad)"
grep -q '^	release_ad$' "$a21" && ok "insert_ko releases the decoder" || bad "insert_ko releases the decoder"
rst() {   # $1: where the chip's reset is: none (answers) | 9_3 | 12_3 | 9_3gpio (on the
         # crossed bus) | absent; $2: ad_reset; $3: ad_type (nvp6124)
    s_line="$1"; s_env="$2"; AD_TYPE=${3:-nvp6124}
    # The pads as the demo pinmux leaves them: I2S2_MCLK, both GPIOs inputs, low.
    printf '%s\n' "2 0 0 0 0" > "$probe_log"
    devmem() {
        read -r s_mux s_d9 s_l9 s_d12 s_l12 < "$probe_log"
        a=$(($1))
        if [ $# -eq 2 ]; then
            case $a in $((0x120F00AC))) echo "$s_mux" ;; $((0x121E0400))) echo "$s_d9" ;;
                $((0x120F00E0))|$((0x120F00E4))) echo 1 ;;
                $((0x121E0020))) echo "$((s_l9 ? 8 : 0))" ;; $((0x12210400))) echo "$s_d12" ;;
                $((0x12210020))) echo "$((s_l12 ? 8 : 0))" ;; *) echo "unexpected read $1" >&2 ;; esac
            return
        fi
        case $a in $((0x120F00AC))) s_mux=$(($3)) ;; $((0x121E0400))) s_d9=$(($3)) ;;
            $((0x120F00E0))|$((0x120F00E4))) ;;
            $((0x121E0020))) s_l9=$((($3 & 8) != 0)) ;; $((0x12210400))) s_d12=$(($3)) ;;
            $((0x12210020))) s_l12=$((($3 & 8) != 0)) ;; *) echo "unexpected write $1" >&2 ;; esac
        printf '%s\n' "$s_mux $s_d9 $s_l9 $s_d12 $s_l12" > "$probe_log"
    }
    s_up9() {
        read -r s_mux s_d9 s_l9 s_d12 s_l12 < "$probe_log"
        [ "$s_mux" = 0 ] && [ $((s_d9 & 8)) -ne 0 ] && [ "$s_l9" = 1 ]
    }
    i2ctransfer() {
        read -r s_mux s_d9 s_l9 s_d12 s_l12 < "$probe_log"
        case $s_line in
        none) return 0 ;;
        9_3gpio) return 1 ;;
        9_3) [ "$s_mux" = 0 ] && [ $((s_d9 & 8)) -ne 0 ] && [ "$s_l9" = 1 ] ;;
        12_3) [ $((s_d12 & 8)) -ne 0 ] && [ "$s_l12" = 1 ] ;;
        *) return 1 ;;
        esac
    }
    fw_printenv() { case $1 in -n) [ "$2" = ad_reset ] && [ -n "$s_env" ] && echo "$s_env" ;; esac; }
    # Part 9 drives the GPIO bus itself; here a decoder on the crossed bus
    # answers there once its reset (GPIO9_3) is let go
    gpio_answers() { [ "$s_line" = 9_3gpio ] && [ "$1:$2:$3" = 12:6:7 ] && s_up9; }
    usleep() { :; }
    loaded=""
    modprobe() { loaded="$*"; }
    release_ad >/dev/null
    ad_attach >/dev/null
    read -r s_mux s_d9 s_l9 s_d12 s_l12 < "$probe_log"
    echo "mux=$s_mux 9_3=$((s_d9 & 8 ? 1 : 0))/$s_l9 12_3=$((s_d12 & 8 ? 1 : 0))/$s_l12${loaded:+ [$loaded]}"
}
eval "$(fn8 ad_attach)"
T "mux=2 9_3=0/0 12_3=0/0" "$(rst none '')" "a decoder answers -> no pad touched"
T "mux=0 9_3=1/1 12_3=0/0" "$(rst 9_3 '')" "reset on GPIO9_3 (AHB7004T) -> pad to the GPIO, high; GPIO12_3 untouched"
T "mux=2 9_3=0/0 12_3=1/1" "$(rst 12_3 '')" "reset on GPIO12_3 (AHB7008T) -> GPIO9_3 tried and put back, GPIO12_3 high"
T "mux=2 9_3=0/0 12_3=0/0" "$(rst absent '')" "no decoder (an NVR) -> both lines put back as they were"
T "mux=2 9_3=0/0 12_3=0/0" "$(rst 9_3 none)" "ad_reset=none -> no pad touched"
T "mux=2 9_3=0/0 12_3=0/0" "$(rst 9_3 12_3)" "ad_reset=12_3 -> only that line tried, put back when nothing answers"
T "mux=0 9_3=1/1 12_3=0/0 [open_gpioi2c gpio_bank=12 scl=6 sda=7]" "$(rst 9_3gpio '')" \
   "held in reset on GPIO9_3 and on the crossed bus (AHB7004T) -> released, then gpioi2c on that bus"
T "mux=2 9_3=0/0 12_3=0/0" "$(rst 9_3 '' none)" "ad_type=none (an NVR) -> no line pulsed, no bus probed"
T "mux=2 9_3=0/0 12_3=0/0" "$(rst 9_3 09_3)" "ad_reset=09_3 -> refused (no octal), nothing touched"

# ----- Part 9: hi3521a decoder on bit-banged GPIOs -----
# Xiongmai's AHB7004T-MH-V2 has its decoder's clock on GPIO12_6 and data on
# GPIO12_7, the I2C0 pads crossed, so only a bit-banging driver reaches it.
# gpio_answers is checked against a small I2C chip modelled on the bank's
# PL061 registers (direction 0x400, masked data at mask << 2): it decodes a
# START, eight address bits and the ACK from the writes and pulls SDA low
# for its own address. ad_bus then picks the bus; ad_attach loads gpioi2c
# with those pins and gives the pads to the GPIOs.
echo
echo "=== Part 9: hi3521a decoder on bit-banged GPIOs ==="
eval "$(fn8 gpio_answers)"
eval "$(fn8 ad_attach)"
grep -q '^	ad_attach$' "$a21" && ok "insert_ko attaches the decoder's bus" || bad "insert_ko attaches the decoder's bus"
bb() {   # $1: chip address (8-bit) or none; $2: its SCL bit; $3: its SDA bit; $4: ad_i2c;
         # $5: 1 when gpioi2c fails to load; $6: 1 when SDA is held low
    c_addr=$1; c_scl=$2; c_sda=$3; s_env=$4; c_fail=${5:-0}; c_stuck=${6:-0}
    # dir lvl mux_e0 mux_e4 scl sda bits nbits ack state(0 idle,1 addr,2 ackphase)
    printf '%s\n' "0x10 0x1c 1 1 1 1 0 0 0 0" > "$probe_log"
    devmem() {
        read -r g_dir g_lvl m0 m1 p_scl p_sda bits nb s_k st < "$probe_log"
        s_a=$(($1))
        s_b=$((0x12210000))
        if [ $# -eq 2 ]; then
            case $s_a in
            $((0x120F00E0))) echo "$m0" ;; $((0x120F00E4))) echo "$m1" ;;
            $((s_b + 0x400))) echo "$g_dir" ;;
            $((s_b + 0x3fc))) echo "$g_lvl" ;;
            *)  s_m=$(( (s_a - s_b) >> 2 ))
                # an input reads the line: high (pull-up) unless the chip
                # pulls it; an output reads what is driven
                s_v=$(( ((g_lvl & g_dir) | ~g_dir) & s_m ))
                # the chip drives SDA low in the ACK clock when it was addressed
                { [ "$st" = 2 ] || [ "$st" = 3 ]; } && [ "$s_k" = 1 ] && s_v=$((s_v & ~(1 << c_sda)))
                [ "$c_stuck" = 1 ] && s_v=$((s_v & ~(1 << c_sda)))
                echo "$s_v" ;;
            esac
            return
        fi
        case $s_a in
        $((0x120F00E0))) m0=$(($3)) ;; $((0x120F00E4))) m1=$(($3)) ;;
        $((s_b + 0x400))) g_dir=$(($3)) ;;
        *)  s_m=$(( (s_a - s_b) >> 2 )); g_lvl=$(( (g_lvl & ~s_m) | ($3 & s_m) )) ;;
        esac
        # on the I2C0 pads (bits 6 and 7) the chip sees the lines only once
        # they are GPIOs
        if [ "$c_addr" != none ] && { [ $(( (1 << c_scl) | (1 << c_sda) )) != 192 ] ||
            { [ "$m0" = 0 ] && [ "$m1" = 0 ]; }; }; then
            n_scl=$(( (g_lvl >> c_scl) & 1 )); n_sda=$(( (g_lvl >> c_sda) & 1 ))
            if [ "$p_scl" = 1 ] && [ "$n_scl" = 1 ] && [ "$p_sda" = 1 ] && [ "$n_sda" = 0 ]; then
                st=1; bits=0; nb=0; s_k=0	# START
            elif [ "$p_scl" = 0 ] && [ "$n_scl" = 1 ]; then
                if [ "$st" = 1 ]; then
                    bits=$(( (bits << 1) | n_sda )); nb=$((nb + 1))
                    if [ "$nb" = 8 ]; then st=2; [ $((bits)) = $((c_addr)) ] && s_k=1; fi
                elif [ "$st" = 2 ]; then st=3; fi
            elif [ "$p_scl" = 1 ] && [ "$n_scl" = 0 ] && [ "$st" = 3 ]; then
                st=0; s_k=0
            fi
            p_scl=$n_scl; p_sda=$n_sda
        fi
        printf '%s\n' "$g_dir $g_lvl $m0 $m1 $p_scl $p_sda $bits $nb $s_k $st" > "$probe_log"
    }
    i2ctransfer() { return 1; }
    fw_printenv() { case $1 in -n) [ "$2" = ad_i2c ] && [ -n "$s_env" ] && echo "$s_env" ;; esac; }
    loaded=""; failed=""
    modprobe() { [ "$c_fail" = 1 ] && return 1; loaded="$*"; }
    AD_TYPE=nvp6124
    ad_attach >/dev/null
    read -r g_dir g_lvl m0 m1 _ < "$probe_log"
    echo "load=[$loaded] pads=$m0/$m1 dir=$(printf 0x%x $g_dir) lvl=$(printf 0x%x $g_lvl)${failed:+ failed:$failed}"
}
T "load=[open_gpioi2c gpio_bank=12 scl=6 sda=7] pads=0/0 dir=0x10 lvl=0x1c" "$(bb 0x60 6 7 '')" \
   "NVP6114A on GPIO12_6 SCL / GPIO12_7 SDA (AHB7004T) -> gpioi2c with those pins, pads to GPIO"
T "load=[open_gpioi2c gpio_bank=12 scl=6 sda=7] pads=0/0 dir=0x10 lvl=0x1c" "$(bb 0x62 6 7 '')" \
   "a decoder at 0x62 there -> found the same way"
T "load=[] pads=1/1 dir=0x10 lvl=0x1c" "$(bb none 6 7 '')" \
   "no decoder anywhere (an NVR) -> nothing loaded, pads and GPIO12 as they were"
T "load=[] pads=1/1 dir=0x10 lvl=0x1c" "$(bb 0x60 7 6 '')" \
   "a decoder on the pads the SoC's way round -> left to the I2C0 controller"
T "load=[open_gpioi2c gpio_bank=12 scl=7 sda=6] pads=0/0 dir=0x10 lvl=0x1c" "$(bb 0x60 7 6 gpio:12:7:6)" \
   "ad_i2c=gpio:12:7:6 -> that bus, found there"
T "load=[] pads=1/1 dir=0x10 lvl=0x1c" "$(bb 0x60 6 7 i2c0)" \
   "ad_i2c=i2c0 -> the GPIO bus not tried"
T "load=[] pads=1/1 dir=0x10 lvl=0x1c" "$(bb none 6 7 '' 0 1)" \
   "SDA held low by something else -> not taken for an ACK, nothing loaded"
T "load=[] pads=1/1 dir=0x10 lvl=0x1c failed: open_gpioi2c" "$(bb 0x60 6 7 '' 1)" \
   "gpioi2c fails to load -> reported, the pads back to I2C0"
T "load=[open_gpioi2c gpio_bank=12 scl=2 sda=3] pads=1/1 dir=0x10 lvl=0x1c" "$(bb 0x60 2 3 gpio:12:2:3)" \
   "ad_i2c=gpio:12:2:3 -> other GPIO12 pins; the I2C0 pads not remuxed"
T "load=[] pads=1/1 dir=0x10 lvl=0x1c" "$(bb 0x60 6 7 gpio:-1:6:7)" \
   "ad_i2c=gpio:-1:6:7 -> refused"
grep -q 'rmmod open_gpioi2c' "$a21" && ok "remove_ad unloads gpioi2c" || bad "remove_ad unloads gpioi2c"

# ----- neo: modules of the running kernel -----
# neo boards run Linux 7.0. hi3516av200_neo's loader changed to the vendor
# kernel's /lib/modules/3.18.20, where every insmod failed: no video at all.
echo "=== loaders of neo boards use the running kernel's modules ==="
neo_loaders=0
for pkg in $(sed -n 's/^BR2_PACKAGE_\(HISILICON_OSDRV_[A-Z0-9]*\)=y$/\1/p' \
        br-ext-chip-hisilicon/configs/*_neo_defconfig | sort -u | tr 'A-Z_' 'a-z-'); do
    l="general/package/$pkg/files/script/load_hisilicon"
    [ -f "$l" ] || continue
    neo_loaders=$((neo_loaders + 1))
    if grep -v '^[[:space:]]*#' "$l" | grep -q '/lib/modules/[0-9]'; then
        bad "$pkg: load_hisilicon names a kernel version; use \$(uname -r)"
    else
        ok "$pkg: no fixed kernel version"
    fi
done
[ "$neo_loaders" -gt 0 ] || bad "found no loader of a neo board"

# The sensor search has to unload what it loaded before the full set goes in.
grep -q '^CONFIG_MODULE_UNLOAD=y' br-ext-chip-hisilicon/board/hi3519v101/hi3516av200.neo.config \
    && ok "hi3516av200_neo can unload modules after the sensor search" \
    || bad "hi3516av200_neo needs CONFIG_MODULE_UNLOAD"

echo
if [ "$fail" -eq 0 ]; then
    echo "All load_hisilicon regression checks passed."
    exit 0
else
    echo "$fail check(s) failed. See https://github.com/OpenIPC/firmware/issues/2059"
    exit 1
fi
