#!/usr/bin/env bash
# Profile repositories straight from GitHub, GitLab or Bitbucket with LH2's codebase profiler, and write
# the report-card zip. Uses the read-only token in ~/.lh2-profiler/secrets/tokens (see token.sh).
#
#   profile.sh github  --org ORG [--org ORG2] [--repo owner/name ...] [--all-accessible]
#   profile.sh gitlab  --group GROUP [--repo group/project ...] [--all-accessible]
#   profile.sh bitbucket --workspace WS [--repo ws/name ...]
#   options: --out DIR (default ~/LH2-report-card)  --workers N (default 4)
#   profile.sh retry [RUN|ZIP] [--all]   re-measure failed repositories into the same run and zip
#                                        (default: timeouts, network, rate limits; --all: every failure)
#   profile.sh resume [RUN|ZIP]          carry on an interrupted run (laptop asleep, terminal closed)
#
# With --org/--group/--workspace plus --repo, only those repositories are profiled. The profiler clones
# each one into its run folder, measures it, deletes the clone, and zips the measurements.
# Exit code 0 = all measured, 2 = some failed.
set -euo pipefail

HOME_DIR="${LH2_PROFILER_HOME:-$HOME/.lh2-profiler}"
SRC="$HOME_DIR/codebase-profiler"
PY="$HOME_DIR/venv/bin/python"
TOKENS="$HOME_DIR/secrets/tokens"
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="$HOME/LH2-report-card"
WORKERS=4
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

MODE="${1:-}"; shift || true
case "$MODE" in github|gitlab|bitbucket|retry|resume) ;; -h|--help|"") sed -n '2,16p' "$0"; exit 0 ;; *) die "First say the host (github, gitlab, bitbucket), or retry / resume" ;; esac
[[ -f "$HOME_DIR/ready" ]] || die "Run setup first: bash $HERE/setup.sh"
# Always the latest profiler, like the Docker download. Quick when nothing changed.
bash "$HERE/setup.sh" | grep -E '^(Profiler|ERROR|Could not|Installing|Loading|WARNING)' || die "Setup failed. Run: bash $HERE/setup.sh"

# Same limits the Docker route sets in docker-compose.yml, so big repositories get the same time and detail.
export EXTRACT_GIT_LOG_TIMEOUT="${EXTRACT_GIT_LOG_TIMEOUT:-3600}"
export EXTRACT_COMMIT_DETAIL_LIMIT="${EXTRACT_COMMIT_DETAIL_LIMIT:-5000}"
export DUPLICATE_THRESHOLD_PCT="${DUPLICATE_THRESHOLD_PCT:-25}"

ARGS=()
token_args() {   # $1 = github | gitlab | bitbucket
  [[ -f "$TOKENS" ]] && grep -qE "^$1=.+" "$TOKENS" || die "No $1 token saved yet. Run: bash $HERE/token.sh open"
  ARGS+=(--tokens-file "$TOKENS")
  case "$1" in
    github) ARGS+=(--github-token-name github) ;;
    gitlab) ARGS+=(--gitlab-token-name gitlab) ;;
    bitbucket) ARGS+=(--bitbucket-token-name bitbucket)
               grep -qE '^bitbucket_email=.+' "$TOKENS" && ARGS+=(--bitbucket-email-name bitbucket_email) || ARGS+=(--bitbucket-email-name "") ;;
  esac
}

if [[ "$MODE" == retry || "$MODE" == resume ]]; then
  # retry [RUN | ZIP] [--all]: re-measure the failed repositories of a run, into the same run folder and zip.
  #   Without --all only timeouts, network and rate-limit failures; with --all every failed repository.
  # resume [RUN | ZIP]: carry on a run that was interrupted (laptop asleep, terminal closed).
  # With no RUN, the newest run in ~/LH2-report-card.
  RUN=""; ALL=0
  while [[ $# -gt 0 ]]; do case "$1" in --all) ALL=1; shift ;; --out) OUT="$2"; shift 2 ;; *) RUN="$1"; shift ;; esac; done
  [[ -n "$RUN" ]] || RUN="$(ls -dt "$OUT"/raw-extract-*/ 2>/dev/null | head -1)"
  RUN="${RUN%/}"; RUN="${RUN%.zip}"
  if [[ -d "$RUN" && ! -f "$RUN/repos.json" ]]; then RUN="$(ls -dt "$RUN"/raw-extract-*/ 2>/dev/null | head -1)"; RUN="${RUN%/}"; fi   # an output folder: its newest run
  [[ -f "$RUN/repos.json" ]] || die "No run folder found${RUN:+ at $RUN}"
  OUT="$(dirname "$RUN")"
  plat="$("$PY" -c 'import json,sys; print(sorted({t.get("platform","") for t in json.load(open(sys.argv[1]))})[0])' "$RUN/repos.json")"
  case "$plat" in github|gitlab|bitbucket) token_args "$plat" ;; esac
  ARGS+=(--resume "$RUN")
  [[ "$MODE" == retry ]] && ARGS+=(--retry-failed)
  [[ "$MODE" == retry && $ALL -eq 1 ]] && ARGS+=(--retry-all-failed)
  targets=1
else
  HOST="$MODE"; token_args "$HOST"; targets=0
fi

free_gb="$(df -Pk "$HOME" | awk 'NR==2{print int($4/1048576)}')"
if (( free_gb < 20 )); then
  echo "WARNING: only ${free_gb} GB free. Each repository is cloned in full while it is measured; very large ones need more space."
fi
while [[ "$MODE" != retry && "$MODE" != resume && $# -gt 0 ]]; do
  case "$1" in
    --org) [[ $HOST == github ]] || die "--org is for GitHub"; ARGS+=(--github-org "$2"); targets=1; shift 2 ;;
    --group) [[ $HOST == gitlab ]] || die "--group is for GitLab"; ARGS+=(--gitlab-group "$2"); targets=1; shift 2 ;;
    --workspace) [[ $HOST == bitbucket ]] || die "--workspace is for Bitbucket"; ARGS+=(--bitbucket-workspace "$2"); targets=1; shift 2 ;;
    --repo) ARGS+=("--$HOST-repo" "$2"); targets=1; shift 2 ;;
    --all-accessible) [[ $HOST != bitbucket ]] || die "Bitbucket needs --workspace"; ARGS+=("--$HOST-accessible"); targets=1; shift ;;
    --out) OUT="$2"; shift 2 ;;
    --workers) WORKERS="$2"; shift 2 ;;
    *) die "Unknown option: $1" ;;
  esac
done
[[ $targets -eq 1 ]] || die "Say what to profile: --org / --group / --workspace, --repo, or --all-accessible"

mkdir -p "$OUT"
LOG="$(mktemp -t lh2-profiler.XXXXXX)"
if [[ "$MODE" == retry ]]; then echo "Measuring the failed repositories of $(basename "$RUN") again."
elif [[ "$MODE" == resume ]]; then echo "Carrying on $(basename "$RUN")."
else echo "Profiling from $HOST. Large organisations can take a long time; progress shows one line per repository."; fi
set +e
( cd "$SRC" && PATH="$HOME_DIR/bin:$PATH" PYTHONUNBUFFERED=1 "$PY" extract_org_raw_data.py \
    "${ARGS[@]}" --output-dir "$OUT" --workers "$WORKERS" ) > "$LOG" 2>&1 &
PID=$!
seen=0
progress() { local n; n=$(wc -l < "$LOG" | tr -d ' ')
  if (( n > seen )); then sed -n "$((seen+1)),${n}p" "$LOG" | grep -E " (OK|FAIL) |Extracting [0-9]+ repos" \
    | sed -E 's/^.* (OK|FAIL) ([^:]+):?.*$/\1 \2/; s/^.*Extracting ([0-9]+) repos.*$/Found \1 repositories/'; seen=$n; fi; }
while kill -0 $PID 2>/dev/null; do sleep 3; progress; done
wait $PID; RC=$?
progress
set -e

ZIP="$(grep -E 'Zip=' "$LOG" | tail -1 | sed -E 's/.*Zip=//' || true)"
if [[ -z "$ZIP" || ! -f "$ZIP" ]]; then
  grep -v -i -E 'token|authorization' "$LOG" | tail -20 >&2
  rm -f "$LOG"
  die "The profiler did not finish (exit $RC). The lines above say why."
fi
mv "$LOG" "${ZIP%.zip}.console.log"
"$PY" "$HERE/check_zip.py" "$ZIP"
exit $RC
