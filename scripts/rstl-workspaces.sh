#!/bin/sh

# ============================================================
# rstl.sway: per-output workspaces
#
# Sway workspace names are global, so the same 1-9 on two
# displays would collide. Each workspace is instead named
# "<output>:<n>", and the bar only shows the names belonging to
# its own output. Every display then behaves as if it had its
# own set of 1-9 workspaces.
#
# win+N            switch to N on the current output
# win+shift+N      move the window to N on the current output
# win+ctrl+left    previous workspace on this output
# win+ctrl+right   next workspace on this output
# win+tab          switch to the next display, wrapping at the last one
# win+shift+tab    move the focused window to the next display
#
# Switching displays also moves the pointer to the middle of the new
# one, so the mouse does not stay behind on the old screen.
#
# rstl_desktop.sh renames stray workspaces (the numeric one sway
# starts with, or workspaces left behind by an unplugged screen)
# into the right output's namespace; see reconcile_workspace_names.
#
# Usage: rstl-workspaces.sh switch|move|prev|next|back [1-9]
#        rstl-workspaces.sh display|display-move [next|prev]
# ============================================================

set -u

STATE_ROOT="${XDG_RUNTIME_DIR:-/tmp}/rstl.sway"
HIST_DIR="$STATE_ROOT/workspaces"

# the output holding the focused window. get_outputs is the primary
# source; a layer surface can leave it without focus, so fall back to
# the output of the focused workspace.
focused_output() {
    out=$(swaymsg -t get_outputs -r 2>/dev/null |
        jq -r '[.[] | select(.focused) | .name][0] // empty')
    [ -n "$out" ] || out=$(swaymsg -t get_workspaces -r 2>/dev/null |
        jq -r '[.[] | select(.focused) | .output][0] // empty')
    [ -n "$out" ] || return 1
    printf '%s\n' "$out"
}

focused_workspace() {
    swaymsg -t get_workspaces -r 2>/dev/null |
        jq -r '[.[] | select(.focused) | .name][0] // empty'
}

# true when a window, not just an empty workspace, has focus. only then
# does win+shift+tab have something to move to the other display.
focused_container_exists() {
    swaymsg -t get_tree -r 2>/dev/null |
        jq -e 'any(.. | objects;
                   .focused? == true
                   and (.type? == "con" or .type? == "floating_con"))' \
            >/dev/null
}

# active outputs in layout order, left to right and top to bottom
active_output_list() {
    swaymsg -t get_outputs -r 2>/dev/null |
        jq -r '[.[] | select(.active) | {name: .name, x: .rect.x, y: .rect.y}]
               | sort_by([.x, .y]) | .[].name'
}

# the display win+tab goes to: the next active one in layout order,
# wrapping at the end (prev walks the other way). A single screen has
# nowhere to go, so this returns 1 and the caller stays put.
cycle_output() {
    dir=${1:-next}
    cur=$(focused_output) || cur=
    list=$(active_output_list)
    [ -n "$list" ] || return 1
    count=$(printf '%s\n' "$list" | wc -l | tr -d ' ')
    [ "$count" -gt 1 ] || return 1
    printf '%s\n' "$list" | awk -v cur="$cur" -v dir="$dir" '
        { name[NR] = $0 }
        $0 == cur { found = NR }
        END {
            if (found == 0) { print name[1]; exit }
            if (dir == "prev") {
                print name[found == 1 ? NR : found - 1]
                exit
            }
            print name[found % NR + 1]
        }'
}

# centre of an output in sway's layout coordinates (the same space
# `seat <seat> cursor set` uses; not the physical pixel size)
output_center() {
    swaymsg -t get_outputs -r 2>/dev/null |
        jq -r --arg out "$1" '
            [.[] | select(.name == $out)][0]
            | select(. != null)
            | "\((.rect.x + (.rect.width / 2)) | floor) "
              + "\((.rect.y + (.rect.height / 2)) | floor)"'
}

warp_cursor_to() {
    out=$1
    pos=$(output_center "$out") || return 0
    [ -n "$pos" ] || return 0
    x=${pos%% *}
    y=${pos#* }
    # `cursor set 0 0` means "leave that axis alone"; an output centred
    # exactly on the origin is a corner case, nudge a pixel so it warps
    [ "$x" -eq 0 ] && x=1
    [ "$y" -eq 0 ] && y=1
    seat=$(swaymsg -t get_seats -r 2>/dev/null |
        jq -r '.[0].name // empty')
    [ -n "$seat" ] || seat=-
    swaymsg seat "$seat" cursor set "$x" "$y" >/dev/null 2>&1 || true
}

workspace_exists_on() {
    swaymsg -t get_workspaces -r 2>/dev/null |
        jq -e --arg n "$2" --arg o "$1" \
            'any(.[]; .name == $n and .output == $o)' >/dev/null 2>&1
}

check_digit() {
    case "${1:-}" in
        [1-9]) return 0 ;;
    esac
    echo "rstl-workspaces: expected a workspace number from 1 to 9" >&2
    return 2
}

check_direction() {
    case "${1:-next}" in
        next | prev) return 0 ;;
    esac
    echo "rstl-workspaces: expected next or prev" >&2
    return 2
}

# remember the workspace we are leaving, so `back` can come back to it.
# Runtime only: a name left over from the previous login is no use.
remember() {
    out=$1 cur=$2
    case "$cur" in
        "$out:"[1-9]) ;;
        *) return 0 ;;
    esac
    mkdir -p "$HIST_DIR" 2>/dev/null || return 0
    printf '%s\n' "$cur" > "$HIST_DIR/$out.last" 2>/dev/null || true
}

previous() {
    out=$1
    file="$HIST_DIR/$out.last"
    [ -f "$file" ] || return 1
    prev=$(cat "$file" 2>/dev/null)
    case "$prev" in
        "$out:"[1-9]) printf '%s\n' "$prev" ;;
        *) return 1 ;;
    esac
}

# switching to a missing workspace creates it here, like `workspace N`
# on a single screen. remember first, so `back` returns to where we were.
go() {
    out=$1 digit=$2
    remember "$out" "$(focused_workspace)"
    swaymsg workspace "$out:$digit" >/dev/null
}

cmd=${1:-}
[ $# -gt 0 ] && shift

case "$cmd" in
    switch)
        check_digit "${1:-}" || exit 2
        out=$(focused_output) || exit 1
        go "$out" "$1"
        ;;
    move)
        check_digit "${1:-}" || exit 2
        out=$(focused_output) || exit 1
        remember "$out" "$(focused_workspace)"
        # no `number`: the target name is exact, and the window stays on
        # this output (the name exists nowhere else)
        swaymsg move container to workspace "$out:$1" >/dev/null 2>&1 || true
        swaymsg workspace "$out:$1" >/dev/null
        ;;
    prev | next)
        out=$(focused_output) || exit 1
        cur=$(focused_workspace)
        digits=$(swaymsg -t get_workspaces -r 2>/dev/null |
            jq -r --arg out "$out" '
                .[] | select(.output == $out) | .name' |
            while IFS= read -r name; do
                case "$name" in
                    "$out:"[1-9]) printf '%s\n' "${name#"$out:"}" ;;
                esac
            done | LC_ALL=C sort -n)
        [ -n "$digits" ] || exit 0
        case "$cur" in
            "$out:"[1-9]) curd=${cur#"$out:"} ;;
            *) curd=0 ;;
        esac
        target=
        if [ "$cmd" = next ]; then
            for d in $digits; do
                if [ "$d" -gt "$curd" ]; then
                    target=$d
                    break
                fi
            done
            [ -n "$target" ] || target=$(printf '%s\n' "$digits" | head -n 1)
        else
            for d in $digits; do
                [ "$d" -lt "$curd" ] && target=$d
            done
            [ -n "$target" ] || target=$(printf '%s\n' "$digits" | tail -n 1)
        fi
        [ "$target" = "$curd" ] && exit 0
        go "$out" "$target"
        ;;
    back)
        out=$(focused_output) || exit 1
        cur=$(focused_workspace)
        prev=$(previous "$out") || exit 0
        [ "$prev" = "$cur" ] && exit 0
        workspace_exists_on "$out" "$prev" || exit 0
        remember "$out" "$cur"
        swaymsg workspace "$prev" >/dev/null
        ;;
    display)
        check_direction "${1:-next}" || exit 2
        target=$(cycle_output "${1:-next}") || exit 0
        swaymsg focus output "$target" >/dev/null 2>&1 || exit 1
        warp_cursor_to "$target"
        ;;
    display-move)
        check_direction "${1:-next}" || exit 2
        # nothing focused to move: leave the display alone
        focused_container_exists || exit 0
        target=$(cycle_output "${1:-next}") || exit 0
        swaymsg move container to output "$target" >/dev/null 2>&1 || exit 0
        swaymsg focus output "$target" >/dev/null 2>&1 || true
        warp_cursor_to "$target"
        ;;
    *)
        echo "usage: ${0##*/} switch|move|prev|next|back [1-9]" >&2
        echo "       ${0##*/} display|display-move [next|prev]" >&2
        exit 2
        ;;
esac
