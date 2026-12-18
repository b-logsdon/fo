#!/usr/bin/env bash
# demo.sh - end-to-end exercise of the `fo` prototype in throwaway directories.
#
#   ./demo.sh [DEMO_ROOT]          (default /tmp/fo-demo; it is wiped first)
#
# Locations: laptop (client), server (backup), usb-blue (backup, normal fs),
# usb-fat (backup, real exFAT image via loop+FUSE if run as root, otherwise
# a plain directory forced into adjusted/unlocked mode).
# It refuses to run on a DEMO_ROOT that isn't under /tmp.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
export PATH="$HERE/../bin:$PATH"
ROOT=${1:-/tmp/fo-demo}
case $ROOT in /tmp/*) ;; *) echo "refusing: DEMO_ROOT must be under /tmp"; exit 1;; esac
export GIT_AUTHOR_NAME=Demo GIT_AUTHOR_EMAIL=demo@example.invalid
export GIT_COMMITTER_NAME=Demo GIT_COMMITTER_EMAIL=demo@example.invalid

step() { printf '\n========== %s ==========\n' "$*"; }
# show the command and only the interesting part of DataLad's output
run()  { printf '$ %s\n' "$*"; "$@" 2>&1 | grep -vE '^\[INFO\]|^action summary:|^  [a-z_.]+ \(|^[a-z_.]+\((ok|notneeded)\)|^Hints: |^[0-9]: Updates were rejected|^hint: ' ; return "${PIPESTATUS[0]}"; }
ncommits() { git -C "$1" rev-list --count HEAD; }

# ---------------------------------------------------------------- setup
FATMNT=$ROOT/usb-fat-mnt
if mountpoint -q "$FATMNT" 2>/dev/null; then fusermount -u "$FATMNT" || umount "$FATMNT"; fi
rm -rf "$ROOT"; mkdir -p "$ROOT"/{laptop,server,usb-blue} "$FATMNT"
L=$ROOT/laptop/catalog S=$ROOT/server/catalog B=$ROOT/usb-blue/catalog F=$FATMNT/catalog

step "0. exFAT stand-in for a flash drive"
FATKIND=dir
if [ "$(id -u)" = 0 ] && command -v mkfs.exfat >/dev/null && command -v mount.exfat-fuse >/dev/null; then
  truncate -s 512M "$ROOT/usb-fat.img" && mkfs.exfat -L USBFAT "$ROOT/usb-fat.img" >/dev/null
  LOOP=$(losetup -f --show "$ROOT/usb-fat.img") && mount.exfat-fuse "$LOOP" "$FATMNT" && FATKIND=exfat
fi
echo "usb-fat backing: $FATKIND"; mount | grep -F "$FATMNT" || true

step "1. catalog + 4 projects on the laptop"
run fo new-catalog "$L" laptop
run fo new-project "$L" notes
run fo new-project "$L" photos
run fo new-project "$L" thesis
run fo new-project "$L" passwords --private
run fo add-location "$L" laptop client 'not largerthan=5MB'
run fo add-location "$L" server backup standard
run fo add-location "$L" usb-blue backup standard
run fo add-location "$L" usb-fat backup standard
run fo place "$L" notes laptop,server,usb-blue,usb-fat
run fo place "$L" photos laptop,server,usb-blue,usb-fat
run fo place "$L" thesis laptop,server,usb-fat
run fo place "$L" passwords laptop,usb-blue
echo "-- input checks (each must fail):"
run fo add-location "$L" usb-blue backup standard; echo "rc=$?"
run fo add-location "$L" usb-red backups standard; echo "rc=$?"
run fo add-location "$L" usb-red backup 'bogus=3'; echo "rc=$?"
run fo place "$L" music laptop; echo "rc=$?"
run fo place "$L" notes laptop,usb-red; echo "rc=$?"
run fo place "$L" passwords --remove laptop,usb-blue; echo "rc=$?"
echo "# Notes" >"$L/notes/todo.md"
for i in 1 2 3; do head -c 8M /dev/urandom >"$L/photos/img$i.jpg"; done; echo "trip" >"$L/photos/README.txt"
echo '\documentclass{article}' >"$L/thesis/main.tex"; head -c 300K /dev/urandom >"$L/thesis/figure.pdf"
mkdir -p "$L/passwords/web"; for s in example-bank mail.example; do head -c 600 /dev/urandom >"$L/passwords/web/$s.gpg"; done
echo FAKEKEYID >"$L/passwords/.gpg-id"
run fo save "$L" "initial content"
run fo apply "$L"
echo "-- annexed vs git (passwords must be all-git):"
for p in notes photos thesis passwords; do echo "$p: annexed=$(git -C "$L/$p" annex find --include='*' | wc -l) git=$(git -C "$L/$p" ls-files | wc -l)"; done
cat "$L/.fo/locations.tsv" "$L/.fo/placement.tsv"

step "2. other locations join and install only their placement"
run fo join "$S" server "$L" laptop
run fo join "$B" usb-blue "$L" laptop --drive
run fo join "$F" usb-fat "$L" laptop --drive
for c in "$S" "$B" "$F"; do run fo apply "$c"; done
run fo attach "$L" server "$S"
run fo attach-drive "$L" "$ROOT/usb-blue"
run fo attach-drive "$L" "$FATMNT"
run fo attach "$S" usb-fat "$F"
for c in "$S" "$B" "$F"; do echo "$(git -C "$c" config fo.location): $(cd "$c" && for p in notes photos thesis passwords; do [ -e $p/.git ] && printf '%s ' $p; done)"; done
echo ".location-id files:"; cat "$ROOT/usb-blue/.location-id" "$FATMNT/.location-id"
echo "usb-fat branch: $(git -C "$F" branch --show-current)  crippledfs=$(git -C "$F" config annex.crippledfilesystem)"
run fo locations "$L"
run fo projects "$B"
for peer in server usb-blue usb-fat; do run fo fetch "$L" $peer; done
step "2b. laptop now drops big photos (client wants not largerthan=5MB; 3 other copies exist)"
run fo apply "$L"
echo "photos content on laptop: $(git -C "$L/photos" annex find --in here | wc -l) of 3"
run fo report "$L"

base_cat=$(ncommits "$L"); base_proj=0; for p in notes photos thesis passwords; do base_proj=$((base_proj + $(ncommits "$L/$p"))); done
step "3. eager pinning: edit on laptop, propagate everywhere (datalad save -r each time)"
c0=$(ncommits "$L")
for i in 1 2 3; do echo "- item $i" >>"$L/notes/todo.md"; run fo save "$L" "notes: item $i"; done
echo "3 project commits -> $(( $(ncommits "$L") - c0 )) catalog commits on the laptop"
run fo sync "$L" usb-blue; run fo sync "$L" usb-fat
run fo pull "$S" laptop
echo "server notes:"; cat "$S/notes/todo.md"; echo "server catalog status:"; git -C "$S" status --short

step "4. concurrent edits to DIFFERENT projects at two locations"
echo '\section{Intro}' >>"$S/thesis/main.tex"; run fo save "$S" "thesis: intro (server)"
echo "- eggs" >>"$L/notes/todo.md";           run fo save "$L" "notes: eggs (laptop)"
run fo push "$S" usb-fat
echo "-- laptop push to usb-fat is rejected (catalog diverged):"
run fo push "$L" usb-fat; echo "rc=$?"
echo "-- laptop sync = ff-pull projects + merge catalog, then push:"
run fo sync "$L" usb-fat; echo "rc=$?"
git -C "$L" log --oneline --graph -5

step "5. same project edited in sequence at two places, catalogs not synced in between"
run fo pull "$S" usb-fat   # server gets laptop's eggs
echo "- bread" >>"$S/notes/todo.md"; run fo save "$S" "notes: bread (server)"
echo "x" >>"$L/photos/README.txt";   run fo save "$L" "photos: readme (laptop)"
run fo sync "$S" usb-fat; run fo sync "$L" usb-fat
echo "laptop catalog pins notes at: $(git -C "$L" ls-tree HEAD notes | awk "{print substr(\$3,1,8)}")  notes HEAD: $(git -C "$L/notes" rev-parse --short=8 HEAD)"
echo "(git fast-forwarded the gitlink in the catalog merge; no conflict)"
git -C "$L" log --oneline --graph -6

step "6. a project that really diverged: ff-only refuses, nothing is merged"
echo "laptop line" >>"$L/notes/list.txt"; run fo save-project "$L" notes "notes: list (laptop)"
echo "server line" >>"$S/notes/list.txt"; run fo save-project "$S" notes "notes: list (server)"
run fo push "$S" usb-fat
run fo pull "$L" usb-fat; echo "rc=$?"
echo "-- resolve by hand, then continue:"
git -C "$L/notes" merge -q --no-edit "usb-fat/$(git -C "$L/notes" symbolic-ref --short HEAD)" 2>&1 | tail -2
git -C "$L/notes" checkout --theirs list.txt 2>/dev/null; printf 'laptop line\nserver line\n' >>"$L/notes/list.txt"
git -C "$L/notes" add list.txt; git -C "$L/notes" -c core.editor=true commit -q --no-edit
run fo save "$L" "notes: merged"; run fo sync "$L" usb-fat; run fo pull "$S" usb-fat

step "7. churn tally for steps 3-6 (eager pinning)"
proj=0; for p in notes photos thesis passwords; do proj=$((proj + $(ncommits "$L/$p"))); done
echo "project commits made by the user: $((proj - base_proj))"
echo "catalog commits that came with them: $(( $(ncommits "$L") - base_cat )) (of which $(git -C "$L" rev-list --merges --count HEAD) merges)"

step "8. lazy pinning: commit projects only, never re-pin the catalog"
c0=$(ncommits "$L")
for i in 1 2 3; do echo "- lazy $i" >>"$L/notes/todo.md"; run fo save-project "$L" notes "notes: lazy $i"; done
run fo push "$L" usb-fat
run fo pull "$S" usb-fat
echo "catalog commits added: $(( $(ncommits "$L") - c0 ));  server notes HEAD == laptop notes HEAD: $( [ "$(git -C "$S/notes" rev-parse HEAD)" = "$(git -C "$L/notes" rev-parse HEAD)" ] && echo yes || echo no)"
echo "but 'datalad status' in the catalog now shows the stale pin:"; git -C "$L" status --short
echo "-- a brand-new location installs from the stale pin, then one ff-pull brings it current:"
run fo join "$ROOT/new/catalog" newbox "$L" laptop
run fo add-location "$ROOT/new/catalog" newbox client standard
run fo place "$ROOT/new/catalog" notes --add newbox
run fo apply "$ROOT/new/catalog"
echo "after install: $(git -C "$ROOT/new/catalog/notes" status -sb | head -1)"
run fo pull "$ROOT/new/catalog" laptop
echo "after pull:    $(git -C "$ROOT/new/catalog/notes" status -sb | head -1)"
rm -rf "$ROOT/new"

step "9. drive mount hook: fetch only, worktrees untouched"
echo "- after-mount" >>"$L/notes/todo.md"; run fo save "$L" "notes: before mount"
run fo push "$L" usb-blue
before=$(git -C "$S/notes" rev-parse HEAD)
run fo attach "$S" usb-blue "$B"
run fo mount-hook "$S" "$ROOT/usb-blue"
echo "server notes HEAD unchanged by hook: $( [ "$before" = "$(git -C "$S/notes" rev-parse HEAD)" ] && echo yes || echo NO)"
echo "server notes: $(git -C "$S/notes" status -sb | head -1)"

step "10. redundancy report from the laptop"
for peer in server usb-blue usb-fat; do run fo fetch "$L" $peer; done
run fo report "$L"

step "11. usb-blue is lost"
rm -rf "$ROOT/usb-blue"
run fo lost "$L" usb-blue
run fo report "$L"
echo "-- photos content after the loss (numcopies=2 still met by server + usb-fat):"
(cd "$L/photos" && git annex whereis img1.jpg)
echo "-- the dead mark travels with the git-annex branch: server sees it after a fetch"
run fo push "$L" server 2>/dev/null; run fo report "$S"

step "12. exFAT costs"
if [ "$FATKIND" = exfat ]; then
  echo "files on usb-fat: $(find "$F" -type f | wc -l)"
  echo "photos worktree bytes: $(find "$F/photos" -maxdepth 1 -type f -printf '%s\n' | awk '{s+=$1}END{print s}')"
  echo "photos annex objects:  $(find "$F/photos/.git/annex/objects" -type f -printf '%s\n' | awk '{s+=$1}END{print s}')"
  echo "apparent total: $(find "$F" -type f -printf '%s\n' | awk '{s+=$1}END{printf "%.1f MiB", s/1048576}')   used on fs: $(df -BK --output=used "$FATMNT" | tail -1)"
  echo "symlinks: $(find "$F" -type l | wc -l)"
fi

step "done"
if [ "$FATKIND" = exfat ]; then fusermount -u "$FATMNT" 2>/dev/null || umount "$FATMNT"; losetup -d "$LOOP" 2>/dev/null; fi
