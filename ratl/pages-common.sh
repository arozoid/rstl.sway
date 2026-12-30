#!/bin/sh
# Shared implementations for rstl-tune's individual settings pages.
# Source this file from a category launcher in ratl/pages/.
set -u
DOTFILES_DIR="${RSTL_SWAY_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/rstl.sway}"
. "$DOTFILES_DIR/ratl/lib.sh"

valid_line() {
    case "$1" in
        ''|*[![:print:]]*|*'`'*|*'$('*|*';'*|*'#'*) return 1 ;;
        *) return 0 ;;
    esac
}

brightness_page() {
    settings_need_tty
    settings_have brightnessctl || { ratl_message "Brightness" "Install brightnessctl to control display brightness."; return 1; }
    levels=$(brightnessctl -m 2>/dev/null | awk -F, 'NR == 1 { print $3, $5 }')
    current=${levels%% *}
    maximum=${levels#* }
    case "$current:$maximum" in
        *[!0-9:]*|:|*:|''|*:0)
            ratl_message "Brightness" "Could not read the active backlight level."
            return 1
            ;;
    esac
    if [ "$current" -gt "$maximum" ]; then
        ratl_message "Brightness" "The active backlight reported an invalid level."
        return 1
    fi
    dialog=$(jq -n --arg dotfiles "$DOTFILES_DIR" --argjson value "$current" --argjson maximum "$maximum" '{title:"Brightness",width:"62%",min_width:52,max_width:80,padding:1,gap:0,buttons_align:"right",children:[{type:"row",gap:2,align:"center",children:[{type:"image",path:($dotfiles + "/assets/images/preview.png"),width:10,height:5,fit:"contain",alt:"brightness"},{type:"column",gap:0,children:[{type:"label",text:"Brightness",style:{bold:true}},{type:"label",text:"Adjust the active backlight level.",style:{dim:true}}]}]},{type:"spacer",height:1},{type:"slider",id:"level",label:"Level",min:0,max:$maximum,step:1,value:$value}],buttons:[{label:"Cancel",action:"cancel"},{label:"Apply",action:"submit",kind:"primary"}]}')
    result=$(ratl_page "$dialog") || return 0
    value=$(printf '%s' "$result" | jq -er '.values.level')
    case "$value" in ''|*[!0-9]*) return 1 ;; esac
    brightnessctl set "$value" >/dev/null 2>&1 || ratl_message "Brightness" "Could not set brightness. Check backlight permissions."
}

peripherals_page() {
    settings_need_tty
    wifi_available=0
    bluetooth_available=0
    wifi_on=false
    bluetooth_on=false

    if command -v nmcli >/dev/null 2>&1; then
        wifi_available=1
        [ "$(nmcli -t -f WIFI radio 2>/dev/null)" != enabled ] || wifi_on=true
    elif command -v rfkill >/dev/null 2>&1; then
        wifi_available=1
        rfkill list wlan 2>/dev/null | grep -q 'Soft blocked: no' && wifi_on=true
    fi

    if command -v bluetoothctl >/dev/null 2>&1; then
        bluetooth_available=1
        bluetoothctl show 2>/dev/null | grep -q 'Powered: yes' && bluetooth_on=true
    elif command -v rfkill >/dev/null 2>&1; then
        bluetooth_available=1
        rfkill list bluetooth 2>/dev/null | grep -q 'Soft blocked: no' && bluetooth_on=true
    fi

    if [ "$wifi_available" -eq 0 ] && [ "$bluetooth_available" -eq 0 ]; then
        ratl_message "Peripherals" "Install NetworkManager or rfkill for Wi-Fi controls, and BlueZ or rfkill for Bluetooth controls."
        return 1
    fi

    controls='[]'
    if [ "$wifi_available" -eq 1 ]; then
        controls=$(printf '%s' "$controls" | jq --argjson checked "$wifi_on" '. + [{type:"checkbox",id:"wifi",label:"Wi-Fi radio",checked:$checked}]')
    else
        controls=$(printf '%s' "$controls" | jq '. + [{type:"label",text:"Wi-Fi control needs NetworkManager or rfkill.",style:{dim:true}}]')
    fi
    if [ "$bluetooth_available" -eq 1 ]; then
        controls=$(printf '%s' "$controls" | jq --argjson checked "$bluetooth_on" '. + [{type:"checkbox",id:"bluetooth",label:"Bluetooth radio",checked:$checked}]')
    else
        controls=$(printf '%s' "$controls" | jq '. + [{type:"label",text:"Bluetooth control needs BlueZ or rfkill.",style:{dim:true}}]')
    fi

    dialog=$(jq -n --argjson controls "$controls" '{
        title:"Peripherals",
        width:"62%",min_width:52,max_width:76,padding:1,
        children:[
            {type:"label",text:"Enable or disable each wireless radio independently."},
            {type:"box",title:"Radio controls",border:"rounded",padding:1,gap:0,children:$controls}
        ],
        buttons:[
            {id:"open_bluetooth",label:"Bluetooth",action:"submit"},
            {id:"open_wifi",label:"Wi-Fi networks",action:"submit"},
            {label:"Cancel",action:"cancel"},
            {id:"apply",label:"Apply",action:"submit",kind:"primary"}
        ]
    }')
    result=$(ratl_page "$dialog") || return 0
    button=$(printf '%s' "$result" | jq -r '.button // empty')
    case "$button" in
        open_bluetooth) "$DOTFILES_DIR/bin/rstl-bt"; return $? ;;
        open_wifi) "$DOTFILES_DIR/bin/rstl-wifi"; return $? ;;
        apply) ;;
        *) return 0 ;;
    esac

    if [ "$wifi_available" -eq 1 ]; then
        desired=$(printf '%s' "$result" | jq -r '.values.wifi // false')
        if [ "$desired" != "$wifi_on" ]; then
            if command -v nmcli >/dev/null 2>&1; then
                [ "$desired" != true ] || nmcli radio wifi on || { ratl_message "Peripherals" "Could not enable Wi-Fi."; return 1; }
                [ "$desired" != false ] || nmcli radio wifi off || { ratl_message "Peripherals" "Could not disable Wi-Fi."; return 1; }
            elif [ "$desired" = true ]; then
                rfkill unblock wlan || { ratl_message "Peripherals" "Could not unblock Wi-Fi."; return 1; }
            else
                rfkill block wlan || { ratl_message "Peripherals" "Could not block Wi-Fi."; return 1; }
            fi
        fi
    fi

    if [ "$bluetooth_available" -eq 1 ]; then
        desired=$(printf '%s' "$result" | jq -r '.values.bluetooth // false')
        if [ "$desired" != "$bluetooth_on" ]; then
            if command -v bluetoothctl >/dev/null 2>&1; then
                [ "$desired" != true ] || bluetoothctl power on >/dev/null 2>&1 || { ratl_message "Peripherals" "Could not power on Bluetooth. Check that bluetooth.service is running."; return 1; }
                [ "$desired" != false ] || bluetoothctl power off >/dev/null 2>&1 || { ratl_message "Peripherals" "Could not power off Bluetooth."; return 1; }
            elif [ "$desired" = true ]; then
                rfkill unblock bluetooth || { ratl_message "Peripherals" "Could not unblock Bluetooth."; return 1; }
            else
                rfkill block bluetooth || { ratl_message "Peripherals" "Could not block Bluetooth."; return 1; }
            fi
        fi
    fi
}

appearance_page() {
    settings_need_tty
    # "appearance / cursor" opens cursor theme directly; wallpaper has its own entry.
    cursor_page
}

cursor_page() {
    themes=$(find /usr/share/icons "$HOME/.local/share/icons" /usr/share/cursors -mindepth 1 -maxdepth 1 -type d 2>/dev/null | sed 's#.*/##' | sort -u | jq -R -s 'split("\n")|map(select(length>0)|{label:.,value:.})')
    [ "$(printf '%s' "$themes" | jq 'length')" -gt 0 ] || themes='[{"label":"Notwaita-Gray","value":"Notwaita-Gray"}]'
    current="Notwaita-Gray"; size=25; cursor_file="$DOTFILES_DIR/sway/config.d/20-cursor.conf"
    [ ! -r "$RSTL_LOCAL_DIR/cursor.conf" ] || cursor_file="$RSTL_LOCAL_DIR/cursor.conf"
    current=$(sed -nE 's/^[^#]*xcursor_theme[[:space:]]+([^[:space:]]+).*/\1/p' "$cursor_file" | head -n1)
    size=$(sed -nE 's/^[^#]*xcursor_theme[[:space:]]+[^[:space:]]+[[:space:]]+([0-9]+).*/\1/p' "$cursor_file" | head -n1)
    [ -n "$current" ] || current=Notwaita-Gray; [ -n "$size" ] || size=25

    cursor_theme_dir() {
        name="$1"
        for d in "$HOME/.local/share/icons/$name" "/usr/share/icons/$name" "/usr/share/cursors/$name"; do
            [ -d "$d/cursors" ] || [ -d "$d" ] && { printf '%s\n' "$d"; return 0; }
        done
        if [ -r /usr/share/icons/default/index.theme ]; then
            inh=$(sed -n 's/^Inherits=//p' /usr/share/icons/default/index.theme | head -n1 | tr ',' ' ')
            for i in $inh; do
                for d in "/usr/share/icons/$i" "/usr/share/cursors/$i" "$HOME/.local/share/icons/$i"; do
                    [ -d "$d/cursors" ] && { printf '%s\n' "$d"; return 0; }
                done
            done
        fi
        [ -d /usr/share/icons/default/cursors ] && { printf '%s\n' /usr/share/icons/default; return 0; }
        return 1
    }

    cursor_preview_png() {
        theme="$1"
        out="$RSTL_LOCAL_DIR/cursor-preview-${theme}.png"
        mkdir -p "$RSTL_LOCAL_DIR" 2>/dev/null || true
        [ -f "$out" ] && { printf '%s\n' "$out"; return 0; }
        theme_dir=$(cursor_theme_dir "$theme" 2>/dev/null || true)
        [ -n "$theme_dir" ] || return 1
        for candidate in "$theme_dir/preview.png" "$theme_dir/thumbnail.png" "$theme_dir/logo.png"; do
            if [ -f "$candidate" ]; then printf '%s\n' "$candidate"; return 0; fi
        done
        found=$(find "$theme_dir" -maxdepth 2 -type f \( -iname '*preview*.png' -o -iname '*thumbnail*.png' \) 2>/dev/null | head -n 1)
        if [ -n "$found" ]; then printf '%s\n' "$found"; return 0; fi

        cursor_file=""
        for name in left_ptr default arrow pointer hand2; do
            if [ -f "$theme_dir/cursors/$name" ]; then cursor_file="$theme_dir/cursors/$name"; break; fi
        done
        if [ -z "$cursor_file" ] && [ -r "$theme_dir/index.theme" ]; then
            inherits=$(sed -n 's/^Inherits=//p' "$theme_dir/index.theme" | head -n1 | tr ',' ' ')
            for inh in $inherits; do
                for d in "$HOME/.local/share/icons/$inh" "/usr/share/icons/$inh" "/usr/share/cursors/$inh"; do
                    for name in left_ptr default arrow pointer hand2; do
                        [ -f "$d/cursors/$name" ] && { cursor_file="$d/cursors/$name"; break 2; }
                    done
                done
            done
        fi
        [ -n "$cursor_file" ] || return 1
        command -v python3 >/dev/null 2>&1 || return 1
        python3 - "$cursor_file" "$out" <<'PY2' >/dev/null 2>&1 || return 1
import struct, sys, zlib
path, out = sys.argv[1], sys.argv[2]
data = open(path,'rb').read()
if len(data) < 16 or data[:4] != b'Xcur':
    sys.exit(2)
magic, header_len, version, ntoc = struct.unpack('<4sIII', data[:16])
entries=[]; off=16
for i in range(ntoc):
    if off+12 > len(data): break
    typ, subtype, pos = struct.unpack('<III', data[off:off+12])
    entries.append((typ,subtype,pos)); off+=12
images=[]
for typ, subtype, pos in entries:
    if typ != 0xfffd0002: continue
    if pos + 36 > len(data): continue
    width, height, xhot, yhot, delay = struct.unpack('<IIIII', data[pos+16:pos+36])
    size = width*height*4
    if pos+36+size > len(data): continue
    pixels = data[pos+36:pos+36+size]
    images.append((width,height,xhot,yhot,delay,pixels))
if not images:
    sys.exit(3)
images.sort(key=lambda im:(abs(int(im[0])-48), -int(im[0])))
w,h,xhot,yhot,delay,pixels = images[0]
raw = bytearray()
for y in range(h):
    raw.append(0)
    row = pixels[y*w*4:(y+1)*w*4]
    for x in range(w):
        b,g,r,a = row[x*4:x*4+4]
        raw.extend([r,g,b,a])
def chunk(t,d):
    return struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t+d) & 0xffffffff)
png = b'\x89PNG\r\n\x1a\n'
png += chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 6, 0, 0, 0))
png += chunk(b'IDAT', zlib.compress(bytes(raw), 9))
png += chunk(b'IEND', b'')
open(out,'wb').write(png)
PY2
        [ -f "$out" ] && { printf '%s\n' "$out"; return 0; }
        return 1
    }

    while :; do
        selected=$(printf '%s' "$themes" | jq --arg current "$current" 'map(.value)|index($current) // 0')
        dialog=$(jq -n --arg dotfiles "$DOTFILES_DIR" --argjson options "$themes" --argjson selected "$selected" --argjson size "$size" '{title:"Cursor Theme",width:"68%",min_width:58,max_width:90,padding:1,gap:0,buttons_align:"right",children:[{type:"row",gap:2,align:"center",children:[{type:"image",path:($dotfiles + "/assets/images/preview.png"),width:10,height:5,fit:"contain",alt:"cursor preview"},{type:"column",gap:0,children:[{type:"label",text:"Cursor",style:{bold:true}},{type:"label",text:"Choose a cursor theme and size, then preview before applying.",style:{dim:true}}]}]},{type:"spacer",height:1},{type:"label",text:"Theme and size",style:{bold:true,fg:"#6aa84f"}},{type:"select",id:"theme",label:"Theme",options:$options,selected:$selected},{type:"slider",id:"size",label:"Size",min:8,max:96,step:2,value:$size}],buttons:[{label:"Cancel",action:"cancel"},{label:"Preview",action:"submit",kind:"primary"}]}')
        result=$(ratl_page "$dialog") || return 0
        theme=$(printf '%s' "$result" | jq -r '.values.theme // empty'); size=$(printf '%s' "$result" | jq -r '.values.size // 24')
        valid_line "$theme" || return 1
        case "$size" in ''|*[!0-9]*) return 1 ;; esac
        current="$theme"

        preview_img=$(cursor_preview_png "$theme" 2>/dev/null || true)
        images=false
        ratl_supports_images && images=true
        has_preview=false
        [ -n "$preview_img" ] && [ -f "$preview_img" ] && has_preview=true
        confirm=$(jq -n --arg title "Cursor Theme" --arg theme "$theme" --arg size "$size" --arg preview_img "$preview_img" --argjson images "$images" --argjson has_preview "$has_preview" '{
            title:$title,width:"68%",min_width:58,max_width:92,padding:1,gap:0,buttons_align:"right",
            children:[
                {type:"row",gap:2,align:"center",children:[
                    (if ($images and $has_preview) then {type:"image",path:$preview_img,width:12,height:6,fit:"contain",alt:"cursor preview"} else {type:"label",text:"[no preview]",style:{dim:true}} end),
                    {type:"column",gap:0,children:[
                        {type:"label",text:"Confirm cursor",style:{bold:true}},
                        {type:"label",text:"Preview the selected cursor theme, then apply or go back.",style:{dim:true}}
                    ]}
                ]},
                {type:"spacer",height:1},
                {type:"box",title:"Preview",padding:0,gap:0,children:[
                    (if ($images and $has_preview) then {type:"image",path:$preview_img,height:10,width:"100%",fit:"contain",align:"center",valign:"center",alt:"Cursor preview"}
                     elif ($images and ($has_preview | not)) then {type:"label",text:"No preview image found for this cursor theme. The theme can still be applied.",style:{dim:true}}
                     else {type:"label",text:"Image preview not available in this ratl build.",style:{dim:true}} end)
                ]},
                {type:"label",text:"Details",style:{bold:true,fg:"#6aa84f"}},
                {type:"label",text:("Theme: " + $theme)},
                {type:"label",text:("Size: " + $size + " px")}
            ],
            buttons:[{label:"Back",action:"cancel"},{label:"Apply",action:"submit",kind:"primary"}]
        }')
        if ratl_page "$confirm" >/dev/null; then
            ensure_local_dir
            printf 'seat seat0 xcursor_theme %s %s\n' "$theme" "$size" > "$RSTL_LOCAL_DIR/cursor.conf"
            swaymsg "seat seat0 xcursor_theme $theme $size" >/dev/null 2>&1 || true
            swaymsg reload >/dev/null 2>&1 || true
            return 0
        fi
    done
}

apps_page() {
    settings_need_tty
    term="$DOTFILES_DIR/scripts/foot-smart.sh"; launcher="rofi -show drun"
    [ -r "$RSTL_LOCAL_DIR/default-apps.conf" ] && {
        term=$(sed -n 's/^set \$term //p' "$RSTL_LOCAL_DIR/default-apps.conf" | head -n1)
        launcher=$(sed -n 's/^set \$menu //p' "$RSTL_LOCAL_DIR/default-apps.conf" | head -n1)
    }
    dialog=$(jq -n --arg term "$term" --arg launcher "$launcher" '{title:"Default Apps",width:"68%",min_width:58,max_width:92,padding:0,gap:0,buttons_align:"right",children:[{type:"label",text:"Set the commands Sway uses for common actions.",style:{dim:true}},{type:"box",title:"Applications",padding:0,gap:0,children:[{type:"text",id:"term",label:"Terminal command",value:$term},{type:"text",id:"launcher",label:"Application launcher command",value:$launcher}]},{type:"label",text:"Saved to local/default-apps.conf (overrides config.d defaults).",style:{dim:true}}],buttons:[{label:"Cancel",action:"cancel"},{label:"Apply",action:"submit",kind:"primary"}]}')
    result=$(ratl_page "$dialog") || return 0
    term=$(printf '%s' "$result" | jq -r '.values.term // empty'); launcher=$(printf '%s' "$result" | jq -r '.values.launcher // empty')
    valid_line "$term" && valid_line "$launcher" || { ratl_message "Default apps" "Commands cannot be empty or contain shell control characters."; return 1; }
    ensure_local_dir
    printf 'set $term %s\nset $menu %s\n' "$term" "$launcher" > "$RSTL_LOCAL_DIR/default-apps.conf"
    swaymsg reload >/dev/null 2>&1 || true
}

autostart_page() {
    settings_need_tty
    ensure_local_dir
    state="$RSTL_LOCAL_DIR/autostart.conf"
    actions='[{"label":"Add a command","value":"add"}]'
    [ ! -s "$state" ] || actions='[{"label":"Add a command","value":"add"},{"label":"Remove a command","value":"remove"}]'
    action_result=$(ratl_select "Autostart" "Action" "$actions" 0) || return 0
    action=$(printf '%s' "$action_result" | jq -r '.values.choice // empty')
    if [ "$action" = remove ]; then
        options=$(awk '/^exec(_always)? --no-startup-id / { line=$0; sub(/^exec(_always)? --no-startup-id /, "", line); printf "%d\t%s\n", NR, line }' "$state" | jq -R 'split("\t") as $f | {label:$f[1],value:$f[0]}' | jq -s '.')
        result=$(ratl_select "Autostart" "Command to remove" "$options" 0) || return 0
        line_number=$(printf '%s' "$result" | jq -r '.values.choice // empty')
        case "$line_number" in ''|*[!0-9]*) return 0 ;; esac
        tmp="$state.tmp.$$"
        awk -v skip="$line_number" 'NR != skip { print }' "$state" > "$tmp" && mv -f "$tmp" "$state"
        swaymsg reload >/dev/null 2>&1 || true
        return 0
    fi
    dialog=$(jq -n '{title:"Autostart",width:"68%",min_width:58,max_width:92,padding:0,gap:0,buttons_align:"right",children:[{type:"label",text:"Add a command to run when your session starts.",style:{dim:true}},{type:"box",title:"New Autostart Entry",padding:0,gap:0,children:[{type:"text",id:"command",label:"Command",placeholder:"example: blueman-applet"},{type:"checkbox",id:"always",label:"Restart it on every Sway reload",checked:false}]}],buttons:[{label:"Cancel",action:"cancel"},{label:"Add",action:"submit",kind:"primary"}]}')
    result=$(ratl_page "$dialog") || return 0
    command=$(printf '%s' "$result" | jq -r '.values.command // empty'); [ -n "$command" ] || return 0
    valid_line "$command" || { ratl_message "Autostart" "Command contains unsupported shell control characters."; return 1; }
    always=$(printf '%s' "$result" | jq -r '.values.always // false')
    if [ "$always" = true ]; then printf 'exec_always --no-startup-id %s\n' "$command" >> "$state"; else printf 'exec --no-startup-id %s\n' "$command" >> "$state"; fi
    swaymsg reload >/dev/null 2>&1 || true
    ratl_message "Autostart" "Command added. Remove its line from local/autostart.conf to stop it from starting."
}

services_page() {
    settings_need_tty
    manager=systemd
    [ -d /run/runit ] && manager=runit
    dialog=$(jq -n --arg manager "$manager" '{title:"Services",width:"66%",min_width:56,max_width:90,padding:0,gap:0,buttons_align:"right",children:[{type:"label",text:("Manage system services (" + $manager + ")."),style:{dim:true}},{type:"box",title:"Service Action",padding:0,gap:0,children:[{type:"text",id:"service",label:"Service name",placeholder:"example: NetworkManager"},{type:"select",id:"action",label:"Action",options:[{label:"Enable and start",value:"enable"},{label:"Disable and stop",value:"disable"},{label:"Start now",value:"start"},{label:"Stop now",value:"stop"}],selected:0}]},{type:"label",text:"System services require administrator access.",style:{dim:true}}],buttons:[{label:"Cancel",action:"cancel"},{label:"Apply",action:"submit",kind:"primary"}]}')
    result=$(ratl_page "$dialog") || return 0
    service=$(printf '%s' "$result" | jq -r '.values.service // empty'); action=$(printf '%s' "$result" | jq -r '.values.action // empty')
    case "$service" in ''|*[!A-Za-z0-9_.@-]*) ratl_message "Services" "Enter a valid service name."; return 1 ;; esac
    case "$action" in enable|disable|start|stop) ;; *) return 1 ;; esac
    if [ "$manager" = runit ]; then
        case "$action" in enable) run_sudo ln -sfn "/etc/sv/$service" "/etc/runit/runsvdir/default/$service" ;; disable) run_sudo rm -f "/etc/runit/runsvdir/default/$service" ;; start) run_sudo sv up "$service" ;; stop) run_sudo sv down "$service" ;; esac
    else
        case "$action" in enable) run_sudo systemctl enable --now "$service" ;; disable) run_sudo systemctl disable --now "$service" ;; start) run_sudo systemctl start "$service" ;; stop) run_sudo systemctl stop "$service" ;; esac
    fi
}

time_page() {
    settings_need_tty
    zone=$(readlink /etc/localtime 2>/dev/null | sed 's#^.*/zoneinfo/##'); [ -n "$zone" ] || zone=UTC
    format='%H:%M'; [ -r "$RSTL_LOCAL_DIR/clock-format" ] && format=$(cat "$RSTL_LOCAL_DIR/clock-format")
    if ratl_supports_dropdown; then
        zone_file=/usr/share/zoneinfo/zone.tab
        if [ -r "$zone_file" ]; then
            zone_options=$(awk '!/^#/ && NF>=3 {print $3}' "$zone_file" | LC_ALL=C sort -u | jq -R -s 'split("\n") | map(select(length > 0)) | map({label: ., value: .})')
        else
            zone_options=$(jq -n '["UTC","Africa/Cairo","America/New_York","Asia/Tokyo","Australia/Sydney","Europe/Berlin","Europe/London"] | map({label: ., value: .})')
        fi
        has_zone=$(printf '%s' "$zone_options" | jq --arg z "$zone" 'any(.[]; .value == $z)')
        if [ "$has_zone" != true ]; then
            zone_options=$(printf '%s' "$zone_options" | jq --arg z "$zone" '. + [{label: $z, value: $z}] | sort_by(.value)')
        fi
        zone_selected=$(printf '%s' "$zone_options" | jq --arg z "$zone" 'map(.value) | index($z) // 0')
        zone_control=$(jq -n --argjson selected "$zone_selected" --argjson options "$zone_options" '{
            type: "select", id: "zone", label: "Time zone (Area/Location)",
            dropdown: true, search: "contains", max_items: 8,
            selected: $selected, options: $options
        }')
    else
        zone_control=$(jq -n --arg zone "$zone" '{type: "text", id: "zone", label: "Time zone (Area/Location)", value: $zone}')
    fi
    dialog=$(jq -n --argjson zone_control "$zone_control" --arg format "$format" '{title:"Time & Clock",width:"66%",min_width:56,max_width:90,padding:0,gap:0,buttons_align:"right",children:[{type:"label",text:"Configure the system time zone and panel clock format.",style:{dim:true}},{type:"box",title:"Clock",padding:0,gap:0,children:[$zone_control,{type:"text",id:"format",label:"Panel clock format (strftime)",value:$format},{type:"label",text:"Examples: %H:%M · %a %d %b %H:%M",style:{dim:true}}]}],buttons:[{label:"Cancel",action:"cancel"},{label:"Apply",action:"submit",kind:"primary"}]}')
    result=$(ratl_page "$dialog") || return 0
    zone=$(printf '%s' "$result" | jq -r '.values.zone // empty'); format=$(printf '%s' "$result" | jq -r '.values.format // empty')
    case "$zone" in ''|*[!A-Za-z0-9_+/-]*|../*|*/../*) ratl_message "Time" "Enter a valid time zone such as Europe/London."; return 1 ;; esac
    [ -f "/usr/share/zoneinfo/$zone" ] || { ratl_message "Time" "That time zone is not installed."; return 1; }
    case "$format" in ''|*[!%A-Za-z0-9\ :./,_-]*) ratl_message "Time" "Use a plain strftime format such as %H:%M or %a %d %b %H:%M."; return 1 ;; esac
    run_sudo ln -sfn "/usr/share/zoneinfo/$zone" /etc/localtime || return 1
    printf '%s\n' "$zone" | run_sudo tee /etc/timezone >/dev/null
    ensure_local_dir; printf '%s\n' "$format" > "$RSTL_LOCAL_DIR/clock-format"
    "$DOTFILES_DIR/scripts/auto-scale.sh" >/dev/null 2>&1 || true
    swaymsg reload >/dev/null 2>&1 || true
}

notifications_page() {
    settings_need_tty
    timeout=8; [ -r "$RSTL_LOCAL_DIR/notification-timeout" ] && timeout=$(cat "$RSTL_LOCAL_DIR/notification-timeout")
    case "$timeout" in ''|*[!0-9]*) timeout=8 ;; esac
    dialog=$(jq -n --arg dotfiles "$DOTFILES_DIR" --argjson timeout "$timeout" '{title:"Notifications",width:"64%",min_width:54,max_width:86,padding:1,gap:0,buttons_align:"right",children:[{type:"row",gap:2,align:"center",children:[{type:"image",path:($dotfiles + "/assets/images/preview.png"),width:10,height:5,fit:"contain",alt:"notifications"},{type:"column",gap:0,children:[{type:"label",text:"Notifications",style:{bold:true}},{type:"label",text:"Control how long notifications stay on screen.",style:{dim:true}}]}]},{type:"spacer",height:1},{type:"slider",id:"timeout",label:"Dismiss after (seconds; 0 stays until dismissed)",min:0,max:60,step:1,value:$timeout}],buttons:[{label:"Cancel",action:"cancel"},{label:"Apply",action:"submit",kind:"primary"}]}')
    result=$(ratl_page "$dialog") || return 0
    timeout=$(printf '%s' "$result" | jq -r '.values.timeout // 8'); case "$timeout" in ''|*[!0-9]*) return 1 ;; esac
    ensure_local_dir; printf '%s\n' "$timeout" > "$RSTL_LOCAL_DIR/notification-timeout"
    mako_pid=$(pgrep -x mako 2>/dev/null || true); [ -z "$mako_pid" ] || kill $mako_pid 2>/dev/null || true
    nohup "$DOTFILES_DIR/scripts/start-mako.sh" >/dev/null 2>&1 &
}

lock_page() {
    settings_need_tty
    color=1b211d; clock=true
    if [ -r "$RSTL_LOCAL_DIR/lock-settings" ]; then
        color=$(sed -n 's/^color=//p' "$RSTL_LOCAL_DIR/lock-settings" | head -n1)
        clock=$(sed -n 's/^clock=//p' "$RSTL_LOCAL_DIR/lock-settings" | head -n1)
        [ -n "$color" ] || color=1b211d; [ -n "$clock" ] || clock=true
    fi
    dialog=$(jq -n --arg dotfiles "$DOTFILES_DIR" --arg color "$color" --argjson clock "$clock" '{title:"Lock Screen",width:"66%",min_width:56,max_width:90,padding:1,gap:0,buttons_align:"right",children:[{type:"row",gap:2,align:"center",children:[{type:"image",path:($dotfiles + "/assets/images/lock.png"),width:10,height:5,fit:"contain",alt:"lock screen"},{type:"column",gap:0,children:[{type:"label",text:"Lock Screen",style:{bold:true}},{type:"label",text:"Customize the swaylock appearance.",style:{dim:true}}]}]},{type:"spacer",height:1},{type:"label",text:"Appearance",style:{bold:true,fg:"#6aa84f"}},{type:"text",id:"color",label:"Background color (hex, without #)",value:$color},{type:"checkbox",id:"clock",label:"Show clock",checked:$clock}],buttons:[{label:"Cancel",action:"cancel"},{label:"Apply",action:"submit",kind:"primary"}]}')
    result=$(ratl_page "$dialog") || return 0
    color=$(printf '%s' "$result" | jq -r '.values.color // empty'); clock=$(printf '%s' "$result" | jq -r '.values.clock // false')
    case "$color" in [0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]) ;; *) ratl_message "Lock screen" "Use six hexadecimal digits, for example 1b211d."; return 1 ;; esac
    ensure_local_dir
    printf 'color=%s\nclock=%s\n' "$color" "$clock" > "$RSTL_LOCAL_DIR/lock-settings"
    {
        printf 'color=%s\n' "$color"
        [ "$clock" = true ] && printf 'clock\n'
        printf 'indicator\n'
    } > "$RSTL_LOCAL_DIR/lock"
}
