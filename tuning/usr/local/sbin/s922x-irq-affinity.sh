#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
#
# Pin high-rate I/O, GPU, and video-decoder IRQs off CPU0 (little Cortex-A53)
# onto the big Cortex-A73 cores (CPU2-CPU5, 2.208 GHz on Amlogic S922X-J).
#
# Targets:
#   - panfrost GPU (gpu / mmu / job)
#   - meson-vdec hardware video decoder (vdec / esparser / dos)
#   - Gigabit Ethernet (eth0 / stmmac / dwmac)
#   - USB 3.0 host controller (xhci / dwc3)
#
# Zero hardcoded IRQ numbers: discovers big cores via MIDR_EL1 (ARM Cortex-A73
# part 0xd09) or highest cpuinfo_max_freq cluster, and parses /proc/interrupts.
#
# Usage:
#   s922x-irq-affinity.sh [--apply|--status|--reset] [--dry-run]
#                         [--proc-root DIR] [--sys-root DIR]

set -euo pipefail

MODE="apply"
DRY_RUN=0
PROC_ROOT="/proc"
SYS_ROOT="/sys"

while [ $# -gt 0 ]; do
    case "$1" in
        --apply) MODE="apply"; shift ;;
        --status) MODE="status"; shift ;;
        --reset) MODE="reset"; shift ;;
        --dry-run) DRY_RUN=1; shift ;;
        --proc-root) PROC_ROOT="$2"; shift 2 ;;
        --sys-root) SYS_ROOT="$2"; shift 2 ;;
        -h|--help)
            sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            exit 2
            ;;
    esac
done

discover_big_cpus() {
    local a73_cpus=()
    local all_cpus=()
    local max_freq=0
    local cpu_dir cpu_id midr part freq

    for cpu_dir in "${SYS_ROOT}"/devices/system/cpu/cpu[0-9]*; do
        [ -d "${cpu_dir}" ] || continue
        cpu_id="${cpu_dir##*/cpu}"
        case "${cpu_id}" in
            ''|*[!0-9]*) continue ;;
        esac
        if [ -r "${cpu_dir}/online" ]; then
            if [ "$(cat "${cpu_dir}/online" 2>/dev/null || echo 1)" = "0" ]; then
                continue
            fi
        fi
        all_cpus+=("${cpu_id}")

        # Primary detection: ARM Cortex-A73 MIDR_EL1 part number 0xd09
        if [ -r "${cpu_dir}/regs/identification/midr_el1" ]; then
            midr=$(tr -d '[:space:]' < "${cpu_dir}/regs/identification/midr_el1")
            if [[ "${midr}" =~ ^0x[0-9a-fA-F]+$ ]]; then
                part=$(( (midr >> 4) & 0xfff ))
                if [ "${part}" -eq $((0xd09)) ]; then
                    a73_cpus+=("${cpu_id}")
                fi
            fi
        fi

        if [ -r "${cpu_dir}/cpufreq/cpuinfo_max_freq" ]; then
            freq=$(tr -d '[:space:]' < "${cpu_dir}/cpufreq/cpuinfo_max_freq")
            if [[ "${freq}" =~ ^[0-9]+$ ]] && [ "${freq}" -gt "${max_freq}" ]; then
                max_freq="${freq}"
            fi
        fi
    done

    if [ "${#a73_cpus[@]}" -gt 0 ]; then
        printf '%s\n' "${a73_cpus[@]}" | sort -n
        return 0
    fi

    # Fallback: highest-frequency CPU cluster when MIDR_EL1 is unavailable
    if [ "${max_freq}" -gt 0 ]; then
        local fast_cpus=()
        for cpu_id in "${all_cpus[@]}"; do
            local ffile="${SYS_ROOT}/devices/system/cpu/cpu${cpu_id}/cpufreq/cpuinfo_max_freq"
            if [ -r "${ffile}" ]; then
                freq=$(tr -d '[:space:]' < "${ffile}")
                if [ "${freq}" = "${max_freq}" ]; then
                    fast_cpus+=("${cpu_id}")
                fi
            fi
        done
        if [ "${#fast_cpus[@]}" -gt 0 ] && [ "${#fast_cpus[@]}" -lt "${#all_cpus[@]}" ]; then
            printf '%s\n' "${fast_cpus[@]}" | sort -n
            return 0
        fi
    fi

    return 1
}

discover_all_cpus_range() {
    local cpus=()
    local cpu_dir cpu_id
    for cpu_dir in "${SYS_ROOT}"/devices/system/cpu/cpu[0-9]*; do
        [ -d "${cpu_dir}" ] || continue
        cpu_id="${cpu_dir##*/cpu}"
        case "${cpu_id}" in
            ''|*[!0-9]*) continue ;;
        esac
        cpus+=("${cpu_id}")
    done
    if [ "${#cpus[@]}" -eq 0 ]; then
        echo "0"
        return 0
    fi
    local sorted
    sorted=$(printf '%s\n' "${cpus[@]}" | sort -n)
    local first last
    first=$(printf '%s\n' "${sorted}" | head -n1)
    last=$(printf '%s\n' "${sorted}" | tail -n1)
    echo "${first}-${last}"
}

classify_irq() {
    local desc="$1"
    local low
    low=$(printf '%s' "${desc}" | tr '[:upper:]' '[:lower:]')
    case "${low}" in
        *panfrost*|*ffe40000.gpu*|*mali*)
            echo "panfrost"
            return 0
            ;;
        *meson-vdec*|*amvdec*|*esparser*|*vdec*|*ff620000*)
            echo "meson-vdec"
            return 0
            ;;
        *eth[0-9]*|*end[0-9]*|*enp*|*stmmac*|*dwmac*|*ff3f0000.ethernet*)
            echo "eth0"
            return 0
            ;;
        *xhci*|*dwc3*|*ff500000.usb*)
            echo "xhci"
            return 0
            ;;
        *)
            return 1
            ;;
    esac
}

set_irq_cpu() {
    local irq="$1"
    local target_list="$2"
    local list_path="${PROC_ROOT}/irq/${irq}/smp_affinity_list"
    local mask_path="${PROC_ROOT}/irq/${irq}/smp_affinity"

    if [ "${DRY_RUN}" -eq 1 ]; then
        return 0
    fi

    if [ -w "${list_path}" ]; then
        printf '%s\n' "${target_list}" > "${list_path}"
        return 0
    fi

    # Fallback to hex bitmask when only smp_affinity exists
    if [[ "${target_list}" =~ ^[0-9]+$ ]] && [ -w "${mask_path}" ]; then
        printf '%x\n' $((1 << target_list)) > "${mask_path}"
        return 0
    fi

    return 1
}

read_irq_affinity() {
    local irq="$1"
    local list_path="${PROC_ROOT}/irq/${irq}/smp_affinity_list"
    if [ -r "${list_path}" ]; then
        tr -d '[:space:]' < "${list_path}"
    else
        echo "unknown"
    fi
}

if [ ! -r "${PROC_ROOT}/interrupts" ]; then
    echo "ERROR: cannot read ${PROC_ROOT}/interrupts" >&2
    exit 1
fi

BIG_CPUS=()
while IFS= read -r c; do
    [ -n "${c}" ] && BIG_CPUS+=("${c}")
done < <(discover_big_cpus || true)

if [ "${#BIG_CPUS[@]}" -eq 0 ]; then
    echo "s922x-irq-affinity: no distinct big Cortex-A73 cluster detected; nothing to change."
    exit 0
fi

ALL_RANGE=$(discover_all_cpus_range)
echo "s922x-irq-affinity: big cores=[${BIG_CPUS[*]}] all_range=${ALL_RANGE} mode=${MODE} dry_run=${DRY_RUN}"

# Parse /proc/interrupts for matching hardware IRQs.
# Spread IRQs round-robin across BIG_CPUS so panfrost (job/mmu/gpu), meson-vdec,
# eth0 (stmmac), and xhci do not contend on a single A73 core.
RR_IDX=0
MATCHED=0
UPDATED=0

while IFS= read -r line; do
    # Match lines starting with optional whitespace + numeric IRQ + colon
    if [[ ! "${line}" =~ ^[[:space:]]*([0-9]+):(.*)$ ]]; then
        continue
    fi
    irq="${BASH_REMATCH[1]}"
    rest="${BASH_REMATCH[2]}"

    class=""
    if ! class=$(classify_irq "${rest}"); then
        continue
    fi
    MATCHED=$((MATCHED + 1))

    # Extract trailing handler name for concise logs
    desc=$(printf '%s' "${rest}" | awk '{print $NF}')
    cur=$(read_irq_affinity "${irq}")

    case "${MODE}" in
        status)
            printf '  IRQ %-4s %-11s %-24s affinity=%s\n' "${irq}" "[${class}]" "${desc}" "${cur}"
            ;;
        apply)
            target_cpu="${BIG_CPUS[$((RR_IDX % ${#BIG_CPUS[@]}))]}"
            RR_IDX=$((RR_IDX + 1))
            if set_irq_cpu "${irq}" "${target_cpu}"; then
                printf '  IRQ %-4s %-11s %-24s %s -> cpu%s\n' "${irq}" "[${class}]" "${desc}" "${cur}" "${target_cpu}"
                UPDATED=$((UPDATED + 1))
            else
                printf '  IRQ %-4s %-11s %-24s SKIP (unable to write affinity)\n' "${irq}" "[${class}]" "${desc}" >&2
            fi
            ;;
        reset)
            if set_irq_cpu "${irq}" "${ALL_RANGE}"; then
                printf '  IRQ %-4s %-11s %-24s %s -> %s\n' "${irq}" "[${class}]" "${desc}" "${cur}" "${ALL_RANGE}"
                UPDATED=$((UPDATED + 1))
            else
                printf '  IRQ %-4s %-11s %-24s SKIP (unable to write affinity)\n' "${irq}" "[${class}]" "${desc}" >&2
            fi
            ;;
    esac
done < "${PROC_ROOT}/interrupts"

echo "s922x-irq-affinity: matched=${MATCHED} updated=${UPDATED}"
