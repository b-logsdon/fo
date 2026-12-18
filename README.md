# fo: decentralized file organization with DataLad

`fo` keeps files organized across computers, servers and flash drives with no central server. No location has to hold everything.

- Each **project** is its own DataLad dataset (a git repo with git-annex) with its own history. Small text files go in git (`text2git`); large files go in the annex.
- A **`catalog`** superdataset registers every project as a subdataset. Every location keeps a clone of it, so it is replicated metadata, not a hub.
- Each **location** (machine or drive) installs only the projects placed there. Its sibling name is the same in every dataset (for example `usb-blue`).
- **Placement** uses git-annex preferred content (groups such as `backup`) and `numcopies` (default 2), driven by config files inside the catalog.

Status: prototype. It has only been run in throwaway directories under `/tmp`.

## Install

You need bash, git, python3, git-annex 10.20261208 or newer, and DataLad 1.8 or newer.

Most current systems (Debian, Ubuntu, Fedora, Homebrew Python) refuse a plain `pip install` with an "externally managed environment" error (PEP 668). Install both tools as separate command-line apps instead, with either pipx or uv:

```sh
# pipx (apt install pipx, brew install pipx, ...)
pipx install 'datalad>=1.8'
pipx install 'git-annex>=10.20261208'
pipx ensurepath          # once, if ~/.local/bin isn't on PATH yet

# or uv
uv tool install 'datalad>=1.8'
uv tool install 'git-annex>=10.20261208'
uv tool update-shell     # once, if needed
```

Both put `datalad`, `git-annex` and `git-annex-shell` in `~/.local/bin`, and `git annex` finds the binary there. DataLad calls git-annex through `PATH`, so the two don't need to share an environment. To upgrade later, run `pipx upgrade-all` or `uv tool upgrade --all`.

Fallback without pipx or uv, using a dedicated virtual environment:

```sh
python3 -m venv ~/.local/share/fo-venv
~/.local/share/fo-venv/bin/pip install 'datalad>=1.8' 'git-annex>=10.20261208'
export PATH="$HOME/.local/share/fo-venv/bin:$PATH"   # add to your shell profile
```

Check the install with `git annex version` and `datalad --version`. Set `git config --global user.name` and `user.email` if you haven't, because DataLad warns without them.

Install git-annex from the PyPI wheel or the upstream standalone build. Distribution packages are often far behind (Ubuntu 24.04 ships 10.20240129). Recent git-annex versions require `git annex verifyremote` for special remotes, so keep every location on the same recent version.

Then put `bin/fo` on your `PATH`.

## Layout

```
bin/fo              the tool (one bash script)
tests/demo.sh       end-to-end scenario: 4 locations, 4 projects
tests/demo-bare.sh  per-drive layout test: a bare exFAT drive next to a browsable one
tests/logs/         output of the last runs, for reference
```

## Catalog config

Config lives in the catalog itself, so every location agrees on it:

| File | Contents |
|---|---|
| `.fo/locations.tsv` | `name <TAB> annex-group <TAB> wanted-expression <TAB> layout`, where layout is `browsable` (default) or `bare` |
| `.fo/placement.tsv` | `project <TAB> comma-separated location names` |
| `.fo/settings` | `key=value`, currently `numcopies=2` |

The only per-clone state is `fo.location` in the catalog's `.git/config`.

On disk, a location rooted at `R` looks like this:

- **browsable:** `R/catalog/` and `R/catalog/<project>/`, DataLad datasets with working trees.
- **bare:** `R/catalog.git/` and `R/projects/<project>.git/`, git and annex objects only. Drives also get a `.location-id` file at `R`.

## Usage

Every command takes the local catalog path first (or `$FO_CATALOG`).

| Command | What it does |
|---|---|
| `fo new-catalog <path> <location>` | Create a catalog and name this location |
| `fo new-project <cat> <project> [--private]` | Create a project subdataset. `--private` keeps everything in git (`annex.largefiles=nothing`), which `pass` needs |
| `fo join <path> <location> <source-url> <source-name> [--drive]` | Clone the catalog to a new location. A path ending in `/catalog.git` makes a bare location |
| `fo apply <cat> [--from <peer>] [--remove]` | Install the projects placed here and set group, wanted and numcopies. `--remove` uninstalls unplaced ones through `datalad drop --what all` |
| `fo attach <cat> <peer> <peer-catalog-path>` | Add a sibling, only in datasets the peer holds |
| `fo attach-drive <cat> <mountpoint>` | Same, with the name read from `.location-id` |
| `fo fetch <cat> <peer>` | Fetch only; never touches a working tree |
| `fo pull <cat> <peer>` | Projects fast-forward only; the catalog merges |
| `fo push <cat> <peer>` | Push git history and the annexed data the peer wants |
| `fo sync <cat> <peer>` | Pull, then push |
| `fo mount-hook <cat> <mountpoint>` | What a drive-mount trigger may run: attach, fetch, and list what is new or diverged |
| `fo add-location <cat> <name> <group> <wanted> [bare\|browsable]` | Register a location in `.fo/locations.tsv`. Refuses a duplicate or malformed name, a group that isn't a git-annex standard group, a wanted expression git-annex can't parse, and an unknown layout. Default layout is `browsable` |
| `fo place <cat> <project> <loc1,loc2,...>` | Set where a project lives in `.fo/placement.tsv`. `--add` or `--remove` before the list edits the current placement instead. Refuses unregistered projects, unknown locations and an empty placement; warns below numcopies |
| `fo save <cat> <message>` | `datalad save -r`, which re-pins every project in the catalog |
| `fo save-project <cat> <project> <message>` | Commit one project without touching the catalog |
| `fo projects <cat>` | List every project: where it is placed, whether it is installed here, and whether it is private (`?` when not installed here). Registered but unplaced projects show `(not placed)` |
| `fo locations <cat>` | List every location: group, wanted expression, layout and the projects placed there. `(here)` marks this location |
| `fo report <cat>` | Per project: HEAD, catalog pin, last commit date, and which locations have it. Flags fewer than numcopies copies |
| `fo lost <cat> <location>` | `git annex dead` in every dataset and remove the sibling |

`add-location` and `place` commit only their `.fo/` file in the catalog (never `save -r`), so project pins stay as they are. They change nothing on disk: sync the catalog to the affected locations and run `fo apply` there. Run them on a browsable location.

Adding a location, for example a new drive mounted at `/media/usb-red`:

```sh
fo add-location ~/catalog usb-red backup standard bare
fo place ~/catalog notes --add usb-red
fo join /media/usb-red/catalog.git usb-red ~/catalog laptop --drive
fo apply /media/usb-red/catalog.git
fo attach-drive ~/catalog /media/usb-red
```

Only `apply --remove` deletes data, and it keeps DataLad's availability checks. `fetch`, `pull` and `push` refuse to run on a bare location; run them from a browsable peer.

## Running the tests

```sh
tests/demo.sh [/tmp/fo-demo]          # about 2.5 minutes
tests/demo-bare.sh [/tmp/fo-bare-demo]
```

Both scripts refuse any root outside `/tmp` and wipe the root first. Run as root with `exfatprogs` and `exfat-fuse` installed, they put `usb-fat` on a real 512 MB exFAT image. Otherwise they use a plain directory forced into adjusted mode. They print the scenario rather than assert, so compare the output with `tests/logs/`.

## Design decisions

### Lazy catalog pinning (decided 2026-12-18)

Committing the catalog after every project change ("eager" pinning) made 10 catalog commits, 2 of them merges, for 10 project commits, and the second location to push was rejected until it pulled. So:

- Everyday edits use `fo save-project`, which makes no catalog commit. Re-pin with `fo save` whenever you like, ideally right after syncing.
- The catalog merges for real; projects stay fast-forward only. Catalog merges were always automatic, because git fast-forwards a gitlink to the newer commit as long as the project history is linear, which the fast-forward rule guarantees.
- Costs: `datalad status` in the catalog shows `M <project>` until the next re-pin; `datalad push -r` from the catalog skips unpinned changes (`fo push` doesn't); a new location first installs the old pin, and one `fo pull` brings it up to date.

### Per-drive layout: bare or browsable (decided 2026-12-18)

On exFAT/FAT, git-annex switches to adjusted unlocked mode on its own and everything works, but annexed files are stored twice (exFAT has no hard links, so `annex.thin` can't help). So each location picks a layout in `.fo/locations.tsv`:

- **bare** for FAT/exFAT backup drives where browsing isn't needed. Content is stored once (24 MiB of photos took 24 MiB, against 48 MiB browsable). Peers can sync with it, install from it (`fo apply --from <drive>`) and count it toward numcopies.
- **browsable** where you want to open files on the drive, ideally on ext4, btrfs or APFS.

Limits of bare: it is passive (synced from a peer), can't merge (when two locations re-pin separately, run `fo sync` from a browsable peer first), can't use `--auto` (a `backup` location with `standard` wanted takes everything on `apply`), and `apply --remove` won't delete a bare project.

### Private repos: pass's own encryption (decided 2026-12-18)

Private projects such as the password store are normal subdatasets. Their names and edit times may be visible; their contents must not be. The password repo relies on pass's own GPG encryption over plain siblings, with no gcrypt. Entry names (site names) and history stay visible, which is accepted.

Options considered:

| Option | Protects | Tradeoffs |
|---|---|---|
| gcrypt special remote | History, file names and content; only size and push times leak | Tested working. Needs the GPG key everywhere, the target repo must exist before `initremote`, each new clone must run `git annex verifyremote <r> --safe N`, and the copy isn't browsable |
| Encrypted annex special remote | Annexed content only | Protects nothing for pass, which keeps everything in git |
| The tool's own encryption (chosen) | Entry contents | Simplest. Names and history visible. Can add gcrypt later for untrusted drives |

The scripts must never auto-run `verifyremote`; it is a security check.

### Other rules

- Sibling names are location names, never `origin`. `datalad clone` names its source `origin` in every dataset, so `fo join` and `fo apply` rename it.
- Sibling URLs differ per machine and live only in local git config. `fo attach` adds a sibling only where the peer holds that dataset.
- Pushing to a non-bare peer needs `receive.denyCurrentBranch=updateInstead`, which also works on adjusted-mode clones. A dirty working tree on the receiving side is refused.
- Anything run automatically on mount only fetches (`fo mount-hook`).
- The branch name is read from each dataset (`main`, `master`, or the branch behind an adjusted branch), so it works whatever `init.defaultBranch` is.
- `fo report` only knows what this location has fetched; a location shows `?` until it is fetched from.
