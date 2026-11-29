#!/bin/bash
# CI check: the direct-download install refuses a Helium that was changed after
# signing (tampered) or signed by someone else (re-signed), installs nothing
# and leaves no disk image attached; the same harness accepts the genuine app.
# Usage: dmg_refusal.sh INSTALL_SH GENUINE_HELIUM_APP
set -euo pipefail
script=$1 genuine=$2
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
sed '$d' "$script" > "$W/funcs.sh"            # the script's functions, without main

make_dmg() {   # make_dmg NAME: a disk image with $W/NAME/Helium.app
  hdiutil create -quiet -fs HFS+ -srcfolder "$W/$1" -format UDZO "$W/$1.dmg"
}
mkdir "$W/genuine" "$W/tampered" "$W/resigned"
ditto "$genuine" "$W/genuine/Helium.app"
ditto "$genuine" "$W/tampered/Helium.app"
f=$(find "$W/tampered/Helium.app/Contents/Resources" -maxdepth 1 -type f -name '*.icns' | head -n 1)
printf 'x' >> "$f"
ditto "$genuine" "$W/resigned/Helium.app"
xattr -cr "$W/resigned/Helium.app"
codesign -f --deep -s - "$W/resigned/Helium.app"
for c in genuine tampered resigned; do make_dmg "$c"; done

fail=0
for c in genuine tampered resigned; do
  set +e
  DMG="$W/$c.dmg" DEST="$W/dest-$c" /bin/bash -c '
    set -euo pipefail
    source "$1"
    TMP=$(mktemp -d "$2/run.XXXXXX"); LANG_UI=en; TEST_MODE=1; MOUNT=""
    # Stand in for the network: report a release and serve the prepared image.
    curl() {
      case " $* " in
        *" -w "*) echo https://github.com/imputnet/helium-macos/releases/tag/0.0.0.1 ;;
        *) local o=""; while [ $# -gt 0 ]; do [ "$1" != -o ] || o=$2; shift; done; cp "$DMG" "$o" ;;
      esac
    }
    rc=0; install_helium_dmg "$DEST" || rc=1
    if [ -n "$MOUNT" ] || mount | grep -F "$TMP" >/dev/null; then echo "image left attached"; exit 3; fi
    exit "$rc"' _ "$W/funcs.sh" "$W" >/dev/null 2>&1
  rc=$?
  set -e
  installed=no; [ ! -e "$W/dest-$c/Helium.app" ] || installed=yes
  echo "$c: install exit $rc, installed: $installed"
  case $c in
    genuine) [ "$rc" = 0 ] && [ "$installed" = yes ] || fail=1 ;;
    *)       [ "$rc" = 1 ] && [ "$installed" = no ] || fail=1 ;;
  esac
done
[ "$fail" = 0 ] || { echo "FAIL"; exit 1; }
echo "ok"
