#!@runtimeShell@
# ~/nixos-config/installer/install-host.sh
# Guided, fully offline installer baked into an `installer-<host>` ISO (./offline.nix).
# The target system's closure and disko script are already in the ISO's /nix/store,
# so nothing here touches the network. Written for a non-technical person at the
# keyboard: every question is plain English and nothing is erased without typing ERASE.
#
# Substituted at build time: the values below, plus @runtimeShell@ and @path@.

set -euo pipefail
set -E # let the ERR trap fire inside functions too
export PATH="@path@:$PATH"

HOST="@host@"
USER_NAME="@user@"
TOPLEVEL="@toplevel@"
DISKO_SCRIPT="@diskoScript@"
CONFIGURED_DISK="@configuredDisk@"
COMMITTED_HW="@hwConfig@"
SET_PASSWORD="@setPassword@"

if [[ $EUID -ne 0 ]]; then exec sudo "$0" "$@"; fi

say() { printf '\n\e[1m%s\e[0m\n' "$*"; }

on_error() {
  sync || true # a power-off after this must not lose what was already written
  printf '\n\e[1;31m%s\e[0m\n' "Something went wrong and the install did not finish."
  echo "Take a photo of this screen and send it to Lando."
  echo "Nothing is broken by stopping here. You can run the installer again with: install-$HOST"
  exit 1
}
trap on_error ERR

clear || true
cat <<EOF

  ==============================================================
     This will install Linux (NixOS) for:  $HOST
     Everything needed is on this USB stick: no internet needed.
  ==============================================================

EOF

# --- 1. Pick the disk --------------------------------------------------------------
# Leave out the USB stick we booted from (the device behind /iso), CD drives and
# RAM disks; list everything else.
BOOT_SRC=$(findmnt -no SOURCE /iso 2>/dev/null || true)
BOOT_DISK=""
if [[ -n "$BOOT_SRC" ]]; then
  BOOT_DISK=$(lsblk -no PKNAME "$BOOT_SRC" 2>/dev/null | head -n1 || true)
  [[ -n "$BOOT_DISK" ]] && BOOT_DISK="/dev/$BOOT_DISK"
fi

mapfile -t DISKS < <(lsblk -dnpo NAME,TYPE | awk '$2 == "disk" { print $1 }' \
  | grep -vE '^/dev/(loop|zram|sr|ram)' | grep -vxF "${BOOT_DISK:-/nonexistent}" || true)

if [[ ${#DISKS[@]} -eq 0 ]]; then
  say "I can't find a drive to install onto."
  echo "Take a photo of this screen and send it to Lando."
  exit 1
fi

describe() {
  local size model tran
  size=$(lsblk -dno SIZE "$1" | xargs)
  model=$(lsblk -dno MODEL "$1" | xargs)
  tran=$(lsblk -dno TRAN "$1" | xargs)
  printf '%s  %s%s' "$size" "${model:-unknown drive}" "${tran:+ ($tran)}"
}

DEFAULT=1
echo "These are the drives in this computer:"
echo
for i in "${!DISKS[@]}"; do
  n=$((i + 1))
  mark=""
  if [[ "${DISKS[$i]}" == "$CONFIGURED_DISK" ]]; then DEFAULT=$n; mark="   <- the usual one"; fi
  printf '   %d)  %s   [%s]%s\n' "$n" "$(describe "${DISKS[$i]}")" "${DISKS[$i]}" "$mark"
done
echo

while true; do
  read -r -p "Which drive should Linux go on? [$DEFAULT]: " choice
  choice=${choice:-$DEFAULT}
  if [[ "$choice" =~ ^[0-9]+$ ]] && (( choice >= 1 && choice <= ${#DISKS[@]} )); then
    break
  fi
  echo "Please type one of the numbers above."
done
DISK=${DISKS[$((choice - 1))]}

# --- 2. Confirm the erase ----------------------------------------------------------
echo
printf '\e[1;31m%s\e[0m\n' "EVERYTHING on this drive will be erased:"
echo "   $(describe "$DISK")   [$DISK]"
lsblk -no NAME,SIZE,FSTYPE,LABEL "$DISK" | sed 's/^/     /'
echo
read -r -p "Type ERASE (in capitals) to continue, or anything else to stop: " confirm
if [[ "$confirm" != "ERASE" ]]; then
  say "Stopped. Nothing was changed."
  echo "Run install-$HOST to start again."
  exit 0
fi

# --- 3. Password -------------------------------------------------------------------
if [[ "$SET_PASSWORD" == "true" ]]; then
  echo
  echo "Now choose the password for logging in as '$USER_NAME'."
  echo "(Nothing shows on screen while you type. That's normal.)"
  while true; do
    read -r -s -p "   Password: " pw1; echo
    read -r -s -p "   Same password again: " pw2; echo
    if [[ -z "$pw1" ]]; then echo "   The password can't be empty."; continue; fi
    [[ "$pw1" == "$pw2" ]] && break
    echo "   Those didn't match, let's try again."
  done
fi

# --- 4. Partition (disko) ----------------------------------------------------------
say "Preparing the drive..."
if [[ "$DISK" == "$CONFIGURED_DISK" ]]; then
  "$DISKO_SCRIPT"
else
  # The disko script is plain shell with the configured device written in as text.
  # Partitions and filesystems are addressed by partlabel, so swapping the whole-disk
  # path is the only change needed (and the installed system doesn't depend on it).
  sed -E "s#${CONFIGURED_DISK}([^A-Za-z0-9]|\$)#${DISK}\\1#g" "$DISKO_SCRIPT" > /tmp/disko-script
  chmod +x /tmp/disko-script
  /tmp/disko-script
fi

# --- 5. Install --------------------------------------------------------------------
say "Installing (this takes a while, the screen will scroll)..."
nixos-install --system "$TOPLEVEL" --no-root-passwd --no-channel-copy \
  --option substituters ""

# --- 6. Password -------------------------------------------------------------------
if [[ "$SET_PASSWORD" == "true" ]]; then
  printf '%s:%s\n' "$USER_NAME" "$pw1" | nixos-enter --root /mnt -c 'chpasswd'
  unset pw1 pw2
fi

# --- 7. Hardware check -------------------------------------------------------------
# The system was built with the hardware config committed in the repo. Save what this
# machine actually reports, and warn if it needs drivers the committed one lacks.
# The install has already succeeded here: nothing below may report it as failed.
trap - ERR
set +e
HW_OUT=/mnt/var/lib/nixos-install
mkdir -p "$HW_OUT"
HW_NOTE=""
if nixos-generate-config --no-filesystems --root /mnt --show-hardware-config \
     > "$HW_OUT/hardware-configuration.nix" 2>/dev/null; then
  # usb_storage/uas/sr_mod are detected because the installer stick itself is plugged
  # in; they say nothing about the machine, so they never count as a difference.
  mods() {
    grep -E 'boot\.initrd\.availableKernelModules' "$1" | grep -oE '"[^"]+"' | tr -d '"' \
      | grep -vxE 'usb_storage|uas|sr_mod' | sort -u
  }
  cpu() { grep -oE 'hardware\.cpu\.(amd|intel)' "$1" | head -n1 || true; }
  missing=$(comm -13 <(mods "$COMMITTED_HW") <(mods "$HW_OUT/hardware-configuration.nix") | xargs || true)
  have_cpu=$(cpu "$HW_OUT/hardware-configuration.nix")
  # A machine that reports no CPU vendor (a VM) isn't a mismatch.
  if [[ -n "$missing" ]] || { [[ -n "$have_cpu" ]] && [[ "$have_cpu" != "$(cpu "$COMMITTED_HW")" ]]; }; then
    HW_NOTE="This computer's hardware looks a bit different from what Lando has on file
(extra drivers: ${missing:-none}; CPU: ${have_cpu#hardware.cpu.}).
It will most likely start fine. Either way, tell Lando so he can update it."
  fi
fi

# --- Done --------------------------------------------------------------------------
sync
umount -R /mnt 2>/dev/null || true
echo
printf '\e[1;32m%s\e[0m\n' "All done! Linux is installed on $HOST."
[[ -n "$HW_NOTE" ]] && { echo; echo "$HW_NOTE"; }
echo
echo "Next:"
echo "  1. Pull out the USB stick."
echo "  2. Press Enter. The computer restarts into the new system."
echo "  3. Log in as '$USER_NAME' with the password you just chose."
echo
read -r -p "Press Enter to restart... " _
systemctl reboot
