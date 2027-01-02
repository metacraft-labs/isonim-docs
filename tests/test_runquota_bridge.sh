#!/usr/bin/env bash
#
# test_runquota_bridge.sh — the recipes that still call the compiler directly
# take a RunQuota lease through `{{rq}}`, and two sessions running them at once
# stay inside one shared budget.
#
# WHY IT EXISTS. `just build` and `just test` run through the Reprobuild graph,
# which leases every action itself. The other recipes, among them `ci-docs`
# (`docs-test-c`, `docs-test-js`, `docs-smoke`) that CI runs directly, and the
# recipes of site/Justfile, put `{{rq}}` (`runquota.just`) in front of each
# heavy command. Without it every checkout, agent session or CI job on a host
# assumes it owns every core. A recipe that loses its prefix still passes, so
# this is the only thing that notices.
#
# WHAT IS REAL.
#   * the real `just` runs the REAL `Justfile`, `site/Justfile` and
#     `runquota.just` of this repository, copied into two staged checkouts;
#   * a REAL `runquotad` on a private socket in a scratch directory, with a
#     one-slot budget, and the REAL `runquota run` bridge, found by the real
#     probe in `runquota.just`;
#   * how many leased commands each recipe must start is read from the real
#     Justfiles (`just --dry-run` with the bridge spelled out), so a suite
#     added to a recipe needs no edit here;
#   * peak concurrency is MEASURED by sampling /proc every 30 ms for the whole
#     contended run (counting live stub processes), not read from a log.
#
# WHAT IS MOCKED, AND WHY. `nim` and `node` are STUB executables placed first
# on PATH; the real recipes compile and run some 130 suites, and running them
# twice over to measure scheduling would measure the compiler. The property
# under test is which commands the Justfiles hand to the bridge and that the
# bridge bounds them, so each stub stands in for "a process that holds one slot
# for a moment", and logs its argv and the RUNQUOTA_RUN_WIDTH it was started
# with. A stub never forks (a forked child would be a second process in the
# sampler), which is why it waits with a timed `read` on a FIFO instead of
# `sleep`. Three more stand-ins keep the recipes inside the staged checkouts:
# `nix` runs only what follows `--command` (the content-tools shell is not
# entered), the sibling `../isonim/Justfile` that `tailwind-bootstrap` calls
# has an empty `build-tailwind` (it is isonim's recipe, not this one's), and
# the `build/isonim-docs` binary `docs-cli` runs after compiling it is a stub
# that exits 0.
#
# THE FALSIFYING MUTATION is built in: `--mutate-drop-bridge` strips `{{rq}} `
# from the staged Justfiles. The run must then FAIL (no command gets a width,
# and the two contended sessions run at once, over the budget);
# `--mutate-drop-bridge` exits 0 only when it did fail.
#
# Run: bash tests/test_runquota_bridge.sh [--require] [--mutate-drop-bridge]
#
# Exit codes:
#   0  every check passed (with --mutate-drop-bridge: the mutated run failed,
#      as it must)
#   1  a check failed (with --mutate-drop-bridge: the mutated run PASSED,
#      which means the test cannot tell a bridged Justfile from an unbridged one)
#   3  not run: no `just`, no `runquota` with the `run` verb, no `runquotad`
#      beside it, or no /proc (with --require this is exit 1); the reason is
#      printed

set -uo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
require=0
mutate=0
for arg in "$@"; do
  case "${arg}" in
  --require) require=1 ;;
  --mutate-drop-bridge) mutate=1 ;;
  *)
    echo "unknown argument: ${arg}" >&2
    exit 2
    ;;
  esac
done

not_run() {
  echo "NOT RUN: $*" >&2
  if [ "${require}" -eq 1 ]; then exit 1; fi
  exit 3
}

budget_slots=1
# One recipe at a time the stubs only need to start; two sessions at once
# need them to overlap long enough for the sampler to see it.
quick_seconds=0.05
contended_seconds=0.3
# A hung daemon or a lost grant must fail the test, not hang it.
deadline_seconds=600

[ -d /proc/self ] || not_run "no /proc: the sampler reads /proc/<pid>/cmdline (Linux only)"
command -v just >/dev/null 2>&1 || not_run "no just on PATH"
rq_cli="$(command -v runquota 2>/dev/null || true)"
[ -n "${RUNQUOTA_BIN_DIR:-}" ] && rq_cli="${RUNQUOTA_BIN_DIR}/runquota"
[ -n "${rq_cli}" ] && [ -x "${rq_cli}" ] || not_run "no runquota on PATH (or in RUNQUOTA_BIN_DIR)"
rq_dir="$(dirname "${rq_cli}")"
rqd="${rq_dir}/runquotad"
[ -x "${rqd}" ] || not_run "no runquotad beside ${rq_cli}"
# A runquota that predates `run` prints its usage and exits 0 for it.
if ! "${rq_cli}" run --adapter list 2>/dev/null | grep -q '^adapters'; then
  not_run "${rq_cli} has no \`run\` verb"
fi

checks=0
failures=0
ok() {
  checks=$((checks + 1))
  printf '  [OK]     %s\n' "$*"
}
bad() {
  checks=$((checks + 1))
  failures=$((failures + 1))
  printf '  [FAILED] %s\n' "$*"
}

# A short parent: a Unix socket path is limited to about 100 bytes.
work="$(mktemp -d /tmp/idrq.XXXXXX)"
daemon_pid=""
sampler_pid=""
# shellcheck disable=SC2329 # invoked by the EXIT trap
cleanup() {
  if [ -n "${sampler_pid}" ]; then kill "${sampler_pid}" 2>/dev/null || true; fi
  # Only the daemon this script started: by its recorded PID, and only while
  # that PID is alive and its command line still names this run's directory.
  if [ -n "${daemon_pid}" ] && kill -0 "${daemon_pid}" 2>/dev/null &&
    ps -ww -o command= -p "${daemon_pid}" 2>/dev/null | grep -qF -- "${work}"; then
    kill "${daemon_pid}" 2>/dev/null || true
    wait "${daemon_pid}" 2>/dev/null || true
  fi
  rm -rf "${work:?}"
}
trap cleanup EXIT

# --- the stub toolchain ------------------------------------------------------
stubs="${work}/stubs"
mkdir -p "${stubs}"
mkfifo "${work}/hold"
log="${work}/stub.log"
: >"${log}"
cat >"${stubs}/nim" <<'STUB'
#!/usr/bin/env bash
# Stub tool: holds one slot for IDRQ_STUB_SECONDS and logs how it was started.
# No fork, so exactly one process per invocation is visible to the sampler.
case "${1:-}" in --version) echo "stub"; exit 0 ;; esac
printf 'start %s %s %s width=%s argv=%s\n' "${EPOCHREALTIME}" "${IDRQ_SESSION:-}" \
  "${BASH_SOURCE[0]##*/}" "${RUNQUOTA_RUN_WIDTH:--}" "$*" >>"${IDRQ_LOG}"
read -r -t "${IDRQ_STUB_SECONDS}" -u 9 9<>"${IDRQ_HOLD}"
printf 'end %s %s\n' "${EPOCHREALTIME}" "${IDRQ_SESSION:-}" >>"${IDRQ_LOG}"
exit 0
STUB
cp "${stubs}/nim" "${stubs}/node"
# `nix develop <shell> --command CMD...`: run CMD... in this environment.
cat >"${stubs}/nix" <<'STUB'
#!/usr/bin/env bash
while [ "$#" -gt 0 ] && [ "$1" != "--command" ]; do shift; done
[ "$#" -gt 0 ] || { echo "nix stub: no --command" >&2; exit 2; }
shift
exec "$@"
STUB
printf '#!/usr/bin/env bash\nexit 0\n' >"${stubs}/exit0"
chmod +x "${stubs}"/*

# --- staged checkouts of this repository's Justfiles -------------------------
# Each session is a workspace of its own: `<dir>/isonim-docs` with the
# Justfiles, and `<dir>/isonim` with the stand-in `build-tailwind`.
stage() {
  local dir="$1"
  mkdir -p "${dir}/isonim-docs/site" "${dir}/isonim-docs/build" "${dir}/isonim"
  cp "${repo_root}/Justfile" "${repo_root}/runquota.just" "${dir}/isonim-docs/"
  cp "${repo_root}/site/Justfile" "${dir}/isonim-docs/site/"
  printf 'build-tailwind:\n    @true\n' >"${dir}/isonim/Justfile"
  cp "${stubs}/exit0" "${dir}/isonim-docs/build/isonim-docs"
  if [ "${mutate}" -eq 1 ]; then
    # The falsifying mutation: no bridge in any recipe.
    sed -i 's/{{rq}} //g' "${dir}/isonim-docs/Justfile" "${dir}/isonim-docs/site/Justfile"
  fi
}
stage "${work}/co-a"
stage "${work}/co-b"
# The unmutated Justfiles, to count the commands each recipe must lease.
stage_ref="${work}/ref"
mkdir -p "${stage_ref}/site"
cp "${repo_root}/Justfile" "${repo_root}/runquota.just" "${stage_ref}/"
cp "${repo_root}/site/Justfile" "${stage_ref}/site/"

# --- a private daemon with a small budget ------------------------------------
sock="${work}/d.sock"
export RUNQUOTA_SOCKET="${sock}"
export RUNQUOTA_ENDPOINT_SCOPE=private
# A lease this test itself runs under (a wrapper that leases the whole run, or
# CI) exports its width and stats key; a stand-in that inherited them would
# count as leased with the bridge removed, so they go too.
unset RUNQUOTA_USER_ENDPOINT_DIR RUNQUOTA_ENDPOINT_GROUP RUNQUOTA_ENDPOINT_OWNER_UID \
  RUNQUOTA_EXIT_WITH_PARENT RUNQUOTA_EXIT_WITH_PARENT_PID LISTEN_PID LISTEN_FDS \
  LISTEN_FDNAMES RUNQUOTA_PARENT_LEASE RUNQUOTA_RUN_WIDTH RUNQUOTA_RUN_STATS_KEY RQ
"${rqd}" --socket "${sock}" --host-config "${work}/host.toml" \
  --host-identity-file "${work}/host-id" --estimate-db "${work}/est.sqlite" \
  --no-write-stats --ambient-sample-interval-millis 0 \
  --memory-pressure-source unavailable --cpu-milli $((budget_slots * 1000)) \
  >"${work}/daemon.log" 2>&1 &
daemon_pid=$!
up=0
for _ in $(seq 1 100); do
  if "${rq_cli}" status >/dev/null 2>&1; then
    up=1
    break
  fi
  sleep 0.1
done
if [ "${up}" -ne 1 ]; then
  echo "the private daemon did not answer on ${sock}:" >&2
  cat "${work}/daemon.log" >&2
  exit 1
fi

echo "=== the bridged recipes on a ${budget_slots}-slot budget ==="
echo "    runquota: ${rq_cli}  ($("${rq_cli}" --version 2>&1 | head -1))"
[ "${mutate}" -eq 1 ] && echo "    MUTATION: {{rq}} removed from the staged Justfiles"
echo

# A case is a root recipe (`docs-smoke`) or a site/Justfile one (`site:test`).
# just_args CASE -> the `just` arguments that run it from the checkout root.
just_args() {
  case "$1" in
  site:*) printf '%s\n' --justfile site/Justfile --working-directory site "${1#site:}" ;;
  *) printf '%s\n' "$1" ;;
  esac
}

# run_recipe SESSION SECONDS CASE -> exit status of `just CASE`
run_recipe() {
  local session="$1" seconds="$2" args
  mapfile -t args < <(just_args "$3")
  (
    cd "${work}/co-${session}/isonim-docs" || exit 99
    export IDRQ_LOG="${log}" IDRQ_STUB_SECONDS="${seconds}" IDRQ_HOLD="${work}/hold"
    export IDRQ_SESSION="isonim-docs-${session}"
    export PATH="${stubs}:${rq_dir}:${PATH}"
    timeout "${deadline_seconds}" just "${args[@]}" >>"${work}/out-${session}.txt" 2>&1
  )
}

# leased_count CASE -> how many `{{rq}}` commands `just CASE` runs in the real
# Justfiles: its dry run (dependencies included) with the bridge spelled out.
leased_count() {
  local args
  mapfile -t args < <(just_args "$1")
  (
    cd "${stage_ref}" || exit 99
    RQ='runquota run --' just --dry-run "${args[@]}" 2>&1 | grep -o 'runquota run --' | wc -l
  )
}

# --- 1. each bridged recipe, one at a time: every heavy command has a lease ---
# The three recipes CI runs directly (`ci-docs`), the other root recipes that
# compile, and site/Justfile's.
cases=(docs-test-c docs-test-js docs-smoke docs-build docs-dev docs-cli
  test-content-tools site:test site:build site:serve-docs site:design-build site:design-server-build)
for recipe in "${cases[@]}"; do
  want="$(leased_count "${recipe}")"
  before="$(grep -c '^start ' "${log}" || true)"
  run_recipe a "${quick_seconds}" "${recipe}"
  rc=$?
  runs="$(grep '^start ' "${log}" | tail -n +"$((before + 1))")"
  n="$(printf '%s' "${runs}" | grep -c '^start ' || true)"
  unleased="$(printf '%s' "${runs}" | grep -vc ' width=[1-9]' || true)"
  if [ "${rc}" -ne 0 ]; then
    bad "just ${recipe}: exited ${rc}; last lines:"
    tail -n 6 "${work}/out-a.txt" | sed 's/^/             /'
  elif [ "${want}" -lt 1 ] || [ "${n}" -ne "${want}" ]; then
    bad "just ${recipe}: started ${n} heavy commands, the Justfile leases ${want}"
  elif [ "${unleased}" -ne 0 ]; then
    bad "just ${recipe}: ${unleased} of ${n} heavy commands ran with no lease (no RUNQUOTA_RUN_WIDTH): the recipe is not routed through {{rq}}"
  else
    ok "just ${recipe}: all ${n} heavy commands ran under a lease"
  fi
done

# One awk pass over the log, not `grep ... | grep -q`: under `pipefail` the
# `-q` reader exits at its first match, the writer then dies of SIGPIPE on a
# log this size, and the pipeline reports failure even though the flag is there.
#
# RunQuota's nim adapter sets `--parallelBuild` to the granted width for
# compile commands (`nim c|cpp|js|compile`, not `nim check` or `nim r`). So
# every such call must have run under a lease and carry exactly that width: one
# `--parallelBuild` anywhere in the log would not show that the rest got it.
pb="$(awk '
  /^start / && match($0, / nim width=[^ ]* argv=/) {
    w = substr($0, RSTART + 11, RLENGTH - 17)
    a = substr($0, RSTART + RLENGTH)
    if (a !~ /^(c|cpp|js|compile) /) next
    n++
    if (w !~ /^[0-9]+$/) { bad++; next }
    if (match(a, /--parallelBuild:[0-9]+/) && substr(a, RSTART + 16, RLENGTH - 16) == w) good++
    else bad++
  }
  END { printf "%d %d %d", n, good, bad }' "${log}")"
read -r pb_n pb_good pb_bad <<<"${pb}"
if [ "${pb_n}" -gt 0 ] && [ "${pb_bad}" -eq 0 ]; then
  ok "the nim adapter set --parallelBuild to the granted width on all ${pb_n} compiles"
else
  bad "--parallelBuild matched the granted width on ${pb_good} of ${pb_n} nim compiles"
fi

# --- 2. two sessions at once share the budget --------------------------------
peak_file="${work}/peak"
stop_file="${work}/stop"
echo 0 >"${peak_file}"
# The stub is recognised by its path in /proc/<pid>/cmdline; the bracket keeps
# the sampler's own grep from matching itself.
stub_pat="${stubs%?}[${stubs: -1}]/nim"
(
  peak=0
  while [ ! -e "${stop_file}" ]; do
    n="$(grep -l -a -E -- "${stub_pat}" /proc/[0-9]*/cmdline 2>/dev/null | wc -l)"
    if [ "${n}" -gt "${peak}" ]; then
      peak="${n}"
      echo "${peak}" >"${peak_file}"
    fi
    sleep 0.03
  done
) &
sampler_pid=$!
run_recipe a "${contended_seconds}" docs-smoke &
pa=$!
run_recipe b "${contended_seconds}" docs-smoke &
pb=$!
wait "${pa}"
rca=$?
wait "${pb}"
rcb=$?
: >"${stop_file}"
wait "${sampler_pid}" 2>/dev/null || true
sampler_pid=""
peak="$(cat "${peak_file}")"
if [ "${rca}" -eq 0 ] && [ "${rcb}" -eq 0 ]; then
  ok "two concurrent \`just docs-smoke\` sessions both exited 0"
else
  bad "concurrent sessions exited ${rca} and ${rcb}"
fi
if [ "${peak}" -ge 1 ] && [ "${peak}" -le "${budget_slots}" ]; then
  ok "sampled peak ${peak} <= budget ${budget_slots} across both sessions"
else
  bad "sampled peak ${peak} is outside 1..${budget_slots} (the budget)"
fi

echo
if [ "${failures}" -eq 0 ]; then
  echo "RESULT: OK (${checks} checks)"
  result=0
else
  echo "RESULT: FAILED (${failures} of ${checks} checks)"
  result=1
fi
if [ "${mutate}" -eq 1 ]; then
  if [ "${result}" -ne 0 ]; then
    echo "MUTATION KILLED: the unbridged Justfiles failed the test, as it must"
    exit 0
  fi
  echo "MUTATION SURVIVED: the unbridged Justfiles passed; this test cannot see the bridge"
  exit 1
fi
exit "${result}"
