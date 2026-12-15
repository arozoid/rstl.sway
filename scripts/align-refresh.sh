#!/bin/sh

# ============================================================
# rstl.sway: align the refresh rate of active outputs
#
# Some games ask the compositor which display they are on and then use that
# output's refresh rate for presentation. With mixed-DPI dual monitors it is
# common for the two outputs to report slightly different rates (e.g. a laptop
# panel at 60.049 Hz and an HDMI monitor at 59.951 Hz). A game that gets the
# wrong rate presents at the wrong cadence and flickers.
#
# Sway can create a custom mode with an exact refresh rate, so lock every
# active output to one common rate. We try the rates the outputs already
# advertise, from the highest one the slowest output can still do downwards;
# a mode that a monitor rejects is rolled back before the next try. This keeps
# the change conservative (a 60 Hz panel never gets asked to run at 144 Hz)
# and leaves single-output setups untouched.
#
# Override: put a Hz value in local/refresh (e.g. "60") or set
# RSTL_REFRESH_HZ. An override is tried even when it is above an output's
# current rate.
# ============================================================

set -u

DOTFILES_DIR="$HOME/.config/rstl.sway"
# Tolerance in milli-Hz. Keep this at 1: a difference of even a few hundredths
# of a Hz is exactly the mismatch games get confused by.
TOL=1

target_override=""
[ -n "${RSTL_REFRESH_HZ:-}" ] && target_override=$RSTL_REFRESH_HZ
if [ -z "$target_override" ] && [ -r "$DOTFILES_DIR/local/refresh" ]; then
    target_override=$(sed -nE \
        's/^[[:space:]]*([0-9]+([.][0-9]+)?)[[:space:]]*Hz?[[:space:]]*$/\1/p' \
        "$DOTFILES_DIR/local/refresh" 2>/dev/null | head -n 1)
fi

data=$(swaymsg -t get_outputs -r 2>/dev/null) || exit 0
[ -n "$data" ] || exit 0
active=$(printf '%s\n' "$data" | jq -c \
    '[.[] | select(.active and .current_mode != null)]' 2>/dev/null) || exit 0
count=$(printf '%s\n' "$active" | jq 'length' 2>/dev/null) || exit 0
case "$count" in
    ''|0|1) exit 0 ;;   # nothing to align
esac

tmpdir="$(mktemp -d)"
trap 'rm -rf "$tmpdir"' EXIT
# Original modes, one "name<TAB>width<TAB>height<TAB>refresh(mHz)" line each.
printf '%s\n' "$active" | jq -r '
    .[] |
    [ .name,
      (.current_mode.width | tostring),
      (.current_mode.height | tostring),
      ((.current_mode.refresh // 0) | tostring) ] |
    @tsv
' > "$tmpdir/current"

hz_string() {
    awk -v r="$1" 'BEGIN {
        v = r / 1000
        if (v == int(v)) printf "%d", v
        else printf "%.3f", v
    }'
}

# True when all active outputs already report the same rate.
aligned() {
    awk -F '\t' -v tol="$TOL" '
        NR == 1 { lo = $4 + 0; hi = $4 + 0; next }
        { if ($4 + 0 < lo) lo = $4 + 0
          if ($4 + 0 > hi) hi = $4 + 0 }
        END { exit !(hi - lo <= tol) }
    ' "$tmpdir/current"
}

# Does this output have a native mode for this resolution/rate? Native modes
# are preferred; a custom mode is only used when no native match exists.
has_native_mode() {
    name=$1 w=$2 h=$3 target=$4
    printf '%s\n' "$active" | jq -e --arg n "$name" \
        --argjson w "$w" --argjson h "$h" \
        --argjson r "$target" --argjson tol "$TOL" '
        any(.[] | select(.name == $n) | .modes[]?;
            .width == $w and .height == $h and
            .refresh >= $r - $tol and .refresh <= $r + $tol)
    ' >/dev/null 2>&1
}

set_mode() {
    name=$1 w=$2 h=$3 refresh=$4
    hz=$(hz_string "$refresh")
    if has_native_mode "$name" "$w" "$h" "$refresh"; then
        swaymsg "output $name mode ${w}x${h}@${hz}Hz" >/dev/null 2>&1
    else
        swaymsg "output $name mode --custom ${w}x${h}@${hz}Hz" >/dev/null 2>&1
    fi
}

# Put every output back exactly where it started after a failed attempt.
restore() {
    while IFS="$(printf '\t')" read -r name w h refresh; do
        case "$name" in ''|*[!a-zA-Z0-9_-]*) continue ;; esac
        set_mode "$name" "$w" "$h" "$refresh" || true
    done < "$tmpdir/current"
}

# Try one common rate at every output's current resolution. Sway may return
# success for a custom mode the monitor actually ignored, so verify the result
# instead of trusting the command status.
apply_rate() {
    target=$1
    while IFS="$(printf '\t')" read -r name w h refresh; do
        case "$name" in ''|*[!a-zA-Z0-9_-]*) continue ;; esac
        [ "$w" -gt 0 ] && [ "$h" -gt 0 ] || continue
        set_mode "$name" "$w" "$h" "$target" || return 1
    done < "$tmpdir/current"

    swaymsg -t get_outputs -r 2>/dev/null | jq -r '
        .[] | select(.active and .current_mode != null) |
        [ .name,
          (.current_mode.width | tostring),
          (.current_mode.height | tostring),
          ((.current_mode.refresh // 0) | tostring) ] |
        @tsv
    ' > "$tmpdir/verify" || return 1

    awk -F '\t' -v target="$target" -v tol="$TOL" '
        NR == FNR { want[$1] = $2 "x" $3; next }
        {
            if (!($1 in want) || want[$1] != $2 "x" $3) bad = 1
            d = $4 - target; if (d < 0) d = -d
            if (d > tol) bad = 1
            seen[$1] = 1
        }
        END {
            if (bad) exit 1
            for (n in want) if (!(n in seen)) exit 1
            exit 0
        }
    ' "$tmpdir/current" "$tmpdir/verify"
}

if [ -n "$target_override" ]; then
    target=$(awk -v v="$target_override" 'BEGIN { printf "%d", v * 1000 + 0.5 }')
    candidates=$target
else
    aligned && exit 0
    # Slowest current output sets the ceiling: never ask a 60 Hz panel to do
    # 144 Hz just because another output can.
    cap=$(awk -F '\t' '
        NR == 1 || $4 + 0 < cap { cap = $4 + 0 }
        END { print cap }
    ' "$tmpdir/current")
    candidates=$(printf '%s\n' "$active" | jq -r --argjson cap "$cap" --argjson tol "$TOL" '
        [ .[] | .current_mode.refresh, (.modes[]?.refresh) ]
        | map(select(. != null and . >= 30000 and . <= $cap + $tol))
        | unique | reverse | .[]')
fi

for target in $candidates; do
    case "$target" in ''|*[!0-9]*) continue ;; esac
    [ "$target" -ge 20000 ] && [ "$target" -le 300000 ] || continue
    if apply_rate "$target"; then
        printf 'align-refresh: outputs locked to %s Hz\n' "$(hz_string "$target")"
        exit 0
    fi
    restore
done

echo 'align-refresh: no common refresh rate worked; leaving outputs unchanged' >&2
exit 1
