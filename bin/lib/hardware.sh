#!/usr/bin/env bash
# Sourced. Hardware traits of a machine, and the parts of
# config/hardware-rules.txt that fail on it.

declare -gA HW=()

hw_detect() {
  local vendor family flags lvl dev class
  vendor="$(awk -F': ' '/^vendor_id/ {print $2; exit}' /proc/cpuinfo)"
  family="$(awk -F': ' '/^cpu family/ {print $2; exit}' /proc/cpuinfo)"
  flags=" $(awk -F': ' '/^flags/ {print $2; exit}' /proc/cpuinfo) "
  HW[intel_cpu]=0; HW[amd_cpu]=0
  case "$vendor" in
    GenuineIntel) HW[intel_cpu]=1 ;;
    AuthenticAMD) HW[amd_cpu]=1 ;;
  esac

  # The dynamic loader reports which x86-64 levels this CPU supports; this is
  # the same test CachyOS's own repository installer uses.
  HW[isa]=v1
  for lvl in v4 v3 v2; do
    if /lib/ld-linux-x86-64.so.2 --help 2>/dev/null | grep "x86-64-$lvl (supported, searched)" >/dev/null; then
      HW[isa]=$lvl
      break
    fi
  done
  # Zen 4 and Zen 5: family 25+ with AVX-512.
  HW[znver4]=0
  if [[ ${HW[amd_cpu]} == 1 && "${family:-0}" -ge 25 && "$flags" == *" avx512f "* ]]; then
    HW[znver4]=1
  fi

  HW[nvidia]=0; HW[intel_gpu]=0; HW[amd_gpu]=0
  for dev in /sys/bus/pci/devices/*; do
    class="$(cat "$dev/class" 2>/dev/null)"
    [[ "$class" == 0x03* ]] || continue
    case "$(cat "$dev/vendor" 2>/dev/null)" in
      0x10de) HW[nvidia]=1 ;;
      0x8086) HW[intel_gpu]=1 ;;
      0x1002) HW[amd_gpu]=1 ;;
    esac
  done

  HW[laptop]=0
  compgen -G '/sys/class/power_supply/BAT*' >/dev/null && HW[laptop]=1
  HW[model]="$(cat /sys/class/dmi/id/sys_vendor /sys/class/dmi/id/product_name 2>/dev/null | paste -sd' ')"
  hw_derive
}

# key=value lines; overrides whatever hw_detect found.
hw_load_profile() {
  local file="$1" key value
  [[ -f "$file" ]] || die "hardware profile not found: $file"
  while IFS='=' read -r key value; do
    [[ -z "$key" || "$key" == \#* ]] && continue
    HW[$key]="$value"
  done <"$file"
  hw_derive
}

hw_derive() {
  HW[hybrid]=0
  [[ ${HW[intel_gpu]:-0} == 1 && ${HW[nvidia]:-0} == 1 ]] && HW[hybrid]=1
  return 0
}

hw_write() {
  local key
  for key in "${!HW[@]}"; do
    printf '%s=%s\n' "$key" "${HW[$key]}"
  done | sort
}

hw_holds() {
  [[ "$1" != never && "${HW[$1]:-0}" == 1 ]]
}

# Rules of one kind whose condition fails on this machine, condition dropped.
# ~ becomes the given home directory.
hw_failing() {
  local kind="$1" home="$2" cond k rest
  while read -r cond k rest; do
    [[ -z "$cond" || "$cond" == \#* || "$k" != "$kind" ]] && continue
    hw_holds "$cond" && continue
    # shellcheck disable=SC2088 # a literal ~ from the config file
    [[ "$rest" == "~/"* ]] && rest="$home/${rest#\~/}"
    printf '%s\n' "$rest"
  done <"$HW_RULES"
}

# Split a package list into the packages to install and the ones the rules
# skip on this machine.
hw_split_packages() {
  local list="$1" keep="$2" skip="$3" regex
  regex="$(hw_failing pkg "" | paste -sd'|')"
  if [[ -z "$regex" ]]; then
    cp "$list" "$keep"
    : >"$skip"
    return 0
  fi
  grep -Ev "^($regex)\$" "$list" >"$keep" || true
  grep -E "^($regex)\$" "$list" >"$skip" || true
}
