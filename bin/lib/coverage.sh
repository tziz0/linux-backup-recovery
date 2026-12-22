#!/usr/bin/env bash
# Sourced. The rows of config/coverage.txt as "kind<TAB>trait<TAB>path<TAB>regex",
# with ~ expanded to the given home directory and "-" for no trait.

coverage_rows() {
  local home="$1" kind rest trait path re
  while read -r kind rest; do
    trait=- re=""
    case "$kind" in
      keep|drop|ref|usr) path="$rest" ;;
      hw) read -r trait path <<<"$rest" ;;
      line) read -r trait path re <<<"$rest" ;;
      *) continue ;;
    esac
    # shellcheck disable=SC2088 # a literal ~ from the config file
    [[ "$path" == "~/"* ]] && path="$home/${path#\~/}"
    printf '%s\t%s\t%s\t%s\n' "$kind" "$trait" "$path" "$re"
  done <"$COVERAGE"
}
