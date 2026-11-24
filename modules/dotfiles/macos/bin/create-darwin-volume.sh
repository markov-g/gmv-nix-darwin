#!/bin/sh
# Create an APFS volume named "OneD" on the boot container and mount it at
# /OneD on every boot (synthetic.conf + fstab).
#
# Why it looks paranoid:
#   - Every check runs first. Nothing on disk changes until all of them pass.
#   - "Couldn't tell" is never treated as "no". Unexpected tool output stops
#     the script with a message instead of falling through to a default.
#   - Every change is verified by re-reading system state afterwards.
#   - Safe to re-run: each step is skipped when its end state already holds.
#
# Uninstall:
#   1. sudo vifs                        (delete the /OneD line)
#   2. diskutil apfs deleteVolume OneD
#   3. Remove the 'OneD' line from /etc/synthetic.conf, then reboot.

set -eu

readonly VOLUME_NAME='OneD'
readonly MOUNT_POINT='/OneD'
readonly SYNTHETIC_CONF='/etc/synthetic.conf'
readonly FSTAB='/etc/fstab'
readonly LOCK_DIR='/tmp/create-oned-volume.lock'

# Absolute paths: a weird $PATH (cron, launchd, a user's ~/bin shims) can't
# swap in a different diskutil/xmllint behind our back.
readonly UNAME='/usr/bin/uname'
readonly SW_VERS='/usr/bin/sw_vers'
readonly DISKUTIL='/usr/sbin/diskutil'
readonly XMLLINT='/usr/bin/xmllint'
readonly FDESETUP='/usr/bin/fdesetup'
readonly SYSCTL='/usr/sbin/sysctl'
readonly SYSTEM_PROFILER='/usr/sbin/system_profiler'
readonly VIFS='/usr/sbin/vifs'
readonly ED='/bin/ed'
readonly SUDO='/usr/bin/sudo'
readonly APFS_UTIL='/System/Library/Filesystems/apfs.fs/Contents/Resources/apfs.util'

PATH='/usr/bin:/bin:/usr/sbin:/sbin'
LC_ALL='C'
export PATH LC_ALL
umask 022

# State filled in by the preflight checks.
OS_MAJOR=''
ROOT_DISK=''
VOL_DEV=''
VOL_UUID=''
SYNTH_PRESENT=0
FSTAB_PRESENT=0

info() { printf '%s\n' "$*" >&2; }
die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

# Run an XPath expression that returns a string or number (count(), string()).
# Those always succeed on valid XML, so a non-zero exit really means the tool
# or the input is broken. Node-set queries are avoided on purpose: "no match"
# and "tool failed" look the same there. --nonet stops any fetch of the
# Apple DTD that diskutil's plist output references.
xq() {
  printf '%s\n' "$1" | "$XMLLINT" --nonet --xpath "$2" - 2>/dev/null
}

is_uint() {
  case "$1" in '' | *[!0-9]*) return 1 ;; esac
}

# ---------------------------------------------------------------- preflight

check_platform() {
  [ "$("$UNAME" -s)" = 'Darwin' ] || die "this script only runs on macOS"

  ver=$("$SW_VERS" -productVersion) || die "sw_vers failed"
  OS_MAJOR=${ver%%.*}
  is_uint "$OS_MAJOR" || die "unexpected macOS version string '$ver'"
  if [ "$OS_MAJOR" -eq 10 ]; then
    minor=${ver#10.}
    minor=${minor%%.*}
    is_uint "$minor" || die "unexpected macOS version string '$ver'"
    [ "$minor" -ge 15 ] || die "macOS 10.15 or newer is required (found $ver)"
  fi

  for tool in "$DISKUTIL" "$XMLLINT" "$FDESETUP" "$SYSCTL" "$VIFS" "$ED" "$SUDO" "$APFS_UTIL"; do
    [ -x "$tool" ] || die "required tool not found: $tool"
  done
}

acquire_lock() {
  mkdir "$LOCK_DIR" 2>/dev/null || die "another run is in progress (or a crashed run left $LOCK_DIR behind; remove it if you're sure)"
  trap 'rmdir "$LOCK_DIR" 2>/dev/null || :' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  trap 'exit 129' HUP
}

# Prints "<exact> <bad>": how many lines are exactly the volume name, and how
# many start with the name followed by whitespace or CR (a symlink entry,
# trailing spaces, CRLF line endings). Lines like "OneDrive" are left alone.
synthetic_conf_counts() {
  if [ ! -e "$SYNTHETIC_CONF" ]; then
    echo '0 0'
    return 0
  fi
  [ -r "$SYNTHETIC_CONF" ] || die "cannot read $SYNTHETIC_CONF"
  awk -v n="$VOLUME_NAME" '
        $0 == n { exact++; next }
        index($0, n) == 1 && substr($0, length(n) + 1, 1) ~ /[ \t\r]/ { bad++ }
        END { printf "%d %d\n", exact, bad }
    ' "$SYNTHETIC_CONF"
}

check_synthetic_conf() {
  if [ -L "$MOUNT_POINT" ]; then
    die "$MOUNT_POINT is a symlink to '$(readlink "$MOUNT_POINT")'. Remove it (and any '$VOLUME_NAME<TAB>target' line in $SYNTHETIC_CONF, then reboot)."
  fi
  if [ -e "$MOUNT_POINT" ] && [ ! -d "$MOUNT_POINT" ]; then
    die "$MOUNT_POINT exists but is not a directory"
  fi

  counts=$(synthetic_conf_counts) || die "could not parse $SYNTHETIC_CONF"
  exact=${counts% *}
  bad=${counts#* }
  if [ "$bad" -gt 0 ]; then
    die "$SYNTHETIC_CONF has a '$VOLUME_NAME' line with extra characters (a symlink entry, trailing spaces or CRLF). Make it exactly '$VOLUME_NAME', then reboot and re-run."
  fi
  if [ "$exact" -ge 1 ]; then SYNTH_PRESENT=1; else SYNTH_PRESENT=0; fi
}

find_root_disk() {
  xml=$("$DISKUTIL" info -plist /) || die "diskutil info / failed"
  ROOT_DISK=$(xq "$xml" "string(/plist/dict/key[.='ParentWholeDisk']/following-sibling::*[1])") ||
    die "could not parse 'diskutil info -plist /'"
  printf '%s\n' "$ROOT_DISK" | grep -Eqx 'disk[0-9]+' ||
    die "unexpected boot container identifier '$ROOT_DISK'"
}

# Sets VOL_DEV to the device of the volume named exactly $VOLUME_NAME in the
# boot container, or to '' if there is none.
find_volume() {
  xml=$("$DISKUTIL" apfs list -plist "$ROOT_DISK") || die "diskutil apfs list $ROOT_DISK failed"
  vols="/plist/dict/key[.='Containers']/following-sibling::*[1]/dict/key[.='Volumes']/following-sibling::*[1]/dict"
  match="${vols}[key[.='Name']/following-sibling::*[1][self::string][.='$VOLUME_NAME']]"

  # Sanity check: the boot container always has volumes. Seeing zero means
  # the plist layout changed, and "not found" would be a lie that leads to
  # creating a duplicate volume on every run.
  total=$(xq "$xml" "count($vols)") || die "could not parse 'diskutil apfs list' output"
  is_uint "$total" && [ "$total" -ge 1 ] ||
    die "found no volumes in $ROOT_DISK; 'diskutil apfs list -plist' format may have changed, refusing to guess"

  n=$(xq "$xml" "count($match)") || die "could not parse 'diskutil apfs list' output"
  is_uint "$n" || die "unexpected volume count '$n'"
  case "$n" in
  0) VOL_DEV='' ;;
  1)
    VOL_DEV=$(xq "$xml" "string($match/key[.='DeviceIdentifier']/following-sibling::*[1])") ||
      die "could not read the device of volume '$VOLUME_NAME'"
    printf '%s\n' "$VOL_DEV" | grep -Eqx 'disk[0-9]+s[0-9]+' ||
      die "unexpected device identifier '$VOL_DEV' for volume '$VOLUME_NAME'"
    ;;
  *) die "found $n volumes named '$VOLUME_NAME' in $ROOT_DISK; delete the extras first" ;;
  esac
}

volume_field() { # $1 = device, $2 = key in 'diskutil info -plist'
  xml=$("$DISKUTIL" info -plist "$1") || die "diskutil info $1 failed"
  xq "$xml" "string(/plist/dict/key[.='$2']/following-sibling::*[1])" ||
    die "could not parse 'diskutil info -plist $1'"
}

read_volume_uuid() {
  VOL_UUID=$(volume_field "$VOL_DEV" VolumeUUID) || exit 1
  printf '%s\n' "$VOL_UUID" |
    grep -Eqix '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' ||
    die "unexpected UUID '$VOL_UUID' for $VOL_DEV"
}

upper() { printf '%s' "$1" | tr '[:lower:]' '[:upper:]'; }

# Sets FSTAB_PRESENT=1 when exactly one active line mounts our volume at
# $MOUNT_POINT. Dies on anything ambiguous: several lines, or a line that
# mounts some other device there. Commented-out lines are ignored.
check_fstab() {
  FSTAB_PRESENT=0
  [ -e "$FSTAB" ] || return 0
  [ -r "$FSTAB" ] || die "cannot read $FSTAB"

  specs=$(awk -v mp="$MOUNT_POINT" '$1 !~ /^#/ && $2 == mp { print $1 }' "$FSTAB") ||
    die "could not parse $FSTAB"
  [ -n "$specs" ] || return 0

  n=$(printf '%s\n' "$specs" | wc -l | tr -d ' ')
  [ "$n" -eq 1 ] || die "$FSTAB has $n active entries for $MOUNT_POINT; keep one (sudo vifs)"

  if [ "$specs" = "LABEL=$VOLUME_NAME" ]; then
    FSTAB_PRESENT=1
  elif [ -n "$VOL_UUID" ] && [ "$(upper "$specs")" = "UUID=$(upper "$VOL_UUID")" ]; then
    FSTAB_PRESENT=1
  elif [ -n "$VOL_UUID" ]; then
    die "$FSTAB mounts '$specs' at $MOUNT_POINT, but the '$VOLUME_NAME' volume is UUID=$VOL_UUID. Fix it with 'sudo vifs'."
  else
    die "$FSTAB mounts '$specs' at $MOUNT_POINT, but no '$VOLUME_NAME' volume exists. Remove that line with 'sudo vifs'."
  fi
}

# Apple silicon and T2 Macs encrypt internal APFS volumes with a hardware key
# even when FileVault is off. Intel Macs without a T2 do not.
hardware_encrypts_volumes() {
  arm=$("$SYSCTL" -n hw.optional.arm64 2>/dev/null) || arm=0
  [ "$arm" = '1' ] && return 0
  if [ -x "$SYSTEM_PROFILER" ] && "$SYSTEM_PROFILER" SPiBridgeDataType 2>/dev/null | grep -q 'T2'; then
    return 0
  fi
  return 1
}

check_filevault() {
  # fdesetup isactive: exit 0 + "true" = on, 1 + "false" = off, 2 = on but busy.
  fv_out=$("$FDESETUP" isactive 2>/dev/null) && fv_rc=0 || fv_rc=$?
  case "$fv_rc:$fv_out" in
  0:true | 2:*) fv='on' ;;
  1:false) fv='off' ;;
  *) die "could not determine FileVault state (fdesetup exit $fv_rc, output '$fv_out'); refusing to create a volume" ;;
  esac
  [ "$fv" = 'on' ] || return 0

  hardware_encrypts_volumes ||
    die "FileVault is on and this Mac can't hardware-encrypt a new volume; refusing to create an unencrypted one"
  info "note: FileVault is on. The new volume will be encrypted with this Mac's hardware key,"
  info "      but not with your FileVault password, so it unlocks without it."
}

# ------------------------------------------------------------------ changes

add_synthetic_entry() {
  info "Adding '$VOLUME_NAME' to $SYNTHETIC_CONF..."
  # If the file doesn't end in a newline, appending would glue our name onto
  # the last existing entry and break it. Start on a fresh line instead.
  prefix=''
  if [ -s "$SYNTHETIC_CONF" ] && [ -n "$(tail -c 1 "$SYNTHETIC_CONF")" ]; then
    prefix='
'
  fi
  printf '%s%s\n' "$prefix" "$VOLUME_NAME" | "$SUDO" /usr/bin/tee -a "$SYNTHETIC_CONF" >/dev/null ||
    die "could not write $SYNTHETIC_CONF"
  check_synthetic_conf
  [ "$SYNTH_PRESENT" -eq 1 ] || die "wrote $SYNTHETIC_CONF but the '$VOLUME_NAME' line isn't there"
}

create_mount_point() {
  info "Creating $MOUNT_POINT from $SYNTHETIC_CONF..."
  # Catalina used -B; Big Sur and later use -t.
  if [ "$OS_MAJOR" -eq 10 ]; then flag='-B'; else flag='-t'; fi
  "$SUDO" "$APFS_UTIL" "$flag" >/dev/null 2>&1 || :
  [ -d "$MOUNT_POINT" ] || die "$MOUNT_POINT still doesn't exist. Reboot so macOS reads $SYNTHETIC_CONF, then re-run."
}

create_volume() {
  info "Creating APFS volume '$VOLUME_NAME' in $ROOT_DISK..."
  "$SUDO" "$DISKUTIL" apfs addVolume "$ROOT_DISK" APFS "$VOLUME_NAME" -mountpoint "$MOUNT_POINT" >&2 ||
    die "diskutil apfs addVolume failed"
  find_volume
  [ -n "$VOL_DEV" ] || die "addVolume reported success but no '$VOLUME_NAME' volume is listed"
  read_volume_uuid
}

add_fstab_entry() {
  info "Adding $MOUNT_POINT to $FSTAB..."
  # vifs locks fstab while editing. ed takes its script from stdin. EDITOR is
  # set inside sudo via env so sudoers' env_reset can't strip it (otherwise
  # vifs would launch vi on a pipe).
  # shellcheck disable=SC2016  # '$a' is an ed command, not a shell variable
  printf '$a\nUUID=%s %s apfs rw,nobrowse\n.\nw\nq\n' "$VOL_UUID" "$MOUNT_POINT" |
    "$SUDO" /usr/bin/env EDITOR="$ED" "$VIFS" >/dev/null 2>&1 ||
    die "vifs failed; add this line with 'sudo vifs': UUID=$VOL_UUID $MOUNT_POINT apfs rw,nobrowse"
  check_fstab
  [ "$FSTAB_PRESENT" -eq 1 ] ||
    die "fstab entry missing after vifs; add it with 'sudo vifs': UUID=$VOL_UUID $MOUNT_POINT apfs rw,nobrowse"
}

ensure_mounted() {
  mp=$(volume_field "$VOL_DEV" MountPoint) || exit 1
  [ "$mp" = "$MOUNT_POINT" ] && return 0
  if [ -n "$mp" ]; then
    info "Unmounting $VOL_DEV from $mp..."
    "$SUDO" "$DISKUTIL" unmount "$VOL_DEV" >/dev/null ||
      die "could not unmount $VOL_DEV from $mp (files in use?)"
  fi
  info "Mounting $VOL_DEV at $MOUNT_POINT..."
  "$SUDO" "$DISKUTIL" mount -mountPoint "$MOUNT_POINT" "$VOL_DEV" >/dev/null ||
    die "could not mount $VOL_DEV at $MOUNT_POINT"
  mp=$(volume_field "$VOL_DEV" MountPoint) || exit 1
  [ "$mp" = "$MOUNT_POINT" ] || die "$VOL_DEV is mounted at '$mp', expected $MOUNT_POINT"
}

# --------------------------------------------------------------------- main

main() {
  info ""
  info "This creates an APFS volume '$VOLUME_NAME' and mounts it at $MOUNT_POINT on every boot."
  info "Uninstall: 'sudo vifs' (drop the $MOUNT_POINT line), 'diskutil apfs deleteVolume $VOLUME_NAME',"
  info "           remove '$VOLUME_NAME' from $SYNTHETIC_CONF, reboot."
  info ""

  # 1. Read-only checks. Nothing changes until all of these pass.
  check_platform
  acquire_lock
  check_synthetic_conf
  find_root_disk
  find_volume
  [ -z "$VOL_DEV" ] || read_volume_uuid
  check_fstab
  [ -n "$VOL_DEV" ] || check_filevault

  # 2. Changes. Each one is skipped if already done and verified if not.
  "$SUDO" -v || die "administrator rights (sudo) are required"
  [ "$SYNTH_PRESENT" -eq 1 ] || add_synthetic_entry
  [ -d "$MOUNT_POINT" ] || create_mount_point
  if [ -n "$VOL_DEV" ]; then
    info "Using existing volume '$VOLUME_NAME' ($VOL_DEV, UUID=$VOL_UUID)"
  else
    create_volume
  fi
  [ "$FSTAB_PRESENT" -eq 1 ] || add_fstab_entry
  ensure_mounted

  info ""
  info "Done: '$VOLUME_NAME' ($VOL_DEV) is mounted at $MOUNT_POINT and set to mount at boot."
  info "Optional, to stop Spotlight indexing it:  sudo mdutil -i off $MOUNT_POINT"
}

main "$@"
