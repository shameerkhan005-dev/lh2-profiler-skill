#!/usr/bin/env bash
# The vendor's read-only token, kept in ~/.lh2-profiler/secrets/tokens (chmod 600). Claude never sees it.
#
#   token.sh open [github|gitlab|bitbucket]   open the Git host's "new key" page (permissions already ticked where the
#                                 host allows it) and the tokens file in a text editor, for the user to paste into
#   token.sh check github|gitlab|bitbucket   say whether the token works and what it can reach (never prints the token)
#
# File format, one per line:   github=ghp_…   gitlab=glpat-…   bitbucket=ATATT…   bitbucket_email=you@company.com
set -euo pipefail
HOME_DIR="${LH2_PROFILER_HOME:-$HOME/.lh2-profiler}"
FILE="$HOME_DIR/secrets/tokens"
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

case "${1:-}" in
  open)
    mkdir -p "$HOME_DIR/secrets"; chmod 700 "$HOME_DIR/secrets"
    if [[ ! -f "$FILE" ]]; then
      cat > "$FILE" <<'EOF'
# Paste your read-only token after the = on the line for your Git host, then save and close this file.
# Leave the other lines as they are.
github=
gitlab=
bitbucket=
bitbucket_email=
EOF
    fi
    chmod 600 "$FILE"
    host="${2:-}"
    case "$host" in
      github) URL="https://${GITHUB_HOST:-github.com}/settings/tokens/new?scopes=repo,read:org&description=LH2%20profiler" ;;
      gitlab) URL="https://${GITLAB_HOST:-gitlab.com}/-/user_settings/personal_access_tokens?name=LH2%20profiler&scopes=read_api,read_repository" ;;
      bitbucket) URL="https://id.atlassian.com/manage-profile/security/api-tokens" ;;
      *) URL="" ;;
    esac
    opener() { if [[ "$(uname -s)" == Darwin ]]; then open "$@"; else xdg-open "$@" >/dev/null 2>&1 || true; fi; }
    [[ -n "$URL" ]] && opener "$URL"
    if [[ "$(uname -s)" == Darwin ]]; then open -e "$FILE"; else "${EDITOR:-nano}" "$FILE" </dev/tty >/dev/tty || true; fi
    if [[ -n "$URL" ]]; then echo "Opened the $host page for a new read-only key ($URL) and the key file $FILE."
    else echo "Opened $FILE."; fi
    echo "Paste the key after ${host:+$host=}${host:-the name of your Git host (github=, gitlab= or bitbucket=)} in the file, save and close it, then tell Claude it's done."
    ;;
  check)
    host="${2:-}"; [[ -f "$FILE" ]] || die "No tokens file yet. Run: token.sh open"
    val() { grep -E "^$1=" "$FILE" | tail -1 | cut -d= -f2- | tr -d '[:space:]'; }
    T="$(val "$host")"; [[ -n "$T" ]] || die "No $host token in $FILE yet."
    case "$host" in
      github)
        H="$(curl -sS -D - -o /tmp/lh2tok.$$ -H "Authorization: token $T" https://api.github.com/user || true)"
        code="$(printf '%s' "$H" | head -1 | awk '{print $2}')"
        [[ "$code" == 200 ]] || { rm -f /tmp/lh2tok.$$; die "GitHub rejected the token (HTTP $code). Make a new classic token with repo and read:org."; }
        login="$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["login"])' /tmp/lh2tok.$$)"; rm -f /tmp/lh2tok.$$
        scopes="$(printf '%s' "$H" | grep -i '^x-oauth-scopes:' | cut -d: -f2- | tr -d '\r' | xargs)"
        echo "GitHub token works for $login. Scopes: ${scopes:-none (fine-grained token)}"
        [[ "$scopes" == *repo* ]] || echo "WARNING: without the 'repo' scope only public repositories can be read."
        [[ "$scopes" == *read:org* || "$scopes" == *admin:org* ]] || echo "WARNING: without 'read:org' the organisation's repository list may be incomplete."
        ;;
      gitlab)
        code="$(curl -sS -o /dev/null -w '%{http_code}' -H "PRIVATE-TOKEN: $T" "https://${GITLAB_HOST:-gitlab.com}/api/v4/user")"
        [[ "$code" == 200 ]] && echo "GitLab token works." || die "GitLab rejected the token (HTTP $code). Make a classic token with read_api and read_repository."
        ;;
      bitbucket)
        E="$(val bitbucket_email)"
        if [[ -n "$E" ]]; then code="$(curl -sS -o /dev/null -w '%{http_code}' -u "$E:$T" https://api.bitbucket.org/2.0/user)"
        else code="$(curl -sS -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $T" https://api.bitbucket.org/2.0/repositories?role=member)"; fi
        [[ "$code" == 200 ]] && echo "Bitbucket token works." || die "Bitbucket rejected the token (HTTP $code). Check the token, its scopes and the email."
        ;;
      *) die "Say which host: github, gitlab or bitbucket" ;;
    esac
    ;;
  *) sed -n '2,8p' "$0"; exit 1 ;;
esac
