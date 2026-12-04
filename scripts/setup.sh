#!/usr/bin/env bash
# One-time setup for the lh2-profiler skill. Installs into ~/.lh2-profiler (or $LH2_PROFILER_HOME):
#   - LH2's codebase profiler, updated to the latest version on every run (the same code the Docker route downloads)
#   - its Python packages, in a private virtual environment
#   - scc 3.7.0 (the line counter the Docker image uses), checked against the release's checksums
#   - the tree-sitter grammars, loaded once now (the Docker image bakes them in the same way)
# Safe to run again: it only redoes what is missing. Ends with READY or an error that says what to do.
set -euo pipefail

PROFILER_REPO="https://github.com/lh2-tech/codebase-profiler.git"
PROFILER_REF="${LH2_PROFILER_REF:-main}"   # latest by default, like the Docker download; set LH2_PROFILER_REF to pin a commit
SCC_VERSION="3.7.0"
HOME_DIR="${LH2_PROFILER_HOME:-$HOME/.lh2-profiler}"
SRC="$HOME_DIR/codebase-profiler"
VENV="$HOME_DIR/venv"
BIN="$HOME_DIR/bin"

say() { printf '%s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

case "$(uname -s)" in
  Darwin) OS=Darwin ;;
  Linux) OS=Linux ;;
  *) die "This skill runs on macOS or Linux. On Windows, use WSL or the Docker route in the LH2 app." ;;
esac
case "$(uname -m)" in
  arm64|aarch64) ARCH=arm64 ;;
  x86_64|amd64) ARCH=x86_64 ;;
  *) die "Unsupported processor: $(uname -m)" ;;
esac

command -v git >/dev/null || die "git is not installed. macOS: run 'xcode-select --install'. Ubuntu: 'sudo apt install git'."

# Python 3.10+ (tree-sitter needs it)
PY=""
for c in "${PYTHON:-}" python3.13 python3.12 python3.11 python3.10 python3 "$HOME/.local/bin/python3.12"; do
  [[ -n "$c" ]] || continue
  command -v "$c" >/dev/null 2>&1 || [[ -x "$c" ]] || continue
  if "$c" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 10) else 1)' 2>/dev/null; then PY="$c"; break; fi
done
[[ -n "$PY" ]] || die "Python 3.10 or newer is needed. macOS: install it from python.org or run 'brew install python@3.12'. Ubuntu: 'sudo apt install python3.12 python3.12-venv'. Then run setup again."
say "Python: $("$PY" --version)"

mkdir -p "$HOME_DIR" "$BIN"

# 1. The profiler, pinned
if [[ ! -d "$SRC/.git" ]]; then
  say "Downloading the profiler..."
  git clone -q "$PROFILER_REPO" "$SRC" || die "Could not download the profiler from $PROFILER_REPO"
fi
git -C "$SRC" fetch -q origin || say "Could not check for a newer profiler (offline?); using the one already here."
if git -C "$SRC" rev-parse -q --verify "origin/$PROFILER_REF" >/dev/null; then WANT="origin/$PROFILER_REF"; else WANT="$PROFILER_REF"; fi
git -C "$SRC" checkout -q --detach "$WANT" || die "Could not check out profiler version $PROFILER_REF"
VER="$(git -C "$SRC" log -1 --format='%h, %cd' --date=short)"
if [[ "$(cat "$HOME_DIR/.ver" 2>/dev/null)" != "$VER" ]]; then rm -f "$HOME_DIR/.grammars"; echo "$VER" > "$HOME_DIR/.ver"; fi
say "Profiler: $VER"

# 2. Python packages
if [[ ! -x "$VENV/bin/python" ]] || [[ "$(cat "$HOME_DIR/.req" 2>/dev/null)" != "$(shasum -a 256 "$SRC/requirements.txt" | cut -d' ' -f1)" ]]; then
  say "Installing Python packages (a minute or two)..."
  rm -rf "$VENV"
  "$PY" -m venv "$VENV" || die "Could not create a virtual environment. On Ubuntu, install python3-venv."
  "$VENV/bin/python" -m pip install -q --upgrade pip
  "$VENV/bin/python" -m pip install -q -r "$SRC/requirements.txt" || { rm -rf "$VENV"; die "pip install failed. Check the internet connection and run setup again."; }
  shasum -a 256 "$SRC/requirements.txt" | cut -d' ' -f1 > "$HOME_DIR/.req"
fi

# 3. scc 3.7.0 (same version as the Docker image, so line counts match)
SCC="$BIN/scc"
if [[ -n "${LH2_SCC_BIN:-}" ]]; then cp "$LH2_SCC_BIN" "$SCC"; fi
if ! [[ -x "$SCC" ]] || [[ "$("$SCC" --version 2>/dev/null)" != "scc version $SCC_VERSION" ]]; then
  say "Downloading scc $SCC_VERSION..."
  TGZ="scc_${OS}_${ARCH}.tar.gz"
  URL="https://github.com/boyter/scc/releases/download/v${SCC_VERSION}"
  TMP="$(mktemp -d)"
  curl -fsSL --retry 3 -o "$TMP/$TGZ" "$URL/$TGZ" || die "Could not download scc from $URL/$TGZ"
  curl -fsSL --retry 3 -o "$TMP/checksums.txt" "$URL/checksums.txt" || die "Could not download scc checksums"
  WANT="$(grep " $TGZ\$" "$TMP/checksums.txt" | cut -d' ' -f1)"
  GOT="$(shasum -a 256 "$TMP/$TGZ" | cut -d' ' -f1)"
  [[ -n "$WANT" && "$WANT" == "$GOT" ]] || die "scc download did not match its checksum"
  tar -xzf "$TMP/$TGZ" -C "$BIN" scc
  rm -rf "$TMP"
fi
[[ "$("$SCC" --version)" == "scc version $SCC_VERSION" ]] || die "scc $SCC_VERSION is not working"
say "scc: $SCC_VERSION"

# 4. Grammars: load every one now. A grammar that fails to load at run time silently drops that
#    language from the code-structure columns, so setup fails instead.
if [[ ! -f "$HOME_DIR/.grammars" ]]; then
  say "Loading code grammars..."
  if ! (cd "$SRC" && "$VENV/bin/python" - <<'EOF'
import code_metrics as m, tree_sitter_language_pack as t
names = sorted(set(m.EXT_LANG.values()))
t.download(names)
for n in names:
    t.get_parser(n)
print("grammars:", len(names))
EOF
  ); then
    if [[ "${LH2_ALLOW_MISSING_GRAMMARS:-}" == "1" ]]; then
      say "WARNING: grammars could not be loaded. Code-structure columns will be incomplete (test mode)."
    else
      die "Could not download the code grammars from GitHub. Check the internet connection (or proxy) and run setup again."
    fi
  else
    touch "$HOME_DIR/.grammars"
  fi
fi

printf '%s\n' "profiler=$VER" "scc=$SCC_VERSION" "python=$("$VENV/bin/python" --version 2>&1)" > "$HOME_DIR/ready"
say "READY"
