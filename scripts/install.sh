#!/usr/bin/env bash
# install.sh — install Guix System on gUn or alteredcarbon, from the
# nonguix installer USB (its "shell based process": Guix, cow-store and the
# firmware Wi-Fi needs). Any other live USB lacks those.
# shellcheck disable=SC2015  # "a && b || die" is meant: die when any test fails
#
#   connect to the network (Wi-Fi: see below), then
#   guix shell git -- git clone https://github.com/pauljamesharper/guix ~/guix
#   bash ~/guix/scripts/install.sh
# (not in /tmp: the cow-store step mounts the new disk's /tmp over it)
#
# It asks the hostname and the disk, then WIPES that disk: 1 GiB EFI, the
# rest LUKS2 (PBKDF2, which GRUB can unlock) with btrfs inside (@, @home,
# @log). It reads the new partitions' UUIDs into hosts/<hostname>.scm, gets
# Guix's source in small steps (a single long download from here tends to
# die and start over), installs, and puts this repo in /etc/guix-config and
# the dotfiles (guix_new) in ~/dotfiles. Nothing long to type.
#
# If the install fails after the disk is set up (a download, a build, an
# error in the config), fix what's wrong IN THE REPO you ran this from
# (~/guix, not /mnt/etc/guix-config: that copy is replaced on every run)
# and run it again. Give the same hostname, then press Enter when it finds
# the open disk: it goes on from there instead of wiping it.
set -euo pipefail

say()  { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
die()  { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }
ask()  { local a; read -r -p "$1 " a </dev/tty; printf %s "$a"; }
# retry N CMD...: run CMD up to N times, 10 s apart (flaky downloads)
retry() {
    local n=$1 i=1; shift
    until "$@"; do
        [ "$i" -ge "$n" ] && return 1
        echo "failed (try $i of $n); again in 10 s" >&2
        i=$((i + 1)); sleep 10
    done
}

USER_NAME=pharper
USER_UID=1000           # Guix gives the first normal account 1000
USER_GID=100            # "users"
DOTFILES_URL=https://codeberg.org/gluesniffmonkey/dotfiles.git
DOTFILES_BRANCH=guix_new
GUIX_URL=https://codeberg.org/guix/guix.git
# the commits this config was checked against; `guix pull` moves on later
GUIX_COMMIT=4b13c28e8b50220a8bee6ab7b577c46b804e3e63
NONGUIX_COMMIT=6b8897cd6f3223b158c070cdc9cc638279f8c337
SUBSTITUTES="https://bordeaux.guix.gnu.org https://ci.guix.gnu.org https://substitutes.nonguix.org"

[ "$(id -u)" = 0 ] || die "run it as root (the installer's shell is root already)"
[ -d /sys/firmware/efi ] || die "not booted in UEFI mode; pick the USB's UEFI entry in the boot menu (F12)"
command -v guix >/dev/null || die "no guix here: boot the nonguix installer USB"
command -v herd >/dev/null || die "no herd here: boot the nonguix installer USB"
REPO=$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)
[ -f "$REPO/channels.scm" ] && [ -f "$REPO/pharper/system.scm" ] || die "can't find the repo around $0"

# cow-store (below) mounts the new disk's /tmp over /tmp, which hides
# anything in it: a clone there runs from a copy in /root instead
case "$REPO" in
    /tmp/*)
        rm -rf /root/guix
        cp -a "$REPO" /root/guix
        echo "running from /root/guix (cow-store hides /tmp)"
        exec bash /root/guix/scripts/install.sh "$@" ;;
esac

# git (with certificates) for the clones below, from Guix itself
if ! command -v git >/dev/null; then
    say "Getting git"
    exec guix shell git nss-certs -- bash "$0" "$@"
fi
# a re-run works as root in repos chowned to $USER_NAME at the end of the
# last run (/srv/guix, ~/dotfiles): without this git refuses them as
# "dubious ownership". Only for this script, nothing written to ~/.gitconfig
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=safe.directory GIT_CONFIG_VALUE_0='*'

# --------------------------------------------------------------------------
say "Network"
if ! retry 3 git ls-remote -q https://gitlab.com/nonguix/nonguix HEAD >/dev/null; then
    cat >&2 <<'EOF'
No connection. For Wi-Fi:
  rfkill unblock all
  connmanctl
    enable wifi
    agent on
    scan wifi
    services
    connect wifi_xxxxxxxx_managed_psk     (Tab completes the ID)
    quit
then run this again. Or use a cable, or phone USB tethering.
EOF
    exit 1
fi
echo ok

# --------------------------------------------------------------------------
say "Hostname"
known=$(find "$REPO/hosts" -name '*.scm' -printf '%f ' 2>/dev/null | sed 's/\.scm//g')
echo "known: ${known:-none}"
HOST=$(ask "Hostname for this machine:")
[[ "$HOST" =~ ^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$ ]] || die "'$HOST' isn't a valid hostname"
HOSTFILE="$REPO/hosts/$HOST.scm"

# what this machine is
cpu=intel
grep -q AuthenticAMD /proc/cpuinfo && cpu=amd
laptop=false
ls /sys/class/power_supply/BAT* >/dev/null 2>&1 && laptop=true
# a Synaptics (06cb) USB fingerprint reader, as Debian's installer looks for
fingerprint=false
grep -qx 06cb /sys/bus/usb/devices/*/idVendor 2>/dev/null && fingerprint=true
model=$(cat /sys/class/dmi/id/sys_vendor /sys/class/dmi/id/product_version 2>/dev/null | tr '\n' ' ' | sed 's/ *$//')
mem=$(awk '/MemTotal/ {printf "%d", $2 / 1048576}' /proc/meminfo)
echo "this machine: $model; $cpu CPU, ${mem} GiB RAM, laptop: $laptop, fingerprint reader: $fingerprint"
if [ "$cpu" = amd ]; then
    echo "note: the config is set up for Intel (graphics drivers, thermald); check pharper/system.scm" >&2
fi

# --------------------------------------------------------------------------
# The disk: resume when an earlier run left it open and mounted
# --------------------------------------------------------------------------
resume=false
if [ -e /dev/mapper/cryptroot ] && mountpoint -q /mnt && mountpoint -q /mnt/boot/efi; then
    echo
    echo "An earlier run's disk is still open and mounted on /mnt:"
    lsblk -o NAME,SIZE,FSTYPE,MOUNTPOINTS /dev/mapper/cryptroot
    a=$(ask "Go on with it as it is (Enter), or wipe and start over (type wipe)?")
    if [ "$a" = wipe ]; then
        swapoff /mnt/swapfile 2>/dev/null || true
        herd stop cow-store 2>/dev/null || true
        umount -R /mnt
        cryptsetup close cryptroot
    else
        resume=true
    fi
fi

if ! $resume; then
    say "Disk"
    ids=()
    for d in /dev/disk/by-id/*; do
        case "$d" in *-part*|*/wwn-*|*/nvme-eui.*|*_1) continue ;; esac
        [ "$(lsblk -dno TYPE "$d" 2>/dev/null)" = disk ] || continue
        # not a USB stick (the one this runs from among them)
        [ "$(lsblk -dno TRAN "$d")" = usb ] && continue
        ids+=("$d")
    done
    [ ${#ids[@]} -gt 0 ] || die "no internal disk found"
    i=1
    for d in "${ids[@]}"; do
        printf '  %d) %-8s %8s  %s\n' $i "$(basename "$(readlink -f "$d")")" \
            "$(lsblk -dno SIZE "$d")" "${d#/dev/disk/by-id/}"
        i=$((i + 1))
    done
    if [ ${#ids[@]} -eq 1 ]; then
        DISK=${ids[0]}
    else
        n=$(ask "Install on which disk (number)?")
        [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] && [ "$n" -le ${#ids[@]} ] || die "no disk $n"
        DISK=${ids[$((n - 1))]}
    fi
    dev=$(basename "$(readlink -f "$DISK")")
    echo
    lsblk -o NAME,SIZE,FSTYPE,LABEL "$DISK"
    echo
    echo "EVERYTHING on $dev ($(lsblk -dno SIZE,MODEL "$DISK" | xargs)) will be erased."
    [ "$(ask "Type $dev to go on:")" = "$dev" ] || die "stopped; nothing was changed"

    # the disk passphrase, asked here once (twice to check) and handed to
    # cryptsetup, so there's no YES to type and no third prompt
    while :; do
        read -r -s -p "New disk passphrase: " pass1 </dev/tty; echo
        read -r -s -p "Again: " pass2 </dev/tty; echo
        [ -n "$pass1" ] && [ "$pass1" = "$pass2" ] && break
        echo "they don't match (or it's empty); again"
    done
    echo "Keyboard at boot is US: GRUB asks for it before anything else loads."

    say "Partitioning $dev"
    swapoff -a 2>/dev/null || true
    for p in $(lsblk -lnpo NAME "$DISK" | tail -n +2); do umount "$p" 2>/dev/null || true; done
    wipefs -af "$DISK"
    parted -s "$DISK" mklabel gpt \
        mkpart EFI fat32 1MiB 1025MiB set 1 esp on \
        mkpart cryptroot 1025MiB 100%
    udevadm settle 2>/dev/null || true
    EFI_PART=$DISK-part1
    LUKS_PART=$DISK-part2
    for _ in $(seq 20); do [ -e "$EFI_PART" ] && [ -e "$LUKS_PART" ] && break; sleep 0.5; done
    [ -e "$EFI_PART" ] && [ -e "$LUKS_PART" ] || die "the new partitions didn't show up ($EFI_PART)"

    mkfs.vfat -F32 -n EFI "$EFI_PART"

    say "Encrypting (LUKS2, PBKDF2 for GRUB)"
    printf %s "$pass1" | cryptsetup luksFormat --batch-mode --type luks2 \
        --pbkdf pbkdf2 --label cryptroot --key-file - "$LUKS_PART"
    printf %s "$pass1" | cryptsetup open --allow-discards --key-file - "$LUKS_PART" cryptroot
    unset pass1 pass2

    say "btrfs: @ (/), @home, @log (/var/log)"
    mkfs.btrfs -f -L root /dev/mapper/cryptroot
    mount /dev/mapper/cryptroot /mnt
    for s in @ @home @log; do btrfs subvolume create "/mnt/$s"; done
    umount /mnt

    opts=compress=zstd:3,noatime
    mount -o "subvol=@,$opts" /dev/mapper/cryptroot /mnt
    mkdir -p /mnt/home /mnt/var/log /mnt/boot/efi
    mount -o "subvol=@home,$opts" /dev/mapper/cryptroot /mnt/home
    mount -o "subvol=@log,$opts" /dev/mapper/cryptroot /mnt/var/log
    mount "$EFI_PART" /mnt/boot/efi
fi

# --------------------------------------------------------------------------
# UUIDs: read from the partitions that are mounted now, never typed
# --------------------------------------------------------------------------
say "UUIDs"
EFI_PART=$(findmnt -no SOURCE /mnt/boot/efi)
LUKS_PART=$(cryptsetup status cryptroot | awk '$1 == "device:" {print $2}')
EFI_UUID=$(blkid -s UUID -o value "$EFI_PART")
LUKS_UUID=$(cryptsetup luksUUID "$LUKS_PART")
[[ "$EFI_UUID" =~ ^[0-9A-F]{4}-[0-9A-F]{4}$ ]] || die "odd EFI UUID '$EFI_UUID' on $EFI_PART"
[[ "$LUKS_UUID" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] \
    || die "odd LUKS UUID '$LUKS_UUID' on $LUKS_PART"
cryptsetup luksDump "$LUKS_PART" | grep -q 'PBKDF:.*pbkdf2' \
    || die "$LUKS_PART isn't PBKDF2, which GRUB needs; wipe and start over"
echo "EFI  $EFI_PART  $EFI_UUID"
echo "LUKS $LUKS_PART  $LUKS_UUID"

# hosts/<hostname>.scm, from the hardware and these UUIDs
scm_bool() { if [ "$1" = true ]; then echo "#t"; else echo "#f"; fi; }
cat > "$HOSTFILE" <<EOF
;; $HOST: $model
;; scripts/install.sh writes this file from the hardware and the new
;; partitions; commit it after an install.
;;   sudo guix system reconfigure /etc/guix-config/hosts/$HOST.scm
(add-to-load-path (dirname (dirname (current-filename))))
(use-modules (pharper system))

(pharper-system
 #:host-name "$HOST"
 #:laptop? $(scm_bool $laptop)
 #:cpu '$cpu
 #:fingerprint? $(scm_bool $fingerprint)
 ;; the disk's EFI partition and LUKS volume
 #:efi-uuid "$EFI_UUID"
 #:luks-uuid "$LUKS_UUID")
EOF
echo "wrote hosts/$HOST.scm"

# --------------------------------------------------------------------------
say "Swap for the install (the installer runs in RAM)"
if ! swapon --show=NAME --noheadings | grep -qx /mnt/swapfile; then
    rm -f /mnt/swapfile
    # btrfs: a swap file must be no-copy-on-write, made before it has data
    truncate -s 0 /mnt/swapfile
    chattr +C /mnt/swapfile
    fallocate -l 16G /mnt/swapfile
    chmod 600 /mnt/swapfile
    mkswap /mnt/swapfile >/dev/null
    swapon /mnt/swapfile
fi
swapon --show

say "Store on the new disk (cow-store)"
herd start cow-store /mnt

say "Trusting nonguix's substitutes (prebuilt kernel and firmware)"
# the key is here as well as in keys/nonguix.pub (which the system uses),
# so this step doesn't depend on that file
NONGUIX_KEY='(public-key (ecc (curve Ed25519) (q #C1FD53E5D4CE971933EC50C9F307AE2171A2D3B52C804642A7A35F84F3A4EA98#)))'
printf '%s\n' "$NONGUIX_KEY" | guix archive --authorize \
    || die "couldn't trust nonguix's key (see above)"
echo ok

# --------------------------------------------------------------------------
# Guix's source: a shallow clone deepened in steps, each one retried on its
# own; the installed system keeps it as /srv/guix (channels.scm)
# --------------------------------------------------------------------------
say "Guix's source in /srv/guix (slow, in steps; safe to interrupt and re-run)"
mkdir -p /mnt/srv
if [ -L /srv ] || [ ! -e /srv ] || rmdir /srv 2>/dev/null; then
    ln -sfn /mnt/srv /srv
fi
[ "$(readlink -f /srv)" = /mnt/srv ] || die "/srv is in the way; move it and run again"
if [ ! -d /srv/guix/.git ]; then
    rm -rf /srv/guix
    retry 10 git clone --depth 1 --branch master "$GUIX_URL" /srv/guix
fi
retry 10 git -C /srv/guix fetch -q origin keyring:keyring
while [ -f /srv/guix/.git/shallow ]; do
    git -C /srv/guix fetch -q --deepen 20000 origin master || { echo "a step failed; again" >&2; sleep 5; }
    echo "  $(git -C /srv/guix rev-list --count HEAD) commits so far"
done
git -C /srv/guix cat-file -e "$GUIX_COMMIT^{commit}" 2>/dev/null \
    || retry 10 git -C /srv/guix fetch -q origin master
git -C /srv/guix cat-file -e "$GUIX_COMMIT^{commit}" || die "Guix commit $GUIX_COMMIT not in /srv/guix"

# the channels, pinned for this install
PINNED=/root/channels-pinned.scm
awk -v g="$GUIX_COMMIT" -v n="$NONGUIX_COMMIT" '
    /\(branch "master"\)/ { c++; sub(/\(branch "master"\)/, "(commit \"" (c == 1 ? g : n) "\")") }
    { print }' "$REPO/channels.scm" > "$PINNED"
[ "$(grep -c '(commit "' "$PINNED")" = 2 ] || die "couldn't pin the channels"

# --------------------------------------------------------------------------
say "The config (/etc/guix-config) and the dotfiles (~/dotfiles, $DOTFILES_BRANCH)"
mkdir -p /mnt/etc
if [ "$(readlink -f "$REPO")" != /mnt/etc/guix-config ]; then
    # replaced on every run: edits belong in $REPO
    [ -d /mnt/etc/guix-config ] && echo "replacing /mnt/etc/guix-config with $REPO"
    rm -rf /mnt/etc/guix-config
    cp -a "$REPO" /mnt/etc/guix-config
fi
HOMEDIR=/mnt/home/$USER_NAME
mkdir -p "$HOMEDIR/src"
ln -sfn /etc/guix-config "$HOMEDIR/src/guix"
if [ ! -d "$HOMEDIR/dotfiles/.git" ]; then
    rm -rf "$HOMEDIR/dotfiles"
    retry 5 git clone --branch "$DOTFILES_BRANCH" "$DOTFILES_URL" "$HOMEDIR/dotfiles"
fi
# the dotfiles' remote by ssh, as on the other machines (pushing needs your key)
git -C "$HOMEDIR/dotfiles" remote set-url --push origin git@codeberg.org:gluesniffmonkey/dotfiles.git
chown -R "$USER_UID:$USER_GID" "$HOMEDIR" /mnt/etc/guix-config /mnt/srv/guix

# --------------------------------------------------------------------------
say "Installing (guix system init); the first part fetches and builds Guix itself"
cd /mnt/etc/guix-config
# keep Guix's checkouts on the disk, not in the installer's RAM
export XDG_CACHE_HOME=/mnt/var/cache/guix-install
mkdir -p "$XDG_CACHE_HOME"
# Guix itself first (downloads and builds, so retried), then the config is
# checked once on its own: a mistake in it fails in seconds with its
# message, instead of three slow retries of the whole install
retry 3 guix time-machine -C "$PINNED" -- describe >/dev/null \
    || die "couldn't get Guix $GUIX_COMMIT (see above); run this again"
echo "checking the config (hosts/$HOST.scm, pharper/*.scm)"
guix time-machine -C "$PINNED" -- \
    system build -d --no-grafts "hosts/$HOST.scm" >/dev/null \
    || die "the config has an error (above). Fix it in $REPO (not in /mnt/etc/guix-config, which is replaced on every run) and run this again: the disk stays as it is."
echo ok
retry 3 guix time-machine -C "$PINNED" -- \
    system init "hosts/$HOST.scm" /mnt --substitute-urls="$SUBSTITUTES" --fallback \
    || die "the install failed (see above). Fix it and run this again: the disk stays as it is."

# the checkouts, so your first `guix pull` doesn't fetch them again
mkdir -p "$HOMEDIR/.cache/guix"
cp -a "$XDG_CACHE_HOME/guix/checkouts" "$HOMEDIR/.cache/guix/" 2>/dev/null || true
chown -R "$USER_UID:$USER_GID" "$HOMEDIR/.cache"
rm -rf "$XDG_CACHE_HOME"

# --------------------------------------------------------------------------
say "Cleaning up"
cd /
swapoff /mnt/swapfile && rm -f /mnt/swapfile
herd stop cow-store 2>/dev/null || true
sync
umount -R /mnt || echo "(couldn't unmount everything; the reboot will)"
cryptsetup close cryptroot 2>/dev/null || true

cat <<EOF

Installed $HOST. Now:
  1. reboot, and take the USB stick out
  2. type the disk passphrase at GRUB ("Enter passphrase for ..."); unlocking
     takes 10-30 s, and it's asked only once
  3. at the login screen press Ctrl+Alt+F2, log in as root (no password):
       passwd              (root's password)
       passwd $USER_NAME       (yours)
       exit
     then Ctrl+Alt+F1 and log in as $USER_NAME: mango starts
  4. in a terminal:
       mise install        (Claude Code, gh, uv, cliamp, etesync-dav, ...)
       cd ~/src/guix && git add hosts/$HOST.scm && git commit -m "$HOST: hosts file from install.sh"
     The Flathub apps (Focus Timer, Discord, LocalSend) install by
     themselves once the network is up.
EOF
