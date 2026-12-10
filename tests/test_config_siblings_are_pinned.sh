#!/usr/bin/env bash
# Every sibling checkout a `config.nims` puts on Nim's search path is declared
# in repro.nim's `pinned:` block, pinned in repro.lock and listed in
# .github/sibling-repos.
#
# CI lays the siblings out beside the checkout from repro.lock, and the clone
# step refuses a sibling the lock does not pin. A `--path` to a sibling that is
# missing from the lock therefore builds on a developer's workspace, where the
# checkout happens to be there, and fails on every checkout laid out from the
# lock. `site/design/config.nims` put isonim-render-serve, nim-acp,
# nim-agent-harbor and nim-agents on the path without declaring them, so every
# step of `just -f site/Justfile test-design` stopped at
#
#   isonim/src/isonim/editor/preview_canvas.nim(42, 8) Error: cannot open file: isonim_render_serve
#
# The search path is read from Nim itself (`nim dump`), once for each directory
# that holds a config.nims, so the check sees exactly what a compile there
# sees: every parent config.nims applied, `..` resolved. A path that leaves
# this checkout names the sibling by its first component beside it.
#
# The three declarations must also agree with each other: the lock records
# only what repro.nim declares, and CI clones what .github/sibling-repos names
# at the revision the lock pins.
#
# Needs `nim` (the dev shell); reads files only.
#
#   bash tests/test_config_siblings_are_pinned.sh
set -euo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
PARENT="$(dirname "$REPO")"
failures=0
fail() { echo "FAIL: $*" >&2; failures=$((failures + 1)); }

# The name of this repository's own entry in the lock; a config.nims may name
# this checkout by that name from the parent directory (site/config.nims does).
self="$(sed -n 's/^ *{ name = "\([^"]*\)", self = "true".*/\1/p' "$REPO/repro.lock")"
[ -n "$self" ] || { echo "FAIL: repro.lock has no self entry" >&2; exit 1; }

# --- siblings on the search path, per config.nims directory ---------------
declare -A on_path=()  # sibling -> the config.nims directories that reach it
while IFS= read -r cfg; do
  dir="$(dirname "$cfg")"
  dump="$(cd "$REPO" && nim --hints:off dump --dump.format:json "$dir/_sibling_probe.nim")" \
    || { fail "nim dump failed for $dir"; continue; }
  while IFS= read -r p; do
    case "$p" in
      "$REPO" | "$REPO"/*) continue ;;  # inside this checkout
      "$PARENT"/*) ;;                   # a sibling of it
      *) continue ;;                    # the Nim stdlib, the Nix store, ...
    esac
    name="${p#"$PARENT"/}"
    name="${name%%/*}"
    [ "$name" = "$self" ] && continue
    on_path[$name]="${on_path[$name]:-}${on_path[$name]:+, }$dir"
  done < <(printf '%s' "$dump" | python3 -c '
import json, sys
for p in json.load(sys.stdin)["lib_paths"]:
    print(p)
')
done < <(cd "$REPO" && git ls-files -- 'config.nims' '*/config.nims')

[ "${#on_path[@]}" -gt 0 ] || fail "no sibling found on any search path; the probe is broken"

# --- the three declarations -------------------------------------------------
# repro.nim: the quoted names inside the `pinned:` block.
mapfile -t pinned < <(awk '
  /^ *pinned:/ { inblock = 1; next }
  inblock && /^ *"[^"]+" *$/ { gsub(/[ "]/, ""); print; next }
  inblock && /^ *(#.*)?$/ { next }
  inblock { inblock = 0 }
' "$REPO/repro.nim" | sort)
# repro.lock: every dependency entry other than the self entry, with a revision.
mapfile -t locked < <(grep -v 'self = "true"' "$REPO/repro.lock" \
  | sed -n 's/^ *{ name = "\([^"]*\)", coord_kind = "vcs", url = "[^"]*", revision = "[0-9a-f]\{40\}".*/\1/p' | sort)
# repro.lock: the self entry's `depends` list.
mapfile -t self_depends < <(sed -n 's/.*self = "true".* depends = "\([^"]*\)".*/\1/p' "$REPO/repro.lock" \
  | tr ',' '\n' | sed '/^$/d' | sort)
# .github/sibling-repos: one name per line (`name` or `name=ref`), # comments.
mapfile -t cloned < <(sed -e 's/#.*//' -e 's/=.*//' -e 's/[[:space:]]//g' "$REPO/.github/sibling-repos" \
  | sed '/^$/d' | sort)

has() { local x="$1"; shift; local e; for e in "$@"; do [ "$e" = "$x" ] && return 0; done; return 1; }

for name in $(printf '%s\n' "${!on_path[@]}" | sort); do
  where="${on_path[$name]}"
  has "$name" "${pinned[@]}" || fail "$name is on the search path ($where) but not in repro.nim's pinned: block"
  has "$name" "${locked[@]}" || fail "$name is on the search path ($where) but repro.lock does not pin it"
  has "$name" "${self_depends[@]}" || fail "$name is on the search path ($where) but not in the depends of repro.lock's $self entry"
  has "$name" "${cloned[@]}" || fail "$name is on the search path ($where) but .github/sibling-repos does not list it"
done

[ "${pinned[*]}" = "${locked[*]}" ] \
  || fail "repro.nim pins [${pinned[*]}] but repro.lock pins [${locked[*]}]"
[ "${pinned[*]}" = "${self_depends[*]}" ] \
  || fail "repro.nim pins [${pinned[*]}] but repro.lock's $self entry depends on [${self_depends[*]}]"
[ "${pinned[*]}" = "${cloned[*]}" ] \
  || fail "repro.nim pins [${pinned[*]}] but .github/sibling-repos lists [${cloned[*]}]"

if [ "$failures" -gt 0 ]; then
  echo "$failures failure(s)" >&2
  exit 1
fi
echo "ok: ${#on_path[@]} siblings on the search path, each declared, pinned and cloned: $(printf '%s\n' "${!on_path[@]}" | sort | tr '\n' ' ')"
