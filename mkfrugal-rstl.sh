#!/bin/sh
# mkfrugal-rstl.sh - build a bootable FirstRib-style (frugal) rstl.sway
#
# Produces a self-contained frugal directory at --target:
#
#   <target>/
#     vmlinuz               kernel image (linux-cachyos, or the stock FirstRib
#                           huge kernel 'vdpup' 6.1.52 with --kernel vdpup)
#     initrd.gz             FirstRib initrd built by mkFRkernel (modules baked
#                           in); with --kernel vdpup the stock FirstRib initrd
#     00modules.sfs         zstd level 19 squashfs of the full module tree
#                           (with --kernel vdpup: the stock FirstRib modules sfs)
#     01firmware.sfs        huge-kernel firmware (FirstRib, zstd level 19)
#     02rstl-fw.sfs         rstl-only firmware overlay (files missing from
#                           the FirstRib 01firmware.sfs); --kernel rstl only
#     07rootfs/             the CachyOS root filesystem (squashed by the ISO maker)
#     grub_config.txt       GRUB menu entry snippet (disk boot, UUID placeholder)
#     readme_kernel_version.txt
#
# The tree can be booted directly from a disk/USB (w_bootfrom=UUID=...) or
# turned into a bootable ISO with mkfrugal-iso.sh (w_bootfrom=LABEL=...).
#
# Usage:
#   ./mkfrugal-rstl.sh [target] [options]
#
#   target    directory the frugal is placed in (defaults to ./rstl.sway).
#
#   -a, --arch LEVEL        v1|v2|v3|v4|auto (default: auto when not a TTY)
#   -f, --flavor NAME       install | minstall | binstall | rstl-inst
#                           (default: minstall)
#   -y, --yes               assume yes for the installer scripts
#   -K, --kernel PKG        kernel package, 'vdpup' for the FirstRib huge
#                           kernel 6.1.52-vdpup, or 'rstl' for the rstl kernel
#                           from the latest github.com/arozoid/rstl.linuz
#                           release (7.x, no pacman package: vmlinuz + its
#                           module/firmware trees come from the release's -long
#                           tar.zst; default: linux-cachyos)
#       --program MODE      program configuration: 'vim' (nvim + superfile) or
#                           'mouse' (micro with cachyos-micro-settings + rovr).
#                           The desktop flavor decides how much of it is kept:
#                           install = everything, minstall = file manager
#                           only, binstall = none. (default: vim)
#       --firefox            also install the firefox browser (browser bundle variant)
#       --rstl-source DIR   reuse a pre-extracted rstl kernel tree (boot/ +
#                           lib/ + config, e.g. ~/Downloads/rstl.krnl) instead
#                           of resolving + downloading the latest rstl.linuz
#                           release (used with --kernel rstl)
#       --firmware FILE     reuse an existing 01firmware.sfs instead of downloading
#       --modules-source DIR   build 00modules.sfs by reusing an existing
#                          modules tree verbatim (FirstRib huge-kernel style,
#                          incl. build/ + vdso/) instead of the rootfs tree.
#                          DIR = tree root (usr/lib/modules|lib/modules|kver)
#       --modules-build-dir DIR  copy DIR as usr/lib/modules/<ver>/build into
#                          00modules.sfs (kernel build tree for dkms/out-of-tree
#                          module compilation; gives size parity with the
#                          FirstRib huge-kernel 00modules which ships build/)
#       --cache DIR         download cache (default: ${TMPDIR:-/tmp}/rstl-frugal-cache)
#       --pkgcache DIR      share downloaded pacman packages between builds: DIR
#                           is bind-mounted over the rootfs cache dir for the
#                           build and unmounted before the image is assembled,
#                           so it speeds up rebuilds without shipping packages
#       --kernel-cache DIR  reuse the cachyos initrd.gz + 00modules.sfs built for
#                           a kernel version across flavor builds (keyed by the
#                           module version; still kept out of the image)
#       --rstl-inst-bin FILE prebuilt rstl-inst binary (required for --flavor rstl-inst
#                           unless cargo + the rstl-inst submodule are available)
#       --password PASS     login password for root/rustle (default: rstl)
#       --fetch-vdpup       download the FirstRib 'vdpup' huge-kernel assets
#                           into --cache and exit (no build is started). Lets a
#                           vdpup-variant ISO be wired onto an existing build's
#                           compressed rootfs without a full second build.
#       --fetch-rstl        download + prepare the latest 'rstl' kernel assets
#                           (vmlinuz, reorganized modules sfs, firmware, and
#                           initrd) into --cache and exit (no build is started).
#       --stage-base        build a REUSABLE base rootfs (binstall flavor,
#                           linux-cachyos kernel + modules + /boot kept) and exit
#                           before the frugal is assembled. The workflow's first
#                           3 jobs use this to cache one rootfs per microarch.
#       --reuse-rootfs DIR  layer this build onto an existing base rootfs DIR
#                           instead of pacstrapping a fresh one: skips pacstrap,
#                           CachyOS bootstrap, -Syu and the kernel install; re-
#                           stages the dotfiles and runs the selected flavor (the
#                           "type x program x firefox" layer), then assembles the
#                           frugal + kernel ISOs. linux-cachyos needs no reinstall
#                           (modules come from DIR); rstl/vdpup fetch their assets.
#       --force             rebuild into --target even if it is not empty
#   -h, --help
#
# Requires: root, basestrap/arch-chroot (Artix install tools), squashfs-tools,
# wget (mkFRkernel), curl, and the mkFRkernel script next to this one.
#
# Flavors:
#   install        full install desktop; greetd/tuigreet login as user 'rustle'
#                  (it runs via su - rustle with a temporary NOPASSWD wheel sudo,
#                  exactly like the install_dotfiles() step in rstl-install.sh,
#                  so the desktop config lands in rustle's home; root keeps a
#                  copy too)
#   rstl-inst      same desktop, but boots straight into the rstl-inst TUI on tty1
#                  (install to disk / try-live sway / network / shell)
#   minstall    minimal desktop, minstall runs as root
#   binstall   bare-minimum sway desktop, no audio codecs/TUIs/BT/NM
#
# Program configurations (--program):
#   vim        nvim + superfile (spf) file manager
#   mouse      micro editor (cachyos-micro-settings) + rovr file manager
#   --firefox   bundles the firefox browser on top of either program configuration

set -eu

REPO="$(cd "$(dirname "$0")" && pwd)"

# ---------------------------------------------------------------------------
# colors / styling
# ---------------------------------------------------------------------------
if [ -t 1 ]; then
    C_RESET='\033[0m' C_BOLD='\033[1m' C_DIM='\033[2m'
    C_PURPLE='\033[95m' C_CYAN='\033[36m' C_RED='\033[31m' C_GREEN='\033[32m'
else
    C_RESET='' C_BOLD='' C_DIM='' C_PURPLE='' C_CYAN='' C_RED='' C_GREEN=''
fi

header() { printf "\n${C_BOLD}${C_PURPLE}== %s${C_RESET}\n" "$*"; }
info()   { printf "${C_PURPLE}:: %s${C_RESET}\n" "$*"; }
ok()     { printf "  ${C_GREEN}%s${C_RESET}\n" "$*"; }
warn()   { printf "  ${C_RED}! %s${C_RESET}\n" "$*" >&2; }
die()    { printf "${C_RED}error: %s${C_RESET}\n" "$*" >&2; exit 1; }

# net_retry <label> <max-attempts> <cmd...>: run <cmd>, retrying on ANY
# failure. curl --retry only retries on connection-level/5xx trouble and will
# NOT retry HTTP 403, which is exactly what the GitHub API serves to
# unauthenticated clients from shared CI egress IPs (this took down the CI
# --fetch-rstl step with "error: cannot resolve the latest rstl.linuz release
# (network up?)"). Every kernel download therefore runs inside this attempt
# loop, in the same style as the chroot_pac() loop further down.
net_retry() {
    _nr_label=$1
    _nr_max=$2
    shift 2
    _nr_try=0
    until "$@"; do
        _nr_try=$(( _nr_try + 1 ))
        if [ "$_nr_try" -ge "$_nr_max" ]; then
            warn "$_nr_label failed after $_nr_max attempts"
            return 1
        fi
        warn "$_nr_label attempt $_nr_try failed; retrying"
        sleep 5
    done
    return 0
}

# resolve_rstl_release: set rstl_tag / rstl_asset / rstl_url for the latest
# rstl.linuz release. Primary path is the GitHub API (releases/latest). The
# API rate-limits unauthenticated requests from shared CI egress IPs with
# HTTP 403, which curl --retry does NOT retry, so the API call runs in the
# net_retry() loop above; if it still fails, fall back to the API-free HTML
# pages (separate quota): GET /releases/latest returns a 302 Location header
# carrying the tag, and /releases/expanded_assets/<tag> lists the download
# hrefs.
resolve_rstl_release() {
    rstl_tag=""
    rstl_asset=""
    rstl_url=""
    # 1) GitHub API lookup
    if net_retry "rstl.linuz release lookup (GitHub API)" 4 \
        curl -fsSL --connect-timeout 30 --max-time 120 -o "$cache/.rstl-release.json" \
        "https://api.github.com/repos/arozoid/rstl.linuz/releases/latest"; then
        rstl_json="$(cat "$cache/.rstl-release.json" 2>/dev/null)"
        rstl_tag="$(printf '%s\n' "$rstl_json" | sed -n 's/^  "tag_name": "\([^"]*\)",$/\1/p' | head -1)"
        # prefer the plain kernel archive; fall back to any .tar.zst
        rstl_asset="$(printf '%s\n' "$rstl_json" \
            | sed -n 's/^      "name": "\(rstl-linuz-daily-[0-9][0-9][0-9][0-9]\.[0-9][0-9]\.[0-9][0-9]\.tar\.zst\)",$/\1/p' | head -1)"
        [ -n "$rstl_asset" ] \
            || rstl_asset="$(printf '%s\n' "$rstl_json" \
                   | sed -n 's/^      "name": "\(rstl-linuz-.*\.tar\.zst\)",$/\1/p' | head -1)"
        rstl_url="$(printf '%s\n' "$rstl_json" | grep -A40 -F "\"name\": \"$rstl_asset\"" \
            | sed -n 's/^      "browser_download_url": "\([^"]*\)".*$/\1/p' | head -1)"
    fi
    if [ -n "$rstl_tag" ] && [ -n "$rstl_asset" ] && [ -n "$rstl_url" ]; then
        return 0
    fi
    # 2) API-free HTML fallback
    warn "rstl.linuz release lookup via GitHub API failed; using the HTML release pages"
    if net_retry "rstl.linuz release tag (HTML)" 4 \
        curl -fsS --connect-timeout 30 --max-time 120 -D "$cache/.rstl-loc" -o /dev/null \
        "https://github.com/arozoid/rstl.linuz/releases/latest"; then
        rstl_tag="$(sed -n 's#^[Ll]ocation: .*/releases/tag/\([^/]*\).*#\1#p' "$cache/.rstl-loc" | tr -d '\r' | head -1)"
    fi
    [ -n "$rstl_tag" ] || die "cannot resolve the latest rstl.linuz release (network up?)"
    if net_retry "rstl.linuz asset list (HTML)" 4 \
        curl -fsSL --connect-timeout 30 --max-time 120 \
        -o "$cache/.rstl-assets.html" \
        "https://github.com/arozoid/rstl.linuz/releases/expanded_assets/$rstl_tag"; then
        # prefer the plain kernel archive; fall back to any .tar.zst
        rstl_asset="$(grep -o 'href="[^"]*rstl-linuz-daily-[0-9][0-9][0-9][0-9]\.[0-9][0-9]\.[0-9][0-9]\.tar\.zst"' "$cache/.rstl-assets.html" \
            | sed 's#.*/##; s#"$##' | head -1)"
        [ -n "$rstl_asset" ] \
            || rstl_asset="$(grep -o 'href="[^"]*rstl-linuz-.*\.tar\.zst"' "$cache/.rstl-assets.html" \
                   | sed 's#.*/##; s#"$##' | head -1)"
    fi
    [ -n "$rstl_asset" ] || die "rstl.linuz latest release has no kernel tar.zst asset"
    rstl_url="https://github.com/arozoid/rstl.linuz/releases/download/$rstl_tag/$rstl_asset"
}

usage() {
    sed -n '4,/^#   -h, --help/p' "$0" | sed 's/^# //; s/^#//'
}

# ---------------------------------------------------------------------------
# arguments
# ---------------------------------------------------------------------------
target=""
requested_arch=""
flavor="minstall"
assume_yes=0
kernel_pkg="linux-cachyos"
kernel_vdpup=0
kernel_rstl=0
fetch_vdpup_mode=0
fetch_rstl_mode=0
stage_base=0
reuse_rootfs=""
opt_rstl_source=""
program="vim"
opt_firefox=0
opt_firmware=""
opt_modules_build=""
opt_modules_source=""
cache="${TMPDIR:-/tmp}/rstl-frugal-cache"
opt_pkgcache=""
opt_kernel_cache=""
rstl_inst_bin=""
password="${RSTL_FRUGAL_PASSWORD:-rstl}"
force=0

while [ "$#" -gt 0 ]; do
    case "$1" in
        -h|--help) usage; exit 0 ;;
        -a|--arch) [ "$#" -ge 2 ] || die "--arch requires v1|v2|v3|v4|auto"
            requested_arch="$2"; shift 2 ;;
        --arch=*) requested_arch="${1#*=}"; shift ;;
        -f|--flavor) [ "$#" -ge 2 ] || die "--flavor requires install|minstall|binstall|rstl-inst"
            flavor="$2"; shift 2 ;;
        --flavor=*) flavor="${1#*=}"; shift ;;
        -y|--yes) assume_yes=1; shift ;;
        -K|--kernel) [ "$#" -ge 2 ] || die "--kernel requires a package name (or 'vdpup')"
            kernel_pkg="$2"; shift 2 ;;
        --kernel=*) kernel_pkg="${1#*=}"; shift ;;
        --firmware) [ "$#" -ge 2 ] || die "--firmware requires a file"
            opt_firmware="$2"; shift 2 ;;
        --firmware=*) opt_firmware="${1#*=}"; shift ;;
        --modules-build-dir) [ "$#" -ge 2 ] || die "--modules-build-dir requires a directory"
            opt_modules_build="$2"; shift 2 ;;
        --modules-build-dir=*) opt_modules_build="${1#*=}"; shift ;;
        --modules-source) [ "$#" -ge 2 ] || die "--modules-source requires a directory"
            opt_modules_source="$2"; shift 2 ;;
        --modules-source=*) opt_modules_source="${1#*=}"; shift ;;
        --cache) [ "$#" -ge 2 ] || die "--cache requires a directory"
            cache="$2"; shift 2 ;;
        --cache=*) cache="${1#*=}"; shift ;;
        --pkgcache) [ "$#" -ge 2 ] || die "--pkgcache requires a directory"
            opt_pkgcache="$2"; shift 2 ;;
        --pkgcache=*) opt_pkgcache="${1#*=}"; shift ;;
        --kernel-cache) [ "$#" -ge 2 ] || die "--kernel-cache requires a directory"
            opt_kernel_cache="$2"; shift 2 ;;
        --kernel-cache=*) opt_kernel_cache="${1#*=}"; shift ;;
        --rstl-inst-bin) [ "$#" -ge 2 ] || die "--rstl-inst-bin requires a file"
            rstl_inst_bin="$2"; shift 2 ;;
        --rstl-inst-bin=*) rstl_inst_bin="${1#*=}"; shift ;;
        --password) [ "$#" -ge 2 ] || die "--password requires a value"
            password="$2"; shift 2 ;;
        --password=*) password="${1#*=}"; shift ;;
        --force) force=1; shift ;;
        --fetch-vdpup) fetch_vdpup_mode=1; shift ;;
        --fetch-rstl) fetch_rstl_mode=1; shift ;;
        --stage-base) stage_base=1; shift ;;
        --reuse-rootfs) [ "$#" -ge 2 ] || die "--reuse-rootfs requires a rootfs directory"
            reuse_rootfs="$2"; shift 2 ;;
        --reuse-rootfs=*) reuse_rootfs="${1#*=}"; shift ;;
        --program) [ "$#" -ge 2 ] || die "--program requires vim|mouse"
            program="$2"; shift 2 ;;
        --program=*) program="${1#*=}"; shift ;;
        --firefox) opt_firefox=1; shift ;;
        --rstl-source) [ "$#" -ge 2 ] || die "--rstl-source requires a directory"
            opt_rstl_source="$2"; shift 2 ;;
        --rstl-source=*) opt_rstl_source="${1#*=}"; shift ;;
        -*) die "unknown option: $1" ;;
        *) target="$1"; shift ;;
    esac
done

case "$kernel_pkg" in
    vdpup)   kernel_vdpup=1 ;;
    rstl)    kernel_rstl=1 ;;
esac

case "$program" in
    vim|mouse) ;;
    *) die "unknown program config: $program (use vim or mouse)" ;;
esac

case "$flavor" in
    install|minstall|binstall|rstl-inst) ;;
    *) die "unknown flavor: $flavor (use install, minstall, binstall or rstl-inst)" ;;
esac

# The upstream gitlab.com/firstrib/firstrib project no longer exists: its raw
# URLs now redirect to /users/sign_in (HTTP 403) and the GitLab API returns
# 404. The identical FirstRib assets are mirrored as Git LFS objects in
# arozoid/firstrib_backup; GitHub's media host serves the real bytes (a plain
# raw.githubusercontent.com URL would only return the LFS pointer).
firstrib_mirror="https://media.githubusercontent.com/media/arozoid/firstrib_backup/main"

# ---------------------------------------------------------------------------
# vdpup huge-kernel asset fetch (shared by --kernel vdpup builds and the
# standalone --fetch-vdpup mode used to wire a vdpup variant onto an existing
# rebuild's compressed rootfs without a full second build)
# ---------------------------------------------------------------------------
fetch_vdpup_assets() {
    vdpup_base="$firstrib_mirror"
    vdpup_initrd_url="$firstrib_mirror/initrd.gz"
    mkdir -p "$cache"
    _fetch_vdpup() {
        for spec in \
            "vmlinuz|$vdpup_base/vmlinuz" \
            "00modules.sfs|$vdpup_base/00modules.sfs" \
            "initrd.gz|$vdpup_initrd_url"; do
            f="${spec%%|*}"
            url="${spec#*|}"
            cached="$cache/vdpup-$f"
            [ -s "$cached" ] && continue
            if command -v curl >/dev/null 2>&1; then
                net_retry "vdpup $f download" 4 \
                    curl -fL --connect-timeout 30 --max-time 1200 --retry 3 --retry-delay 5 \
                    "$url" -o "$cached.part" || return 1
            else
                net_retry "vdpup $f download" 4 \
                    wget --timeout=30 --tries=3 -O "$cached.part" "$url" || return 1
            fi
            mv "$cached.part" "$cached"
        done
        return 0
    }
    if command -v flock >/dev/null 2>&1; then
        ( flock -x 9; _fetch_vdpup ) 9>"$cache/.vdpup.lock"
    else
        _fetch_vdpup
    fi
    [ -s "$cache/vdpup-vmlinuz" ]        || die "vdpup kernel download failed"
    [ -s "$cache/vdpup-00modules.sfs" ]  || die "vdpup modules download failed"
    [ -s "$cache/vdpup-initrd.gz" ]      || die "vdpup initrd download failed"
    ok "vdpup huge-kernel assets cached in $cache"
}

if [ "$fetch_vdpup_mode" -eq 1 ]; then
    fetch_vdpup_assets
    for f in vdpup-vmlinuz vdpup-00modules.sfs vdpup-initrd.gz; do
        printf '  %s (%s)\n' "$f" "$(du -h "$cache/$f" | cut -f1)"
    done
    exit 0
fi

# ---------------------------------------------------------------------------
# rstl kernel asset fetch + preparation
# ---------------------------------------------------------------------------
# The rstl kernel (github.com/arozoid/rstl.linuz release, the rstl.sway
# mainline 7.x kernel) has no pacman package: each release ships a -long
# tar.zst holding boot/vmlinuz-<kver> + config + lib/{firmware,modules}/<kver>
# (NOT usrmerge).  fetch_rstl_assets() resolves the LATEST release, downloads
# its -long archive, and reorganizes the tree from lib/ to usr/lib/ (usrmerge),
# re-squashing modules + firmware at zstd level 19.  The prepared assets are
# deposited in --cache as:
#   rstl-vmlinuz          kernel image
#   rstl-00modules.sfs    re-squashed modules (usrmerge layout, zstd 19)
#   rstl-modules          plain usrmerge modules tree (copied into the rootfs
#                         as /usr/lib/modules so mkFRkernel can build the
#                         initrd from it in the normal section 8 flow)
#   rstl-firmware.sfs     the release's firmware tree, usrmerge + zstd 19
#   rstl-fwdiff.sfs       only the rstl firmware files missing from the
#                         FirstRib 01firmware.sfs, usrmerge + zstd 19
#   rstl-initrd.gz        mkFRkernel initrd built from rstl-modules (shared by
#                         every flavor/config of the prepared release)
# --rstl-source DIR reuses a pre-extracted tree (boot/ + lib/ + config) and
# skips the GitHub resolution + download entirely.
# ---------------------------------------------------------------------------
build_rstl_initrd() {
    rstl_initrd_stamp="$cache/.rstl-initrd.src"
    rstl_skeleton="$cache/first-rib-initrd.gz"
    rstl_skeleton_url="$firstrib_mirror/initrd.gz"
    if [ -s "$rstl_skeleton" ]; then
        # Refresh conditionally so an upstream initrd change invalidates the
        # generated cache while unchanged builds transfer no payload.
        if curl -fL --connect-timeout 30 --max-time 300 --time-cond "$rstl_skeleton" \
            -o "$rstl_skeleton.part" "$rstl_skeleton_url"; then
            if [ -s "$rstl_skeleton.part" ]; then
                mv "$rstl_skeleton.part" "$rstl_skeleton"
            else
                rm -f "$rstl_skeleton.part" # HTTP 304: the cached copy is current
            fi
        else
            rm -f "$rstl_skeleton.part"
            warn "could not refresh FirstRib initrd skeleton; using the cached copy"
        fi
    else
        curl -fL --connect-timeout 30 --max-time 300 --retry 3 --retry-delay 5 \
            -o "$rstl_skeleton.part" "$rstl_skeleton_url" \
            || die "could not download the FirstRib initrd skeleton"
        mv "$rstl_skeleton.part" "$rstl_skeleton"
    fi
    [ -s "$rstl_skeleton" ] || die "FirstRib initrd skeleton is empty"
    rstl_initrd_tok="$rstl_tok|$(sha256sum "$rstl_skeleton" | awk '{print $1}')|$(sha256sum "$REPO/mkFRkernel" | awk '{print $1}')"
    if [ -s "$cache/rstl-initrd.gz" ] \
        && [ "$(cat "$rstl_initrd_stamp" 2>/dev/null)" = "$rstl_initrd_tok" ]; then
        ok "rstl initrd already prepared ($rstl_asset)"
        return 0
    fi
    info "building rstl initrd.gz (mkFRkernel)"
    rstl_iw="$cache/.rstl-initrd"
    rm -rf "$rstl_iw"
    mkdir -p "$rstl_iw"
    cp -a "$rstl_skeleton" "$rstl_iw/initrd-latest.gz"
    if ! ( cd "$rstl_iw" \
        && "$REPO/mkFRkernel" initrd-latest.gz "$cache/rstl-modules" gz >mkFRkernel.log 2>&1 ); then
        cat "$rstl_iw/mkFRkernel.log" >&2
        rm -rf "$rstl_iw"
        die "mkFRkernel failed for the rstl module tree"
    fi
    mv "$rstl_iw/initrd-latest.img" "$cache/rstl-initrd.gz"
    rm -rf "$rstl_iw"
    printf '%s\n' "$rstl_initrd_tok" > "$rstl_initrd_stamp.part"
    mv "$rstl_initrd_stamp.part" "$rstl_initrd_stamp"
    ok "rstl initrd.gz -> $(du -h "$cache/rstl-initrd.gz" | cut -f1)"
}

fetch_rstl_assets() {
    mkdir -p "$cache"
    if [ -n "$opt_rstl_source" ]; then
        rstl_src="$opt_rstl_source"
        [ -d "$rstl_src" ] || die "--rstl-source dir not found: $rstl_src"
        info "rstl kernel: using pre-extracted tree $rstl_src"
    else
        info "resolving latest rstl.linuz release (github.com/arozoid/rstl.linuz)"
        resolve_rstl_release

        rstl_tok="$rstl_tag|$rstl_asset"
        # Prepared assets are deterministic: same release archive in, same
        # vmlinuz/modules/firmware out. The workflow builds several kernels per
        # job and calls this for every one, so re-extracting and re-squashing
        # the 245M firmware at zstd 19 every time is pure waste. Reuse the
        # prepared set when it still belongs to the resolved release.
        rstl_assets_stamp="$cache/.rstl-assets.src"
        if [ -s "$cache/rstl-vmlinuz" ] && [ -s "$cache/rstl-00modules.sfs" ] \
            && [ -s "$cache/rstl-firmware.sfs" ] \
            && [ -s "$cache/rstl-fwdiff.sfs" ] \
            && [ -d "$cache/rstl-modules/usr/lib/modules" ] \
            && [ "$(cat "$rstl_assets_stamp" 2>/dev/null)" = "$rstl_tok" ]; then
            ok "rstl assets already prepared ($rstl_asset)"
            build_rstl_initrd
            return 0
        fi
        rstl_cached="$cache/rstl-kernel.tar.zst"
        rstl_stamp="$cache/.rstl-kernel.src"
        if [ -s "$rstl_cached" ] && [ "$(cat "$rstl_stamp" 2>/dev/null)" = "$rstl_tok" ]; then
            info "rstl kernel archive already cached ($rstl_asset)"
        else
            info "downloading $rstl_asset"
            if command -v curl >/dev/null 2>&1; then
                net_retry "rstl kernel archive download" 4 \
                    curl -fL --connect-timeout 30 --max-time 3000 --retry 3 --retry-delay 5 \
                    "$rstl_url" -o "$rstl_cached.part" || return 1
            else
                net_retry "rstl kernel archive download" 4 \
                    wget --timeout=30 --tries=3 -O "$rstl_cached.part" "$rstl_url" || return 1
            fi
            mv "$rstl_cached.part" "$rstl_cached"
            printf '%s\n' "$rstl_tok" > "$rstl_stamp"
        fi
        # extract the archive (GNU tar auto-detects zstd)
        rstl_work="$cache/.rstl-extract"
        rm -rf "$rstl_work"
        mkdir -p "$rstl_work"
        tar -xf "$rstl_cached" -C "$rstl_work" || die "rstl kernel archive extraction failed"
        rstl_src="$rstl_work"
    fi

    # --- reorganize + re-squash (usrmerge, zstd 19) -------------------------
    rstl_vml="$(ls -1 "$rstl_src"/boot/vmlinuz-* 2>/dev/null | head -1)"
    [ -n "$rstl_vml" ] || die "rstl kernel: no boot/vmlinuz-* found"
    rstl_modver="$(ls -1 "$rstl_src/lib/modules" 2>/dev/null | grep -v '^\.' | head -1)"
    [ -n "$rstl_modver" ] || die "rstl kernel: no lib/modules/<ver> found"
    [ -d "$rstl_src/lib/firmware" ] || die "rstl kernel: no lib/firmware found"

    # plain usrmerge modules dir ($cache/rstl-modules/<ver>) for mkFRkernel
    rm -rf "$cache/rstl-modules"
    mkdir -p "$cache/rstl-modules/usr/lib/modules"
    cp -a "$rstl_src/lib/modules/$rstl_modver" "$cache/rstl-modules/usr/lib/modules/"
    # re-squashed 00modules.sfs (usrmerge, zstd 19) shipped in the frugal; the
    # source keeps the usr/ prefix so the archive lays out at usr/lib/modules
    # (w_init mounts NN=00 as an overlay layer, so a bare lib/modules root
    # would not be found)
    rm -f "$cache/rstl-00modules.sfs"
    mksquashfs "$cache/rstl-modules" "$cache/rstl-00modules.sfs" \
        -noappend -comp zstd -Xcompression-level 19 -no-progress >/dev/null
    # kernel image
    cp -a "$rstl_vml" "$cache/rstl-vmlinuz"
    # firmware: convert lib/ -> usr/lib/ and re-squash at zstd 19
    rstl_fww="$cache/.rstl-fw"
    rm -rf "$rstl_fww"
    mkdir -p "$rstl_fww/usr/lib"
    cp -a "$rstl_src/lib/firmware" "$rstl_fww/usr/lib/firmware"
    rm -f "$cache/rstl-firmware.sfs"
    mksquashfs "$rstl_fww" "$cache/rstl-firmware.sfs" \
        -noappend -comp zstd -Xcompression-level 19 -no-progress >/dev/null

    # Build a small rstl-only firmware overlay (02rstl-fw.sfs): the FirstRib
    # 01firmware.sfs is shared with cachyos/vdpup, so shipping the full 254M
    # rstl firmware tree as 01firmware.sfs duplicated ~144M of blobs. Keep only
    # files that differ from or are absent in the FirstRib firmware layer, and
    # replace 01firmware.sfs with the stock layer at assembly time. If the
    # FirstRib layer is unavailable, fall back to the full rstl-firmware.sfs.
    rm -f "$cache/rstl-fwdiff.sfs"
    base_fw="$cache/01firmware.sfs"
    if [ ! -s "$base_fw" ] && command -v curl >/dev/null 2>&1; then
        curl -fsSL --connect-timeout 30 --max-time 1800 --retry 3 --retry-delay 5 \
            "$firstrib_mirror/01firmware.sfs" -o "$base_fw.part" 2>/dev/null \
            && mv "$base_fw.part" "$base_fw" || rm -f "$base_fw.part"
    fi
    if [ -s "$base_fw" ] && command -v unsquashfs >/dev/null 2>&1; then
        base_extract="$cache/.rstl-fwbase"
        rm -rf "$base_extract"
        mkdir -p "$base_extract"
        if unsquashfs -f -d "$base_extract" "$base_fw" >/dev/null 2>&1; then
            # Normalize both trees to usr/lib/firmware for byte-for-byte diff.
            case "$base_extract" in /*) ;; *) base_extract="$PWD/$base_extract" ;; esac
            base_dir="$base_extract/usr/lib/firmware"
            [ -d "$base_dir" ] || base_dir="$base_extract/lib/firmware"
            [ -d "$base_dir" ] || base_dir="$base_extract/firmware"
            if [ -d "$base_dir" ]; then
                diffw="$cache/.rstl-fwdiff"
                rm -rf "$diffw"
                mkdir -p "$diffw/usr/lib/firmware"
                rstl_fw_dir="$PWD/$rstl_fww/usr/lib/firmware"
                ( cd "$rstl_fw_dir" && find . -type f -print0 ) \
                    | while IFS= read -r -d '' rel; do
                        rel="${rel#./}"
                        src="$rstl_fw_dir/$rel"
                        target="$base_dir/$rel"
                        if [ ! -f "$target" ] || ! cmp -s "$src" "$target"; then
                            mkdir -p "$diffw/usr/lib/firmware/$(dirname "$rel")"
                            cp -a "$src" "$diffw/usr/lib/firmware/$rel"
                        fi
                    done
                # find | while runs in a subshell on some shells, but the loop
                # above writes to $diffw on disk, not to shell variables
                mksquashfs "$diffw" "$cache/rstl-fwdiff.sfs" \
                    -noappend -comp zstd -Xcompression-level 19 -no-progress >/dev/null
                ok "rstl firmware overlay -> $(du -h "$cache/rstl-fwdiff.sfs" | cut -f1)"
                rm -rf "$diffw"
            fi
        fi
        rm -rf "$base_extract"
    fi
    rm -rf "$rstl_fww"

    if [ -z "$opt_rstl_source" ]; then
        # stamp last: an interrupted preparation must never be mistaken for a
        # complete one
        printf '%s\n' "$rstl_tok" > "$rstl_assets_stamp"
    fi
    [ -n "$opt_rstl_source" ] || rm -rf "$rstl_work"
    ok "rstl assets ready: vmlinuz $(du -h "$cache/rstl-vmlinuz" | cut -f1), \
00modules.sfs $(du -h "$cache/rstl-00modules.sfs" | cut -f1), \
firmware $(du -h "$cache/rstl-firmware.sfs" | cut -f1), \
overlay $(du -h "$cache/rstl-fwdiff.sfs" | cut -f1), kernel $rstl_modver"
    if [ -z "$opt_rstl_source" ]; then
        build_rstl_initrd
    fi
}

if [ "$fetch_rstl_mode" -eq 1 ]; then
    fetch_rstl_assets
    for f in rstl-vmlinuz rstl-00modules.sfs rstl-firmware.sfs rstl-fwdiff.sfs rstl-initrd.gz; do
        [ -e "$cache/$f" ] && printf '  %s (%s)\n' "$f" "$(du -h "$cache/$f" | cut -f1)"
    done
    printf '  rstl-modules/ (plain tree, %s)\n' "$(du -sh "$cache/rstl-modules" | cut -f1)"
    exit 0
fi

# ---------------------------------------------------------------------------
# preflight
# ---------------------------------------------------------------------------
[ "$(id -u)" -eq 0 ] || die "must be run as root (pacstrap / mksquashfs need it)"
for cmd in basestrap arch-chroot mksquashfs unsquashfs; do
    command -v "$cmd" >/dev/null 2>&1 || die "'$cmd' not found (install Artix install tools + squashfs-tools)"
done
command -v wget >/dev/null 2>&1 || die "'wget' not found (mkFRkernel needs it to fetch the skeleton initrd)"
[ -x "$REPO/mkFRkernel" ] || die "missing mkFRkernel next to this script"

if [ -z "$target" ]; then
    printf 'Enter frugal target directory [rstl.frugal]: '
    read -r ans || :
    target="${ans:-rstl.frugal}"
fi
case "$target" in
    /|*/*) ;;                # absolute path or contains '/' -> use as-is
    *) target="./$target" ;; # bare name -> current directory
esac
name="$(basename "$target")"
[ -n "$name" ] || die "invalid target directory: $target"

if [ -e "$target" ] && [ -n "$(ls -A "$target" 2>/dev/null)" ] && [ "$force" -eq 0 ]; then
    die "target '$target' is not empty (use --force to rebuild into it)"
fi

export FLAG_YES=""
if [ "$assume_yes" -eq 1 ]; then FLAG_YES="--yes"; fi

ROOTFS="$target/07rootfs"
if [ -n "$reuse_rootfs" ]; then
    ROOTFS="${reuse_rootfs%/}"
fi
[ "$stage_base" -eq 1 ] && [ -n "$reuse_rootfs" ] && \
    die "--stage-base and --reuse-rootfs are mutually exclusive"
mkdir -p "$target"

# ---------------------------------------------------------------------------
# x86-64 level detection (same heuristics as rootfs-common.sh)
# ---------------------------------------------------------------------------
detect_level() {
    _l="$(/lib/ld-linux-x86-64.so.2 --help 2>/dev/null || /lib64/ld-linux-x86-64.so.2 --help 2>/dev/null)"
    case "$_l" in
        *'x86-64-v4 (supported, searched)'*) echo 4 ;;
        *'x86-64-v3 (supported, searched)'*) echo 3 ;;
        *'x86-64-v2 (supported, searched)'*) echo 2 ;;
        *) echo 1 ;;
    esac
}
ask_level() {
    case "${requested_arch:-}" in
        v1|v2|v3|v4) echo "${requested_arch#v}"; return 0 ;;
        auto|"") detect_level; return 0 ;;
    esac
    die "bad --arch value: ${requested_arch}"
}

arch_level="$(ask_level)"
pacman_conf_name="pacman-v${arch_level}.conf"
[ -f "$REPO/$pacman_conf_name" ] || die "missing $pacman_conf_name for x86-64-v$arch_level"
[ -f "$REPO/pacman-artix-bootstrap.conf" ] || die "missing pacman-artix-bootstrap.conf"
info "x86-64-v$arch_level -> $pacman_conf_name; flavor: $flavor; kernel: $kernel_pkg"

# ---------------------------------------------------------------------------
# 1. basestrap a runit Artix base rootfs (optimized repos come next)
# ---------------------------------------------------------------------------
SELF_BIND=0
PKGCACHE_MOUNTED=0
# The shared package cache is mounted inside the rootfs, so it must be
# unmounted before the rootfs itself. Doing it in the exit trap covers failures
# as well as the normal end of the build.
pkgcache_unmount() {
    [ "$PKGCACHE_MOUNTED" -eq 1 ] || return 0
    if umount "$ROOTFS/var/cache/pacman/pkg" 2>/dev/null; then
        PKGCACHE_MOUNTED=0
        return 0
    fi
    warn "could not unmount '$ROOTFS/var/cache/pacman/pkg'"
    return 1
}
cleanup() {
    pkgcache_unmount || true
    if [ "$SELF_BIND" -eq 1 ]; then
        umount "$ROOTFS" 2>/dev/null || true
    fi
}
trap cleanup EXIT

header "Preparing rootfs at '$ROOTFS'"
if [ -n "$reuse_rootfs" ]; then
    [ -d "$ROOTFS" ] || die "--reuse-rootfs '$ROOTFS' is not a directory"
    info "reusing base rootfs '$ROOTFS' (skip basestrap / repo bootstrap / -Syu / kernel)"
else
    mkdir -p "$ROOTFS"
    basestrap -C "$REPO/pacman-artix-bootstrap.conf" -K "$ROOTFS" --noconfirm base runit runit-rc elogind-runit sudo git artix-archlinux-support archlinux-mirrorlist
    # marker so minstall / binstall may run as root inside a rootfs
    touch "$ROOTFS/etc/.rstl-sway-rootfs"
fi

# make sure DNS works inside the chroot while pacman talks to the mirrors
if [ -s /etc/resolv.conf ]; then
    cp -a /etc/resolv.conf "$ROOTFS/etc/resolv.conf"
fi
if [ ! -s "$ROOTFS/etc/resolv.conf" ]; then
    printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\n' > "$ROOTFS/etc/resolv.conf"
fi

# keep laptop lid close from suspending (systemd-logind / elogind)
for _logind_dir in "$ROOTFS/etc/systemd/logind.conf.d" "$ROOTFS/etc/elogind/logind.conf.d"; do
    mkdir -p "$_logind_dir"
    cat > "$_logind_dir/rstl-lid.conf" <<'EOF'
[Login]
HandleLidSwitch=ignore
HandleLidSwitchExternalPower=ignore
HandleLidSwitchDocked=ignore
EOF
done
ok "lid close will not suspend (logind/elogind drop-in)"

# a self bind-mount gives arch-chroot a clean root mountpoint for pacman
mount --bind "$ROOTFS" "$ROOTFS"
SELF_BIND=1

# A shared pacman cache keeps the initial -Syu/-S and every later flavor install
# from re-downloading the same archives. It lives outside the rootfs tree (the
# workflow caches it between jobs) and is bind-mounted over the rootfs cache
# dir. pkgcache_unmount() runs before the frugal is assembled or the base
# rootfs is tarred, so the packages never enter the image.
if [ -n "$opt_pkgcache" ]; then
    mkdir -p "$opt_pkgcache" "$ROOTFS/var/cache/pacman/pkg"
    if mount --bind "$opt_pkgcache" "$ROOTFS/var/cache/pacman/pkg"; then
        PKGCACHE_MOUNTED=1
        info "sharing pacman package cache '$opt_pkgcache' (kept out of the image)"
    else
        warn "could not bind-mount '$opt_pkgcache'; downloads stay per-build"
    fi
fi

# ---------------------------------------------------------------------------
# 2. install the ALHP mirrorlist and CachyOS keyring + mirrorlists, then swap in
#    the Artix + Arch compatibility + ALHP + CachyOS pacman.conf
# ---------------------------------------------------------------------------
bootstrap_cachyos() {
    info "installing CachyOS keyring + mirrorlists into '$ROOTFS'"
    base="https://mirror.cachyos.org/repo/x86_64/cachyos"
    listing="$(curl -fsSL --connect-timeout 20 --max-time 120 --retry 3 --retry-delay 5 "$base/")" || die "cannot fetch $base/ (network up?)"
    pkgs=""
    for stem in cachyos-keyring cachyos-mirrorlist cachyos-v3-mirrorlist cachyos-v4-mirrorlist; do
        pkg="$(printf '%s\n' "$listing" | grep -oE "${stem}-[0-9]+[^\"<]*?-any\.pkg\.tar\.zst" | sort -V | tail -1)"
        [ -n "$pkg" ] || die "could not find $stem on CachyOS mirror"
        pkgs="$pkgs $base/$pkg"
    done
    arch-chroot "$ROOTFS" pacman-key --init
    arch-chroot "$ROOTFS" pacman-key --populate archlinux
    # LocalFileSigLevel is Optional in the bootstrap config, so the keyring
    # package can be installed before its key is trusted. Installing it first
    # lets --populate import the CachyOS signing key from the package itself
    # (no keyserver round-trip, which used to be the slowest/flakiest step).
    # If a mirror somehow rejects the local package, fall back to fetching the
    # key explicitly so the build does not depend on one code path.
    if ! arch-chroot "$ROOTFS" pacman -U --noconfirm --needed $pkgs; then
        warn "keyring package install failed; trusting the CachyOS key via keyserver"
        mkdir -p "$ROOTFS/root/.gnupg"
        printf 'keyserver timeout 30\n' > "$ROOTFS/root/.gnupg/dirmngr.conf"
        arch-chroot "$ROOTFS" pacman-key --recv-keys F3B607488DB35A47 --keyserver keyserver.ubuntu.com
        arch-chroot "$ROOTFS" pacman-key --lsign-key F3B607488DB35A47
        arch-chroot "$ROOTFS" pacman -U --noconfirm --needed $pkgs
    fi
    arch-chroot "$ROOTFS" pacman-key --populate cachyos 2>/dev/null || true
    ok "CachyOS keyring + mirrorlists installed"
}

# ALHP signs its repos with BC3993A9EBDD40E5C242D72F0FE58E8D1B980E51, which is
# not in archlinux-keyring or cachyos-keyring. Without importing + locally
# signing it, pacman refuses core-x86-64-v2 / v3 databases
# ("key ... is unknown"), every optimized-repo download 404s, and the installer
# silently produces a rootfs with no desktop. Import it from a keyserver with
# retries and fail the build if it cannot be trusted.
bootstrap_alhp_key() {
    alhp_key="BC3993A9EBDD40E5C242D72F0FE58E8D1B980E51"
    if arch-chroot "$ROOTFS" pacman-key --list-keys "$alhp_key" 2>/dev/null \
        | grep -qi "alhp"; then
        return 0
    fi
    info "importing + locally signing ALHP key $alhp_key"
    mkdir -p "$ROOTFS/root/.gnupg"
    printf 'keyserver timeout 30\n' > "$ROOTFS/root/.gnupg/dirmngr.conf"
    attempt=0
    until arch-chroot "$ROOTFS" pacman-key --recv-keys "$alhp_key" \
        --keyserver keyserver.ubuntu.com >/dev/null 2>&1; do
        attempt=$((attempt + 1))
        if [ "$attempt" -ge 4 ]; then
            die "could not import ALHP signing key $alhp_key from keyserver"
        fi
        warn "ALHP key import failed (attempt ${attempt}); retrying"
        sleep 5
    done
    arch-chroot "$ROOTFS" pacman-key --lsign-key "$alhp_key" >/dev/null 2>&1 \
        || die "could not locally sign ALHP key $alhp_key"
    ok "ALHP signing key trusted"
}

if [ -z "$reuse_rootfs" ]; then
    bootstrap_cachyos
    bootstrap_alhp_key

    install -Dm644 "$REPO/alhp-mirrorlist" "$ROOTFS/etc/pacman.d/alhp-mirrorlist"

    cp -a "$REPO/$pacman_conf_name" "$ROOTFS/etc/pacman.conf"

# The linux-cachyos kernel package is ~150MB; the CDN edge the build container
# happens to hit can serve a truncated copy of it, which torches the whole
# -Syu/-S transaction (PGP verify fails on every retry).  Pre-download it on
# the host into the rootfs pacman cache, byte-verified against the sha256 in
# the mirror's repo db, so the chroot pacman never has to pull that one file
# from its (often flaky) first-hop mirror.
kernel_pkg_cache_guard=""
kernel_pkg_db_sha=""
kernel_pkg_mirror_sha=""
preload_kernel_pkg() {
    [ "$kernel_pkg" = "linux-cachyos" ] || return 0
    local tier repo dbname
    case "$arch_level" in
        1|2) tier="x86_64";    repo="cachyos";    dbname="cachyos.db" ;;
        3)   tier="x86_64_v3"; repo="cachyos-v3"; dbname="cachyos-v3.db" ;;
        *)   return 0 ;;
    esac
    local tmp
    tmp="$(mktemp -d)" || die "cannot mktemp for kernel preload"
    trap 'rm -rf "$tmp"' RETURN
    local base
    base="https://mirror.cachyos.org/repo/$tier/$repo"
    if ! curl -fsSL --connect-timeout 20 --max-time 180 --retry 3 --retry-delay 5 \
        -o "$tmp/$dbname" "$base/$dbname"; then
        warn "cannot fetch $base/$dbname to resolve $kernel_pkg; falling back to chroot pacman"
        return 0
    fi
    local entry
    entry="$(zstd -dc "$tmp/$dbname" | tar -tf - | grep -E '^linux-cachyos-[0-9][^/]*/desc$' | sed 's|/desc$||' | sort -V | tail -1)"
    [ -n "$entry" ] || return 0
    zstd -dc "$tmp/$dbname" | tar -xf - -C "$tmp" "$entry/desc" 2>/dev/null || return 0
    [ "$(awk '/^%NAME%/{getline;print;exit}' "$tmp/$entry/desc")" = "linux-cachyos" ] || return 0
    local filename sha csize
    filename="$(awk '/^%FILENAME%/{getline;print;exit}' "$tmp/$entry/desc")"
    sha="$(awk '/^%SHA256SUM%/{getline;print;exit}' "$tmp/$entry/desc")"
    csize="$(awk '/^%CSIZE%/{getline;print;exit}' "$tmp/$entry/desc")"
    case "$filename" in *"-$tier.pkg.tar.zst") ;; *) return 0 ;; esac
    [ -n "$sha" ] || return 0
    kernel_pkg_db_sha="$sha"
    local cache_dir target
    cache_dir="$ROOTFS/var/cache/pacman/pkg"
    mkdir -p "$cache_dir" 2>/dev/null || return 0
    target="$cache_dir/$filename"
    if [ -f "$target" ] && [ "$(sha256sum "$target" | awk '{print $1}')" = "$sha" ]; then
        ok "kernel package already cached + verified: $filename ($csize bytes)"
        kernel_pkg_cache_guard="$filename"
        return 0
    fi
    info "preloading $kernel_pkg -> $filename (sha256 verified against repo db)"
    local mirror
    for mirror in "$base" "https://cdn77.cachyos.org/repo/$tier/$repo" "https://us.cachyos.org/repo/$tier/$repo"; do
        rm -f "$target" "$target.sig"
        if curl -fsSL --connect-timeout 20 --max-time 900 --retry 2 --retry-delay 5 \
            -o "$target" "$mirror/$filename"; then
            kernel_pkg_mirror_sha="$(sha256sum "$target" | awk '{print $1}')"
            if [ "$kernel_pkg_mirror_sha" = "$sha" ]; then
                curl -fsSL --max-time 60 -o "$target.sig" "$mirror/$filename.sig" 2>/dev/null || true
                ok "kernel package preloaded + verified: $filename"
                kernel_pkg_cache_guard="$filename"
                return 0
            fi
        fi
    done
    rm -f "$target" "$target.sig"
    warn "kernel preload failed from all mirrors; falling back to chroot pacman retries"
}
preload_kernel_pkg

# if the repo db and every mirror payload disagree for the kernel package, the
# package was rebuilt without the db being republished: no pacman retry can
# help, so fail now with the evidence instead of burning four 150MB downloads.
if [ -n "$kernel_pkg_db_sha" ] && [ -z "$kernel_pkg_cache_guard" ] && [ -n "$kernel_pkg_mirror_sha" ]; then
    die "repo db sha256=${kernel_pkg_db_sha} but mirror payload sha256=${kernel_pkg_mirror_sha} for $kernel_pkg: CachyOS rebuilt the package without republishing the repo db (rebuild raced the db sync). No retry can fix this - wait for their re-sync/version bump, or run 'pacman -Sy' on a host to smoke-test."
fi

# retry a chroot pacman transaction against transient mirror/CDN trouble. A
# mirror occasionally serves a truncated/corrupt package (PGP verification
# fails, pacman asks to delete the cached file and re-fetches, still broken):
# purge the poisoned cache between attempts so the corrupt artifact is never
# reused, and attribute the final failure with a helpful message instead of a
# bare set -e abort.
chroot_pac() {
    attempt=0
    until arch-chroot "$ROOTFS" pacman "$@"; do
        attempt=$((attempt + 1))
        if [ "$attempt" -ge 4 ]; then
            if [ -n "$kernel_pkg_db_sha" ] && [ -n "$kernel_pkg_cache_guard" ] \
                && [ -f "$ROOTFS/var/cache/pacman/pkg/$kernel_pkg_cache_guard" ]; then
                actual="$(sha256sum "$ROOTFS/var/cache/pacman/pkg/$kernel_pkg_cache_guard" | awk '{print $1}')"
                if [ "$actual" != "$kernel_pkg_db_sha" ]; then
                    die "repo db sha256=${kernel_pkg_db_sha} but mirror payload sha256=${actual} for $kernel_pkg: CachyOS rebuilt the package without republishing the repo db (rebuild raced the db sync). No retry can fix this - wait for their re-sync/version bump, or run 'pacman -Sy' on a host to smoke-test."
                fi
            fi
            die "chroot pacman '$*' failed after ${attempt} attempts (mirror/CDN serving corrupt packages?)"
        fi
        warn "chroot pacman '$*' failed (attempt ${attempt}); clearing package cache + retrying"
        find "$ROOTFS/var/cache/pacman/pkg" -mindepth 1 -maxdepth 1 \
            ! -name "$kernel_pkg_cache_guard" ! -name "$kernel_pkg_cache_guard.sig" \
            -delete 2>/dev/null || true
        sleep 10
    done
}

info "syncing + upgrading the rootfs (CachyOS repos)"
chroot_pac -Syu --noconfirm
fi

# ---------------------------------------------------------------------------
# 3. kernel: linux-cachyos (default), FirstRib huge kernel "vdpup"
#    (kernel 6.1.52-vdpup, a retro LTS build), or the "rstl" kernel
#    (github.com/arozoid/rstl.linuz latest release, 7.x, the rstl.sway
#    mainline).  vdpup and rstl have no pacman package: their vmlinuz + module
#    trees come as stock assets, so the vanilla `linux` that base pulled in is
#    dropped and no arch kernel package is installed at all.
# ---------------------------------------------------------------------------
header "Installing kernel $kernel_pkg"
if [ "$kernel_vdpup" -eq 1 ]; then
    [ -z "$reuse_rootfs" ] && arch-chroot "$ROOTFS" pacman -Rns --noconfirm linux >/dev/null 2>&1 || true
    ok "vdpup: no pacman kernel; huge-kernel assets fetched below"
elif [ "$kernel_rstl" -eq 1 ]; then
    [ -z "$reuse_rootfs" ] && arch-chroot "$ROOTFS" pacman -Rns --noconfirm linux >/dev/null 2>&1 || true
    ok "rstl: no pacman kernel; rstl.linuz kernel assets fetched below"
else
    if [ -n "$reuse_rootfs" ]; then
        info "reuse: linux-cachyos already installed (modules from base rootfs)"
    else
        chroot_pac -S --noconfirm "$kernel_pkg"
        if [ "$kernel_pkg" != "linux" ] && [ -d "$ROOTFS/usr/lib/modules" ]; then
            arch-chroot "$ROOTFS" pacman -Rns --noconfirm linux >/dev/null 2>&1 || true
        fi
    fi
    kernelver="$(ls -1 "$ROOTFS/usr/lib/modules" | tail -1)"
    ok "kernel modules: $kernelver"
fi

# --- FirstRib huge kernel "vdpup": fetch kernel + modules + initrd ----------
# Pure drop-in of the stock huge-kernel assets from the URLs in the original
# mkfrugal script - nothing is rebuilt, extracted or recompressed (no
# mkFRkernel, no re-squash): the three boot files are copied straight into the
# frugal in section 8, so the only cost is the (cached) download.
if [ "$kernel_vdpup" -eq 1 ]; then
    fetch_vdpup_assets
    kernelver="6.1.52-vdpup"
    ok "kernel assets ready: $kernelver (stock FirstRib huge kernel)"
fi

# --- "rstl" kernel: fetch + install modules into the rootfs ----------------
# The rstl kernel (github.com/arozoid/rstl.linuz latest release, 7.x) has no
# pacman package and no paired initrd.  fetch_rstl_assets() downloads the
# release's -long tar.zst and reorganizes the tree to usrmerge.  The modules
# are copied into the rootfs so the standard mkFRkernel workflow (section 8)
# can build the initrd with the rstl kernel's modules baked in, and squash
# 00modules.sfs.
if [ "$kernel_rstl" -eq 1 ]; then
    fetch_rstl_assets
    kernelver="$(ls -1 "$cache/rstl-modules/usr/lib/modules" | head -1)"
    rm -rf "$ROOTFS/usr/lib/modules"
    mkdir -p "$ROOTFS/usr/lib/modules"
    cp -a "$cache/rstl-modules"/usr/lib/modules/. "$ROOTFS/usr/lib/modules/"
    ok "rstl modules installed into rootfs: $kernelver"
fi

# ---------------------------------------------------------------------------
# 4. basic system identity (hostname, locale, hosts)
# ---------------------------------------------------------------------------
header "Writing basic system identity"
printf 'rstl\n' > "$ROOTFS/etc/hostname"
printf '127.0.0.1   localhost\n::1         localhost\n' > "$ROOTFS/etc/hosts"
printf 'en_US.UTF-8 UTF-8\n' > "$ROOTFS/etc/locale.gen"
arch-chroot "$ROOTFS" locale-gen >/dev/null 2>&1 || true
printf 'LANG=en_US.UTF-8\n' > "$ROOTFS/etc/locale.conf"
ln -sfn /usr/share/zoneinfo/UTC "$ROOTFS/etc/localtime" 2>/dev/null || true
rm -f "$ROOTFS/etc/localtime.bak" 2>/dev/null || true

# ---------------------------------------------------------------------------
# 5. stage the dotfiles repository (for root AND as the installer source)
# ---------------------------------------------------------------------------
copy_repo() {
    dest="$1"
    mkdir -p "$dest"
    # Purge the destination before copying: the staged tree must be exactly the
    # repository, not the repository plus whatever an earlier build left behind
    # (--force / --reuse-rootfs re-stage into an existing rootfs, and a file
    # removed from the repository would otherwise keep applying forever). The
    # directory itself is kept - /root/.config/rstl.sway symlinks into it.
    find "$dest" -mindepth 1 -maxdepth 1 -exec rm -rf {} + 2>/dev/null || true
    # Exclude build/CI workspace artifacts, which can be GB in CI (cache
    # firmware, stage/ + base/ rootfs trees with pacman caches, dist/,
    # baserootfs-*.tar.zst artifacts, build.log) — they must never ship in
    # staged dotfiles. base/ and stage/ also hold an in-progress rootfs that
    # tar would otherwise stream INTO the staged tree while reading it.
    tar --exclude='./build_work' \
        --exclude='./build_output' \
        --exclude='./rstl-inst/target' \
        --exclude='./rstl-pick/target' \
        --exclude='./cache' \
        --exclude='./stage' \
        --exclude='./base' \
        --exclude='./dist' \
        --exclude='./build.log' \
        --exclude='./*.tar.zst' \
        --exclude='./*.sfs' \
        --exclude='./.git' \
        --exclude='./.gitmodules' \
        --exclude='./.gitignore' \
        --exclude='./.rstl-edition' \
        -C "$REPO" -cf - . | tar -C "$dest" -xf -
}

# trim_git_dirs PATH... - strip nested VCS metadata from staged dotfiles.
# Keeps the frugal (and therefore the ISO, which reuses this rootfs) free of
# the repo's .git tree so the built image stays lean.
trim_git_dirs() {
    for d in "$@"; do
        [ -e "$d" ] || continue
        find "$d" \( -type d -name .git -o -name .gitmodules -o -name .gitignore \) \
            -prune -exec rm -rf {} + 2>/dev/null || true
    done
}

info "staging dotfiles into /etc/skel/.config/rstl.sway (single copy)"
copy_repo "$ROOTFS/etc/skel/.config/rstl.sway"
trim_git_dirs "$ROOTFS/etc/skel"
chmod +x "$ROOTFS/etc/skel/.config/rstl.sway"/bin/* \
         "$ROOTFS/etc/skel/.config/rstl.sway"/ratl/rstl-* \
         "$ROOTFS/etc/skel/.config/rstl.sway"/scripts/*.sh 2>/dev/null || true
# root does NOT get a second copy: /root/.config/rstl.sway is a link into the
# skel tree, so every root flow (minstall/binstall run as root, the
# rustle scaffolding copies, the root desktop) reads/writes the ONE repo copy. New
# users pick it up through skel; rstl-first-login skips root at boot
# ($HOME != /root guard), so the skel template stays pristine.
mkdir -p "$ROOTFS/root/.config"
ln -sfn /etc/skel/.config/rstl.sway "$ROOTFS/root/.config/rstl.sway"

# --- first-login hook: one-shot per-user desktop setup on first login -------
# /etc/skel carries static dotfiles only; rstl-first-login does the wiring a
# skeleton cannot (config symlinks before sway starts, portals, wallpaper,
# user services). greetd/tuigreet launches sway through it, /etc/profile.d
# sources it for shell logins, and the sway autostart re-runs it idempotently.
install -Dm755 "$REPO/scripts/first-login.sh" "$ROOTFS/usr/local/bin/rstl-first-login"
cat > "$ROOTFS/etc/profile.d/rstl-first-login.sh" <<'EOF'
# rstl.sway first-login hook: runs once per user on their first (shell) login.
# The script itself guards on the per-user marker, so it is safe on every login.
[ -n "$HOME" ] || return 0
[ -x /usr/local/bin/rstl-first-login ] && /usr/local/bin/rstl-first-login
EOF
chmod 644 "$ROOTFS/etc/profile.d/rstl-first-login.sh"
ok "first-login hook installed (/usr/local/bin/rstl-first-login + profile.d)"

# ---------------------------------------------------------------------------
# helpers shared by the flavors
# ---------------------------------------------------------------------------
chr() {
    echo "  [chroot] $*" >&2
    # HOME must be /root inside the rootfs: a leaked host HOME (GitHub Actions
    # uses /github/home) makes every $HOME-relative operation land in a dead
    # path (wallpaper, crontab, skel copy) and has crashed useradd in CI.
    if arch-chroot "$ROOTFS" env HOME=/root "$@"; then
        echo "  [chr ok] $*" >&2
        return 0
    else
        rc=$?
    fi
    # always attribute a failing/crashing chroot call before set -e aborts
    echo "  [chr FAILED rc=$rc] $*" >&2
    return $rc
}

# symlinked ~/.config dirs point INTO $src_cfg; replicate the standard links
replicate_symlinks() { # $1 = home dir whose $1/.config/rstl.sway is the source
    home="$1"
    cfg="$home/.config/rstl.sway"
    DEST="$home/.config"
    linklist="sway swaylock swayidle yambar rofi fish foot mako lf chawan fastfetch yay"
    case "$program" in
        mouse) linklist="$linklist rovr" ;;
        *)     linklist="$linklist nvim" ;;
    esac
    for d in $linklist; do
        [ -e "$cfg/$d" ] || continue
        if [ -L "$DEST/$d" ]; then
            # The base rootfs is built under base/<arch>/ and later extracted
            # into stage/<flavor>-.../, so any absolute target captured during
            # the base build dangles after relocation. Use a relative target,
            # which resolves to $cfg/$d in every namespace, and repair links
            # left behind by an earlier build (an -e check alone treats a
            # dangling symlink as absent and makes ln -s fail with EEXIST).
            ln -sfn "rstl.sway/$d" "$DEST/$d"
        elif [ ! -e "$DEST/$d" ]; then
            ln -s "rstl.sway/$d" "$DEST/$d"
        fi
    done
    if [ -d "$cfg/portal" ]; then
        mkdir -p "$DEST/xdg-desktop-portal-termfilechooser"
        cp -a "$cfg/portal/." "$DEST/xdg-desktop-portal-termfilechooser/" 2>/dev/null || true
        chmod +x "$DEST/xdg-desktop-portal-termfilechooser/"*.sh 2>/dev/null || true
    fi
    mkdir -p "$DEST/xdg-desktop-portal"
    [ -f "$DEST/xdg-desktop-portal/portals.conf" ] || \
        printf '[preferred]\norg.freedesktop.impl.portal.FileChooser=termfilechooser\n' \
            > "$DEST/xdg-desktop-portal/portals.conf"
    # point the shell's editor at the installed one (mouse mode has no nvim);
    # sed the source copy so the skel/root config converges too
    if [ "$program" = "mouse" ] && [ -f "$cfg/.zshrc" ]; then
        sed -i 's/^export EDITOR=nvim$/export EDITOR=micro/' "$cfg/.zshrc"
        sed -i "s/^alias vim='nvim'\$/alias vim='micro'/" "$cfg/.zshrc"
    fi
}

ensure_rustle_user() {
    if grep -q '^rustle:' "$ROOTFS/etc/passwd"; then
        return 0
    fi
    if chr useradd -m -G wheel,video,audio,storage,input -s /usr/bin/bash rustle; then
        return 0
    fi
    # useradd died under some chroot envs (e.g. GitHub Actions workers); wire
    # the account natively so the build cannot be bricked by a shadow crash
    warn "useradd failed - creating rustle account natively"
    acc="$ROOTFS/tmp/mkuser.sh"
    cat > "$acc" <<'EOMKAN'
set -u
grep -q '^rustle:' /etc/passwd || printf 'rustle:x:1000:1000:rustle:/home/rustle:/usr/bin/bash\n' >> /etc/passwd
grep -q '^rustle:' /etc/shadow || printf 'rustle:x:0:0:99999:7:::\n' >> /etc/shadow
grep -q '^rustle:' /etc/group || printf 'rustle:x:1000:\n' >> /etc/group
for g in wheel video audio storage input; do
    if ! awk -F: -v g="$g" '$1==g && $4 ~ /(^|,)rustle(,|$)/ {f=1} END{exit !f}' /etc/group; then
        sed -i "s/^\($g:[^:]*:[0-9]*:\).*/\1rustle/" /etc/group
    fi
done
mkdir -p /home/rustle
[ -e /home/rustle/.config ] || cp -a /etc/skel/. /home/rustle/ 2>/dev/null || true
chown -R rustle:rustle /home/rustle 2>/dev/null || true
EOMKAN
    chr /bin/sh /tmp/mkuser.sh || warn "native account creation also failed (continuing)"
    rm -f "$acc"
}

# rustle can run install through sudo; grant wheel NOPASSWD only for the
# duration of the installer, then restore normal password sudo (like the
# install_dotfiles() function in rstl-install.sh).
install_as_rustle() {
    info "running ${1} as user 'rustle' (NOPASSWD wheel, restored afterwards)"
    ensure_rustle_user
    as_rustle_dir="$ROOTFS/home/rustle/.config/rstl.sway"
    rm -rf "$as_rustle_dir"
    mkdir -p "$ROOTFS/home/rustle/.config"
    # Copy the real staged tree out of /etc/skel. /root/.config/rstl.sway is an
    # ABSOLUTE symlink into the rootfs, so cp -L would resolve it against the
    # host (/etc/skel/... outside the chroot) and fail; cp -a (without -L) would
    # recreate the symlink in rustle's home, leaving the files root-owned and
    # making the installer (run as rustle) fail on chmod/write.
    cp -a "$ROOTFS/etc/skel/.config/rstl.sway" "$as_rustle_dir"
    chr chown -R rustle:rustle /home/rustle/.config
    printf '%%wheel ALL=(ALL:ALL) NOPASSWD: ALL\n' > "$ROOTFS/etc/sudoers.d/10-installer"
    chmod 440 "$ROOTFS/etc/sudoers.d/10-installer"
    if ! chr /bin/su - rustle -c "cd \$HOME/.config/rstl.sway && RSTL_KEEP_PKG_CACHE=$PKGCACHE_MOUNTED RSTL_PROGRAM=$program RSTL_FIREFOX=$opt_firefox ./${1} ${FLAG_YES}" \
            1>"$target/installer.log" 2>&1; then
        tail -40 "$target/installer.log" >&2 || true
        die "${1} failed while running as rustle"
    fi
    printf '%%wheel ALL=(ALL:ALL) ALL\n' > "$ROOTFS/etc/sudoers.d/10-installer"
    chmod 440 "$ROOTFS/etc/sudoers.d/10-installer"
    ok "${1} finished"
}

set_passwords() {
    info "setting login passwords (root + any desktop user) to '$password'"
    chr bash -c "printf 'root:%q\n' \"\$0\" | chpasswd" "$password"
    if grep -q '^rustle:' "$ROOTFS/etc/passwd"; then
        chr bash -c "printf 'rustle:%q\n' \"\$0\" | chpasswd" "$password"
    fi
    printf 'WLR_ALLOW_ROOT=1\n' >> "$ROOTFS/etc/environment" 2>/dev/null || true
}

# ---------------------------------------------------------------------------
# 6. flavor install
# ---------------------------------------------------------------------------
header "Installing flavor: $flavor"
case "$flavor" in
    minstall)
        chr /bin/sh -c "RSTL_KEEP_PKG_CACHE=$PKGCACHE_MOUNTED RSTL_PROGRAM=$program RSTL_FIREFOX=$opt_firefox /root/.config/rstl.sway/bin/minstall $FLAG_YES"
        ensure_rustle_user
        # surface the root-staged desktop config for the rustle login too
        home="$ROOTFS/home/rustle"
        rm -rf "$home/.config/rstl.sway"
        cp -a "$ROOTFS/etc/skel/.config/rstl.sway" "$home/.config/rstl.sway"
        replicate_symlinks "$ROOTFS/home/rustle"
        chr chown -R rustle:rustle /home/rustle/.config
        printf '%%wheel ALL=(ALL:ALL) ALL\n' > "$ROOTFS/etc/sudoers.d/10-installer"
        chmod 440 "$ROOTFS/etc/sudoers.d/10-installer"
        set_passwords
        ;;

    binstall)
        chr /bin/sh -c "RSTL_KEEP_PKG_CACHE=$PKGCACHE_MOUNTED RSTL_PROGRAM=$program RSTL_FIREFOX=$opt_firefox /root/.config/rstl.sway/bin/binstall $FLAG_YES"
        ensure_rustle_user
        # surface the root-staged desktop config for the rustle login too
        home="$ROOTFS/home/rustle"
        rm -rf "$home/.config/rstl.sway"
        cp -a "$ROOTFS/etc/skel/.config/rstl.sway" "$home/.config/rstl.sway"
        replicate_symlinks "$ROOTFS/home/rustle"
        chr chown -R rustle:rustle /home/rustle/.config
        printf '%%wheel ALL=(ALL:ALL) ALL\n' > "$ROOTFS/etc/sudoers.d/10-installer"
        chmod 440 "$ROOTFS/etc/sudoers.d/10-installer"
        set_passwords
        ;;

    install)
        # run install as rustle so the desktop config lands in rustle's home,
        # exactly like rstl-install.sh's install_dotfiles() (NOPASSWD wheel, then
        # restore); root keeps a copy of the same config
        install_as_rustle bin/install
        set_passwords
        # root's config stays the skel copy (single repo): re-point the link in
        # case the as-rustle flow ever replaced it, then wire the root symlinks
        root_cfg="$ROOTFS/root/.config/rstl.sway"
        rm -f "$root_cfg"
        ln -sfn /etc/skel/.config/rstl.sway "$root_cfg"
        replicate_symlinks "$ROOTFS/root"
        ;;

    rstl-inst)
        install_as_rustle bin/install
        # root's path to the full staged repo (via the skel link; bin/install
        # + rstl-install.sh intact) so the TUI's "Install" ->
        # ~/.config/rstl.sway/rstl-install.sh works
        replicate_symlinks "$ROOTFS/root"
        set_passwords
        ;;
esac

# The package-list installer treats per-package extras as optional and can
# skip Firefox when the configured repos do not resolve it. Firefox ISOs must
# never silently ship without their defining package, so enforce it here.
if [ "$opt_firefox" -eq 1 ]; then
    info "ensuring Firefox is installed for this browser variant"
    chr pacman -S --needed --noconfirm firefox
fi

# ---- host-side ELF trim ----
# binstall / minstall defer their strip for rootfs builds: doing
# it inside the chroot strips the chroot's LIVE interpreter/libs, which has
# been observed to segfault the chrooted bash at exit under CI. Nothing runs
# from the rootfs binaries now, so strip them here from the build machine.
if [ -e "$ROOTFS/etc/.rstl-sway-rootfs" ] && command -v strip >/dev/null 2>&1; then
    info "stripping rootfs ELFs host-side (post chroot teardown)"
    find "$ROOTFS/usr/bin" "$ROOTFS/usr/lib" -type f \( -executable -o -name "*.so*" \) \
        -exec strip --strip-unneeded {} + 2>/dev/null || true
    ok "strip done"
fi

# ---- prune build-only packages from the final rootfs ----
# The base bootstrap (Artix base + base-devel + linux-cachyos-headers) brings
# in a compiler toolchain, headers, static archives, debug info and build
# tooling that no desktop program needs at runtime. Removing them here (after
# all installs and before 07rootfs is squashed) keeps every ISO smaller while
# leaving the shared base rootfs and the live installers untouched.
if [ -e "$ROOTFS/etc/.rstl-sway-rootfs" ]; then
    header "Pruning build-only packages from rootfs"
    prune_pkgs="autoconf automake base-devel bison debugedit elfutils fakeroot flex gc gcc gdb gdb-common guile libtool make pkgconf"
    prune_present=""
    for pkg in $prune_pkgs; do
        arch-chroot "$ROOTFS" pacman -Qq "$pkg" >/dev/null 2>&1 && prune_present="$prune_present $pkg"
    done
    if [ -n "$prune_present" ]; then
        # shellcheck disable=SC2086
        arch-chroot "$ROOTFS" pacman -Rns --noconfirm $prune_present >/dev/null 2>&1 || true
        ok "removed build packages:$prune_present"
    fi
    # kernel headers are only needed to build out-of-tree modules
    for hdrs in linux-cachyos-headers linux-headers; do
        if arch-chroot "$ROOTFS" pacman -Qq "$hdrs" >/dev/null 2>&1; then
            arch-chroot "$ROOTFS" pacman -Rns --noconfirm "$hdrs" >/dev/null 2>&1 || true
            ok "removed $hdrs"
        fi
    done
    # odd leftover headers/archives that pacman -Rns may not have cleaned
    rm -rf "$ROOTFS/usr/include" "$ROOTFS/usr/lib/pkgconfig" \
        "$ROOTFS/usr/lib/ldscripts" "$ROOTFS/usr/share/pkgconfig" \
        "$ROOTFS/usr/share/gir-1.0" "$ROOTFS/usr/share/gtk-doc" \
        "$ROOTFS/usr/share/vala" 2>/dev/null || true
    find "$ROOTFS/usr/lib" -type f -name "*.a" -delete 2>/dev/null || true
fi

# ---------------------------------------------------------------------------
# 7. rstl-inst TUI (batch 4): boot tty1 straight into the installer TUI
# ---------------------------------------------------------------------------
if [ "$flavor" = "rstl-inst" ]; then
    header "Setting up rstl-inst TUI login"

    # the prebuilt binary, or build it from the submodule checkout
    if [ -n "$rstl_inst_bin" ]; then
        [ -f "$rstl_inst_bin" ] || die "--rstl-inst-bin file not found: $rstl_inst_bin"
        install -Dm755 "$rstl_inst_bin" "$ROOTFS/usr/local/bin/rstl-inst"
    elif [ -d "$REPO/rstl-inst" ] && command -v cargo >/dev/null 2>&1; then
        info "building rstl-inst TUI (rust)"
        ( cd "$REPO/rstl-inst" && cargo build --release )
        install -Dm755 "$REPO/rstl-inst/target/release/rstl-inst" "$ROOTFS/usr/local/bin/rstl-inst"
    else
        die "--flavor rstl-inst needs a binary: pass --rstl-inst-bin or install cargo"
    fi

    # readable fallback that fires up the live sway desktop
    if [ -x "$REPO/scripts/rstl-live" ]; then
        install -Dm755 "$REPO/scripts/rstl-live" \
            "$ROOTFS/usr/local/bin/rstl-live"
    fi

    cat > "$ROOTFS/root/.bash_profile" <<'EOPROF'
# rstl-inst runs on tty1 instead of a login manager; "Try Live" starts sway.
if [ -n "$BASH_VERSION" ] && [ "$(tty)" = "/dev/tty1" ] && [ -z "$DISPLAY" ] && [ -z "$WAYLAND_DISPLAY" ]; then
    export WLR_ALLOW_ROOT=1
    export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
    [ -d "$XDG_RUNTIME_DIR" ] || mkdir -p "$XDG_RUNTIME_DIR"
    chmod 700 "$XDG_RUNTIME_DIR" 2>/dev/null || true
    if command -v rstl-inst >/dev/null 2>&1; then
        exec rstl-inst
    fi
    [ -x /usr/local/bin/rstl-live ] && exec /usr/local/bin/rstl-live
fi
EOPROF

    # getty on tty1 takes the console back from greetd
    chr systemctl disable greetd.service >/dev/null 2>&1 || true
    chr systemctl unmask getty@tty1.service >/dev/null 2>&1 || true
    mkdir -p "$ROOTFS/etc/systemd/system/getty@tty1.service.d"
    cat > "$ROOTFS/etc/systemd/system/getty@tty1.service.d/autologin.conf" <<'EOF'
[Service]
ExecStart=
ExecStart=-/usr/bin/agetty --autologin root --noclear %I $TERM
EOF
    ok "tty1 autologin root -> rstl-inst"
fi

# Guard against a rootfs that "succeeded" while required packages failed to
# install (bad repo key, 404s, optional-package retries swallowed by the
# installer). A desktop-less rootfs would otherwise become every ISO in this
# microarchitecture tier.
if [ -z "$reuse_rootfs" ]; then
    required_pkgs="sway foot rofi mako yambar greetd pipewire mesa linux-cachyos"
    missing_pkgs=""
    for pkg in $required_pkgs; do
        arch-chroot "$ROOTFS" pacman -Q "$pkg" >/dev/null 2>&1 || missing_pkgs="$missing_pkgs $pkg"
    done
    if [ -n "$missing_pkgs" ]; then
        die "base rootfs is missing required packages:$missing_pkgs (refusing to stage a broken rootfs)"
    fi
    ok "required desktop packages verified"
fi

# --stage-base: the rootfs is now the reusable base (linux-cachyos kernel with
# /boot + /usr/lib/modules intact, binstall done, users + passwords set).
# Stop BEFORE the frugal assembly, which strips /boot + modules from the rootfs
# and compresses it into 07rootfs.sfs. The workflow tars this directory as the
# baserootfs artifact; layered jobs --reuse-rootfs it.
if [ "$stage_base" -eq 1 ]; then
    pkgcache_unmount || die "cannot unmount the shared package cache; refusing to stage a base rootfs that contains it"
    header "Base rootfs staged at '$ROOTFS'"
    info "stage-base: stopping before frugal assembly (keeping /boot + /usr/lib/modules)"
    exit 0
fi

# ---------------------------------------------------------------------------
# 8. assemble the frugal directory
# ---------------------------------------------------------------------------
# the package cache was only a build accelerator: unmount it now so neither the
# rootfs squashfs nor the base-rootfs artifact carries the archives
pkgcache_unmount || die "cannot unmount the shared package cache; refusing to assemble an image that contains it"
header "Assembling frugal at '$target'"

# --- kernel cache ----------------------------------------------------------
# The cachyos 00modules.sfs depends on the module version, not the flavor or
# program config. Reuse it across builds. Rebuild the initrd at most weekly
# (and after mkFRkernel changes) so its FirstRib skeleton does not stay stale.
# Only use this cache for a stock cachyos rootfs; with --modules-source/
# --modules-build-dir the module tree is different by design, and vdpup/rstl
# ship (or prepare) their own assets.
kcache_ok=0
if [ -n "$opt_kernel_cache" ] && [ "$kernel_vdpup" -eq 0 ] \
    && [ "$kernel_rstl" -eq 0 ] && [ -z "$opt_modules_source" ] \
    && [ -z "$opt_modules_build" ]; then
    if mkdir -p "$opt_kernel_cache"; then
        kcache_ok=1
    else
        warn "cannot create kernel cache '$opt_kernel_cache'; rebuilding kernel assets"
    fi
fi

# --- initrd ---------------------------------------------------------------
# cachyos + rstl: rebuild the FirstRib skeleton with this kernel's modules
# baked in (mkFRkernel). vdpup: FirstRib's own initrd-latest.gz is a complete
# huge-kernel initrd already, so it is used unmodified (no mkFRkernel).
if [ "$kernel_vdpup" -eq 1 ]; then
    cp -a "$cache/vdpup-initrd.gz" "$target/initrd.gz"
else
    kc_initrd=""
    if [ "$kcache_ok" -eq 1 ]; then
        kernel_cache_week="$(date -u +%Y-%W)"
        mkfrkernel_hash="$(sha256sum "$REPO/mkFRkernel" | awk '{print substr($1, 1, 12)}')"
        kc_initrd="$opt_kernel_cache/initrd-$kernelver-$kernel_cache_week-$mkfrkernel_hash.gz"
    fi
    if [ -n "$kc_initrd" ] && [ -s "$kc_initrd" ]; then
        cp -a "$kc_initrd" "$target/initrd.gz"
        ok "initrd.gz reused from kernel cache ($(basename "$kc_initrd"))"
    else
        info "building initrd.gz (mkFRkernel)"
        initrd_work="$target/.initrd"
        rm -rf "$initrd_work"
        mkdir -p "$initrd_work"
        (
            cd "$initrd_work"
            "$REPO/mkFRkernel" latest "$ROOTFS" gz >mkFRkernel.log 2>&1 || {
                cat mkFRkernel.log >&2
                exit 1
            }
        )
        mv "$initrd_work/initrd-latest.img" "$target/initrd.gz"
        rm -rf "$initrd_work"
    fi
    # Guard: a module-less initrd cannot mount the sfs layers (loop mounts
    # fail and the kernel panics on boot). The cachyos kernel ships loop as a
    # module (=m), so its initrd must carry loop.ko. The rstl kernel instead
    # builds loop INTO the image (CONFIG_BLK_DEV_LOOP=y, see arozoid/rstl.linuz
    # config/minimize.sh) and its release ships no loop.ko module, so no module
    # is needed there. Fail loudly only when the module tree really carries a
    # loop module that the initrd is missing - never ship a brick.
    if [ -n "$(find "$ROOTFS/usr/lib/modules" \
        -path '*kernel/drivers/block/loop*.ko*' -print -quit)" ]; then
        # plain grep, NOT grep -q: -q exits on first match and SIGPIPEs the
        # upstream cpio|zcat, which pipefail turns into rc=141 and a false
        # failure even when loop.ko is present
        if ! zcat "$target/initrd.gz" 2>/dev/null | cpio -it 2>/dev/null \
            | grep 'block/loop\.ko$' >/dev/null; then
            die "initrd.gz contains no loop kernel module - the frugal would not boot (check mkFRkernel and \$ROOTFS/usr/lib/modules)"
        fi
        ok "initrd.gz carries the loop kernel module"
    else
        ok "kernel provides loop builtin (no loop.ko module needed)"
    fi
    # only cache an initrd that passed the boot guard
    if [ -n "$kc_initrd" ] && [ ! -s "$kc_initrd" ]; then
        cp -a "$target/initrd.gz" "$kc_initrd.part" \
            && mv "$kc_initrd.part" "$kc_initrd" \
            || warn "could not save initrd.gz to the kernel cache"
    fi
fi
ok "initrd.gz -> $(du -h "$target/initrd.gz" | cut -f1)"

# --- 00modules.sfs (full module tree) --------------------------------------
# vdpup: FirstRib's own 00modules.sfs is copied unmodified. rstl: the kernel's
# module tree is reorganized to usr/lib/modules/ and re-squashed by
# fetch_rstl_assets(). cachyos: w_init mounts NN=00 as an overlay LAYER, so
# the archive must be laid out at usr/lib/modules/... (usrmerge), not at a bare
# modules/ top-level dir, and is squashed at zstd level 19.
# squash the rootfs module tree (or --modules-source) into 00modules.sfs,
# keeping the usr/lib/modules/... usrmerge layout
build_00modules() {
    info "building 00modules.sfs (zstd level 19)"
    modlayer="$target/.00mod"
    rm -rf "$modlayer"
    mkdir -p "$modlayer/usr/lib"
    if [ -n "$opt_modules_source" ]; then
        # --modules-source DIR: reuse a known-good modules tree verbatim (e.g. the
        # FirstRib huge-kernel 00modules dir). Accept as DIR a directory holding the
        # module tree as <DIR>/usr/lib/modules, <DIR>/lib/modules, or directly the
        # <kver> directories. Source must contain the kernel the frugal boots.
        src=""
        for cand in "$opt_modules_source"/usr/lib/modules "$opt_modules_source"/lib/modules "$opt_modules_source"; do
            if [ -d "$cand/$kernelver" ] && [ -n "$(find "$cand/$kernelver" -name '*.ko*' 2>/dev/null | head -1)" ]; then
                src="$cand"
                break
            fi
        done
        [ -n "$src" ] || die "--modules-source $opt_modules_source: no '$kernelver' module tree found (need usr/lib/modules, lib/modules or a bare <kver> dir)"
        cp -a "$src"/. "$modlayer/usr/lib/modules/"
        ok "00modules modules: $src/$kernelver (from --modules-source)"
    else
        cp -a "$ROOTFS/usr/lib/modules" "$modlayer/usr/lib/modules"
        ok "00modules modules: $ROOTFS/usr/lib/modules (from rootfs)"
    fi
    # Optional kernel build tree (build/ -> for dkms / out-of-tree module builds).
    # Auto-use it if present in the module source, or take it explicitly via --modules-build-dir.
    if [ -z "$opt_modules_source" ] || [ ! -d "$modlayer/usr/lib/modules/$kernelver/build" ]; then
        bdir_candidates="${opt_modules_build:-} $(echo "$ROOTFS"/usr/lib/modules/*/build 2>/dev/null) $modlayer/usr/lib/modules/$kernelver/build"
        for bd in $bdir_candidates; do
            [ -n "$bd" ] && [ -f "$bd/Makefile" ] || continue
            kver_build="$modlayer/usr/lib/modules/$kernelver/build"
            mkdir -p "$kver_build"
            cp -a "$bd"/. "$kver_build"/
            break
        done
    fi
    # source is "$modlayer" (NOT "$modlayer/usr"): mksquashfs puts the *contents*
    # of the source dir at the fs root, so squashing usr/ would drop the prefix
    # and produce lib/modules/... which the frugal cannot find under /usr/lib.
    mksquashfs "$modlayer" "$target/00modules.sfs" \
        -noappend -comp zstd -Xcompression-level 19 -no-progress >/dev/null
    rm -rf "$modlayer"
    ok "00modules.sfs -> $(du -h "$target/00modules.sfs" | cut -f1)"
}

if [ "$kernel_vdpup" -eq 1 ]; then
    cp -a "$cache/vdpup-00modules.sfs" "$target/00modules.sfs"
    ok "00modules.sfs (stock vdpup) -> $(du -h "$target/00modules.sfs" | cut -f1)"
    unsquashfs -s "$target/00modules.sfs" 2>/dev/null | grep -m1 Compression | sed 's/^/    /' || true
elif [ "$kernel_rstl" -eq 1 ]; then
    cp -a "$cache/rstl-00modules.sfs" "$target/00modules.sfs"
    ok "00modules.sfs (rstl, usrmerge) -> $(du -h "$target/00modules.sfs" | cut -f1)"
    unsquashfs -s "$target/00modules.sfs" 2>/dev/null | grep -m1 Compression | sed 's/^/    /' || true
else
    kc_modules=""
    [ "$kcache_ok" -eq 1 ] && kc_modules="$opt_kernel_cache/00modules-$kernelver.sfs"
    if [ -n "$kc_modules" ] && [ -s "$kc_modules" ]; then
        cp -a "$kc_modules" "$target/00modules.sfs"
        ok "00modules.sfs reused from kernel cache ($(basename "$kc_modules"))"
    else
        build_00modules
        if [ -n "$kc_modules" ] && [ ! -s "$kc_modules" ]; then
            cp -a "$target/00modules.sfs" "$kc_modules.part" \
                && mv "$kc_modules.part" "$kc_modules" \
                || warn "could not save 00modules.sfs to the kernel cache"
        fi
    fi
    unsquashfs -s "$target/00modules.sfs" 2>/dev/null | grep -m1 Compression | sed 's/^/    /' || true
fi

# --- 01firmware.sfs (huge-kernel firmware) ---------------------------------
# cachyos/vdpup: FirstRib huge-kernel firmware (already zstd 19). rstl: the
# firmware tree shipped inside the rstl.linuz release (already fetched/prepared
# with the kernel as usr/lib/firmware, zstd 19).
if [ -n "$opt_firmware" ]; then
    if [ ! -s "$opt_firmware" ]; then
        warn "requested firmware '$opt_firmware' missing/empty; falling back to cache/download"
        opt_firmware=""
    else
        cp -a "$opt_firmware" "$target/01firmware.sfs"
    fi
fi
mkdir -p "$cache"
if [ -z "$opt_firmware" ] && [ ! -s "$cache/01firmware.sfs" ]; then
    info "fetching huge-kernel firmware (cached at $cache)"
    fw_url="$firstrib_mirror/01firmware.sfs"
    fetch_fw() {
        [ -s "$cache/01firmware.sfs" ] && return 0
        if command -v curl >/dev/null 2>&1; then
            net_retry "huge-kernel firmware download" 4 \
                curl -fL --connect-timeout 30 --max-time 1800 --retry 3 --retry-delay 5 "$fw_url" -o "$cache/01firmware.sfs.part" || return 1
        elif command -v wget >/dev/null 2>&1; then
            net_retry "huge-kernel firmware download" 4 \
                wget --timeout=30 --tries=3 -O "$cache/01firmware.sfs.part" "$fw_url" || return 1
        else
            die "need curl or wget to fetch 01firmware.sfs"
        fi
        mv "$cache/01firmware.sfs.part" "$cache/01firmware.sfs"
    }
    if command -v flock >/dev/null 2>&1; then
        ( flock -x 9; fetch_fw ) 9>"$cache/.firmware.lock"
    else
        fetch_fw
    fi
    [ -s "$cache/01firmware.sfs" ] || die "firmware download failed"
fi
rm -f "$target/02rstl-fw.sfs"
if [ "$kernel_rstl" -eq 1 ] && [ -z "$opt_firmware" ] \
    && [ -s "$cache/01firmware.sfs" ] && [ -s "$cache/rstl-fwdiff.sfs" ]; then
    # Shared FirstRib firmware + small rstl-only overlay (NN=02 layer).
    cp -a "$cache/01firmware.sfs" "$target/01firmware.sfs"
    cp -a "$cache/rstl-fwdiff.sfs" "$target/02rstl-fw.sfs"
    ok "02rstl-fw.sfs -> $(du -h "$target/02rstl-fw.sfs" | cut -f1)"
elif [ "$kernel_rstl" -eq 1 ] && [ -z "$opt_firmware" ]; then
    # No FirstRib base available: fall back to full rstl firmware tree.
    cp -a "$cache/rstl-firmware.sfs" "$target/01firmware.sfs"
else
    cp -a "${opt_firmware:-$cache/01firmware.sfs}" "$target/01firmware.sfs"
fi
ok "01firmware.sfs -> $(du -h "$target/01firmware.sfs" | cut -f1)"

# --- kernel image ----------------------------------------------------------
if [ "$kernel_vdpup" -eq 1 ]; then
    cp -a "$cache/vdpup-vmlinuz" "$target/vmlinuz"
elif [ "$kernel_rstl" -eq 1 ]; then
    cp -a "$cache/rstl-vmlinuz" "$target/vmlinuz"
else
    cp -a "$ROOTFS/boot/vmlinuz-$kernel_pkg" "$target/vmlinuz" 2>/dev/null \
        || cp -a "$(ls -1 "$ROOTFS"/boot/vmlinuz-* 2>/dev/null | head -1)" "$target/vmlinuz"
fi
ok "vmlinuz -> $(du -h "$target/vmlinuz" | cut -f1)"
# modules + firmware ship via the sfs layers at runtime -> drop them from rootfs
rm -rf "$ROOTFS/boot"
rm -rf "$ROOTFS/usr/lib/modules" "$ROOTFS/usr/lib/firmware" 2>/dev/null || true
if [ -d "$ROOTFS/var/cache/pacman/pkg" ]; then rm -rf "$ROOTFS/var/cache/pacman/pkg"/*; fi
if [ -d "$ROOTFS/var/log" ]; then rm -rf "$ROOTFS/var/log"/*; fi

# --- 07rootfs stays as a plain (uncompressed) directory --------------------
# mkfrugal-iso.sh squashes it to 07rootfs.sfs when wrapping the ISO; on disk
# this frugal boots the directory form directly (w_init bind-mounts it).
ok "07rootfs/ kept as a plain directory (mkfrugal-iso.sh squashes it for the ISO)"

# --- GRUB entry snippet ----------------------------------------------------
cat > "$target/grub_config.txt" <<EOF
# rstl.sway frugal boot entry (disk / USB). Replace <ENTER_YOUR_BOOT_PARTITION_UUID>
# with the UUID of the partition that holds '$name' (blkid), and adjust the
# path below if the frugal sits somewhere other than /FRUGALS.
menuentry "rstl.sway (frugal) $name - $flavor" {
    search --no-floppy --fs-uuid --set=root <ENTER_YOUR_BOOT_PARTITION_UUID>
    linux   /FRUGALS/$name/vmlinuz w_bootfrom=UUID=<ENTER_YOUR_BOOT_PARTITION_UUID>=/FRUGALS/$name w_changes=RAM2 logo.nologo
    initrd  /FRUGALS/$name/initrd.gz
}

# Bootable ISO: mkfrugal-iso.sh writes this for you automatically:
#   menuentry "rstl.sway ISO" {
#     search --no-floppy --set=root --label RSTLSW
#     linux   /$name/vmlinuz w_bootfrom=LABEL=RSTLSW=/$name w_changes=RAM2 logo.nologo
#     initrd  /$name/initrd.gz
#   }
EOF
ok "grub_config.txt written"

printf '%s\n' \
    "name:   $name" \
    "flavor: $flavor" \
    "arch:   x86-64-v$arch_level" \
    "kernel: $kernel_pkg ($kernelver)" \
    "program: $program${opt_firefox:+, firefox}" \
    "build:  $(date -u '+%Y-%m-%d %H:%M UTC')" \
    > "$target/readme_kernel_version.txt"

# ---------------------------------------------------------------------------
# 9. finish
# ---------------------------------------------------------------------------
header "Done"
echo
printf "${C_BOLD}frugal built:${C_RESET} %s\n" "$target"
echo
printf "  desktop logins  root / rustle  (password: ${C_BOLD}%s${C_RESET})\n" "$password"
printf "  changes         boot in RAM only (w_changes=RAM2)\n"
printf "  disk boot       edit and install grub_config.txt (fill in the UUID)\n"
printf "  ISO boot        ./mkfrugal-iso.sh -d '%s' -o rtlsway-%s.iso -l RSTLSW -n %s\n" \
    "$target" "$flavor" "$name"
echo
printf "  NOTE: the frugal was persisted with a well-known default password.\n"
    printf "  After boot, change it with: echo 'user:newpass' | chpasswd\n"

rm -f "$target/installer.log"
exit 0
