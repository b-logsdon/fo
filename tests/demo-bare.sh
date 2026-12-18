#!/usr/bin/env bash
# demo-bare.sh - per-drive layout test: one bare drive on exFAT, one browsable
# drive, mixed syncing, installs from a bare peer, report and copy counting.
#
#   ./demo-bare.sh [DEMO_ROOT]      (default /tmp/fo-bare-demo; wiped first)
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
export PATH="$HERE/../bin:$PATH"
ROOT=${1:-/tmp/fo-bare-demo}
case $ROOT in /tmp/*) ;; *) echo "refusing: DEMO_ROOT must be under /tmp"; exit 1;; esac
export GIT_AUTHOR_NAME=Demo GIT_AUTHOR_EMAIL=demo@example.invalid
export GIT_COMMITTER_NAME=Demo GIT_COMMITTER_EMAIL=demo@example.invalid

step() { printf '\n========== %s ==========\n' "$*"; }
run()  { printf '$ %s\n' "$*"; "$@" 2>&1 | grep -vE '^\[INFO\]|^action summary:|^  [a-z_.]+ \(|^[a-z_.]+\((ok|notneeded)\)|^Hints: |^[0-9]: Updates were rejected|^hint: ' ; return "${PIPESTATUS[0]}"; }
bytes() { find "$@" -type f -printf '%s\n' 2>/dev/null | awk '{s+=$1}END{printf "%.1f MiB", s/1048576}'; }

FATMNT=$ROOT/usb-fat-mnt
if mountpoint -q "$FATMNT" 2>/dev/null; then fusermount -u "$FATMNT" || umount "$FATMNT"; fi
rm -rf "$ROOT"; mkdir -p "$ROOT"/{laptop,server,usb-blue,newbox} "$FATMNT"
L=$ROOT/laptop/catalog S=$ROOT/server/catalog B=$ROOT/usb-blue/catalog F=$FATMNT/catalog.git

step "0. exFAT image for the bare drive"
FATKIND=dir
if [ "$(id -u)" = 0 ] && command -v mkfs.exfat >/dev/null && command -v mount.exfat-fuse >/dev/null; then
  truncate -s 512M "$ROOT/usb-fat.img" && mkfs.exfat -L USBFAT "$ROOT/usb-fat.img" >/dev/null
  LOOP=$(losetup -f --show "$ROOT/usb-fat.img") && mount.exfat-fuse "$LOOP" "$FATMNT" && FATKIND=exfat
fi
echo "usb-fat backing: $FATKIND"

step "1. catalog with a layout column; usb-fat is bare, usb-blue browsable"
run fo new-catalog "$L" laptop
run fo new-project "$L" notes
run fo new-project "$L" photos
run fo new-project "$L" passwords --private
run fo add-location "$L" laptop client 'not largerthan=5MB'
run fo add-location "$L" server backup standard browsable
run fo add-location "$L" usb-blue backup standard
run fo add-location "$L" usb-fat backup standard bare
run fo add-location "$L" newbox client standard
run fo place "$L" notes laptop,server,usb-blue,usb-fat
run fo place "$L" notes --add newbox
run fo place "$L" photos laptop,server,usb-blue,usb-fat
run fo place "$L" passwords laptop,usb-fat
echo "# Notes" >"$L/notes/todo.md"
for i in 1 2 3; do head -c 8M /dev/urandom >"$L/photos/img$i.jpg"; done
mkdir -p "$L/passwords/web"; head -c 600 /dev/urandom >"$L/passwords/web/bank.gpg"; echo FAKEKEYID >"$L/passwords/.gpg-id"
run fo save "$L" "initial content"
run fo apply "$L"
cat "$L/.fo/locations.tsv"

step "2. usb-fat joins as a BARE location on exFAT; usb-blue as browsable"
run fo join "$F" usb-fat "$L" laptop --drive
run fo apply "$F"
run fo join "$B" usb-blue "$L" laptop --drive
run fo apply "$B"
run fo projects "$F"
echo "usb-fat top level: $(ls -A "$FATMNT" | tr '\n' ' ')"
echo "usb-fat projects:  $(ls "$FATMNT/projects" | tr '\n' ' ')"
echo "usb-fat catalog is bare: $(git -C "$F" rev-parse --is-bare-repository)  photos bare: $(git -C "$FATMNT/projects/photos.git" rev-parse --is-bare-repository)"
echo "usb-fat annex.crippledfilesystem: $(git -C "$FATMNT/projects/photos.git" config annex.crippledfilesystem || echo unset)"

step "3. each file stored once on the bare exFAT drive"
echo "photos annexed content on laptop originally: 24.0 MiB (3 x 8 MiB)"
echo "usb-fat photos annex objects: $(bytes "$FATMNT/projects/photos.git/annex/objects")"
echo "usb-fat whole photos repo:    $(bytes "$FATMNT/projects/photos.git")"
echo "usb-fat whole drive:          $(bytes "$FATMNT")   files: $(find "$FATMNT" -type f | wc -l)"
[ "$FATKIND" = exfat ] && echo "used on fs: $(df -BK --output=used "$FATMNT" | tail -1 | tr -d ' ')"
echo "usb-blue (browsable, ext4-like) photos: objects $(bytes "$B/photos/.git/annex/objects"), worktree entries are symlinks: $(find "$B/photos" -maxdepth 1 -type l | wc -l)"

step "4. laptop and server attach both drives; server joins from the BARE drive"
run fo attach-drive "$L" "$FATMNT"
run fo attach-drive "$L" "$ROOT/usb-blue"
run fo join "$S" server "$F" usb-fat
run fo apply "$S" --from usb-fat
echo "server photos remotes: $(git -C "$S/photos" remote | tr '\n' ' ')"
echo "server photos content from bare drive: $(git -C "$S/photos" annex find --in here | wc -l) of 3"
cmp "$S/photos/img1.jpg" "$L/photos/img1.jpg" && echo "img1 identical"
run fo attach "$S" laptop "$L"
run fo attach-drive "$S" "$ROOT/usb-blue"

step "5. edit on laptop -> bare drive -> server (pull from bare)"
echo "- from laptop" >>"$L/notes/todo.md"; run fo save-project "$L" notes "notes: from laptop"
run fo push "$L" usb-fat
echo "bare drive notes HEAD: $(git -C "$FATMNT/projects/notes.git" log --oneline -1 HEAD)"
run fo pull "$S" usb-fat
echo "server notes: $(tail -1 "$S/notes/todo.md")"

step "6. edit on server -> browsable usb-blue -> laptop; and server -> bare"
echo "- from server" >>"$S/notes/todo.md"; head -c 8M /dev/urandom >"$S/photos/img4.jpg"
run fo save "$S" "server: note + img4"
run fo push "$S" usb-blue
run fo push "$S" usb-fat
run fo pull "$L" usb-blue
echo "laptop notes: $(tail -1 "$L/notes/todo.md")"
echo "img4 copies: $(git -C "$L/photos" annex whereis img4.jpg | head -1)"
git -C "$L/photos" annex whereis img4.jpg | tail -n +2 | head -4
echo "bare drive: catalog main $(git -C "$F" rev-parse --short HEAD) == server catalog $(git -C "$S" rev-parse --short HEAD)"

step "7. diverged catalog pushed to a bare drive is refused (no worktree to merge in)"
echo "s" >>"$S/notes/todo.md"; run fo save "$S" "server repin"; run fo push "$S" usb-fat
echo "a" >>"$L/photos/README.txt"; run fo save "$L" "laptop repin"
run fo push "$L" usb-fat; echo "rc=$?  -> fix: fo sync (pull from usb-fat first, merge, push)"
run fo sync "$L" usb-fat; echo "rc=$?"

step "8. a browsable newbox joins from the bare drive and installs notes"
run fo join "$ROOT/newbox/catalog" newbox "$F" usb-fat
run fo apply "$ROOT/newbox/catalog" --from usb-fat
echo "newbox notes: $(git -C "$ROOT/newbox/catalog/notes" status -sb | head -1)"
run fo pull "$ROOT/newbox/catalog" usb-fat
echo "newbox notes after pull: $(git -C "$ROOT/newbox/catalog/notes" status -sb | head -1)"

step "9. report counts the bare copy"
for peer in server usb-blue usb-fat; do run fo fetch "$L" $peer; done
run fo apply "$L"   # laptop drops big photos it doesn't want
echo "laptop holds $(git -C "$L/photos" annex find --in here | wc -l) of 4 photos"
run fo report "$L"
echo "-- report run ON the bare drive itself:"
run fo report "$F"

step "10. server is lost: copies still counted on bare + browsable drives"
run fo lost "$L" server
run fo report "$L"
git -C "$L/photos" annex whereis img1.jpg

step "11. guard: fetch/pull/push refuse to run on a bare location"
run fo pull "$F" laptop; echo "rc=$?"

step "done"
if [ "$FATKIND" = exfat ]; then fusermount -u "$FATMNT" 2>/dev/null || umount "$FATMNT"; losetup -d "$LOOP" 2>/dev/null; fi
