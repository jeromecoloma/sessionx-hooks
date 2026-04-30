#!/usr/bin/env bash
# sessionx pre_remove hook: tear down a Laravel + Herd worktree.
#
# Required env (provided by sessionx):
#   SX_WORKTREE_PATH   absolute path to the worktree being deleted
#   SX_PROJECT_ROOT    absolute path of the main project dir
#   SX_HANDLE          worktree handle
#
# Optional env:
#   SX_LARAVEL_DIR     subdir inside the worktree containing artisan
#   SX_DROP_DB         default 1 (set to 0 to keep the per-worktree DB)
#
# Secrets (sourced from ~/.sessionx/secrets.env if present):
#   SX_DB_ADMIN_USER       default root
#   SX_DB_ADMIN_PASSWORD   default empty

# Best-effort teardown — never block worktree removal. No -e.
set -uo pipefail

# shellcheck disable=SC1090
[[ -f "$HOME/.sessionx/secrets.env" ]] && source "$HOME/.sessionx/secrets.env"

SX_TAG="sessionx/laravel-herd"
# shellcheck disable=SC1091
source "$(cd "$(dirname "$0")/../.." && pwd)/lib/env.sh"

trap 'warn "teardown encountered an error on line $LINENO — continuing"' ERR

: "${SX_WORKTREE_PATH:?missing}"
: "${SX_PROJECT_ROOT:?missing}"
: "${SX_HANDLE:?missing}"

DROP_DB="${SX_DROP_DB:-1}"

# Safety: only operate if worktree path lives under the project root.
# (Generalises workmux's hardcoded `<project>/.worktrees/` since sessionx allows
#  a configurable `worktree_dir`.)
case "$SX_WORKTREE_PATH" in
    "$SX_PROJECT_ROOT"/*) ;;
    *)
        warn "refusing teardown: $SX_WORKTREE_PATH not under $SX_PROJECT_ROOT — skipping"
        exit 0
        ;;
esac

detect_laravel_dir() {
    local root="$1"
    if [[ -n "${SX_LARAVEL_DIR:-}" ]]; then echo "$SX_LARAVEL_DIR"; return; fi
    if [[ -f "$root/artisan" ]]; then echo "."; return; fi
    for sub in www app src; do
        [[ -f "$root/$sub/artisan" ]] && { echo "$sub"; return; }
    done
    echo ""
}

LARAVEL_SUBDIR="$(detect_laravel_dir "$SX_WORKTREE_PATH")"
if [[ -z "$LARAVEL_SUBDIR" ]]; then
    info "no Laravel app dir detected — nothing to tear down"
    exit 0
fi
WT_APP="$SX_WORKTREE_PATH/$LARAVEL_SUBDIR"

if [[ ! -f "$WT_APP/.env" ]]; then
    info "no .env in worktree — minimal teardown"
    exit 0
fi

APP_URL="$(get_env APP_URL "$WT_APP/.env")"
DB_CONNECTION="$(get_env DB_CONNECTION "$WT_APP/.env")"
DB_DATABASE="$(get_env DB_DATABASE "$WT_APP/.env")"
DB_HOST="$(get_env DB_HOST "$WT_APP/.env")"
DB_PORT="$(get_env DB_PORT "$WT_APP/.env")"
DB_USERNAME="$(get_env DB_USERNAME "$WT_APP/.env")"
DB_PASSWORD="$(get_env DB_PASSWORD "$WT_APP/.env")"
VITE_PORT="$(get_env VITE_PORT "$WT_APP/.env")"

# derive herd link name from APP_URL host (drop scheme + .test suffix)
HOST="${APP_URL#http://}"; HOST="${HOST#https://}"; HOST="${HOST%%/*}"
HERD_LINK="${HOST%.test}"

# --- herd unlink -------------------------------------------------------------
if command -v herd >/dev/null && [[ -n "$HERD_LINK" ]]; then
    if ( cd "$WT_APP" && herd unlink "$HERD_LINK" 2>/dev/null ); then
        ok "herd unlink → $HERD_LINK"
    else
        info "herd unlink $HERD_LINK skipped"
    fi
fi

# --- kill stray vite ---------------------------------------------------------
if [[ -n "$VITE_PORT" ]] && command -v lsof >/dev/null; then
    pids="$(lsof -tiTCP:"$VITE_PORT" -sTCP:LISTEN 2>/dev/null || true)"
    if [[ -n "$pids" ]]; then
        kill $pids 2>/dev/null || true
        ok "killed vite on port $VITE_PORT"
    fi
fi

# --- drop database -----------------------------------------------------------
# Safety: refuse to drop a DB that doesn't carry the worktree handle suffix —
# protects against accidentally dropping the main DB if .env was misconfigured.
HANDLE_SUFFIX="$(printf '%s' "$SX_HANDLE" | tr '-' '_')"
if [[ "$DROP_DB" != "1" ]]; then
    info "SX_DROP_DB=0 — keeping db $DB_DATABASE"
elif [[ -z "$DB_DATABASE" ]]; then
    :
elif [[ "$DB_DATABASE" != *"$HANDLE_SUFFIX"* && "$DB_DATABASE" != *"$SX_HANDLE"* ]]; then
    warn "REFUSING to drop $DB_DATABASE (no handle suffix '$HANDLE_SUFFIX' in name)"
else
    case "$DB_CONNECTION" in
        mysql|mariadb)
            if command -v mysql >/dev/null; then
                ADMIN_USER="${SX_DB_ADMIN_USER:-root}"
                ADMIN_PASS="${SX_DB_ADMIN_PASSWORD-}"
                MYSQL_ARGS=(-h "${DB_HOST:-127.0.0.1}" -P "${DB_PORT:-3306}" -u "$ADMIN_USER")
                [[ -n "$ADMIN_PASS" ]] && MYSQL_ARGS+=(-p"$ADMIN_PASS")
                mysql "${MYSQL_ARGS[@]}" -e "DROP DATABASE IF EXISTS \`$DB_DATABASE\`;" \
                    && ok "dropped mysql db $DB_DATABASE" \
                    || warn "failed to drop $DB_DATABASE"
            fi
            ;;
        pgsql|postgres|postgresql)
            if command -v dropdb >/dev/null; then
                PGPASSWORD="${DB_PASSWORD:-}" dropdb --if-exists \
                    -h "${DB_HOST:-127.0.0.1}" -p "${DB_PORT:-5432}" -U "${DB_USERNAME:-postgres}" "$DB_DATABASE" \
                    && ok "dropped pgsql db $DB_DATABASE"
            fi
            ;;
        sqlite)
            [[ -f "$DB_DATABASE" ]] && rm -f "$DB_DATABASE" && ok "removed sqlite $DB_DATABASE"
            ;;
    esac
fi

section "Teardown complete"
ok "$SX_HANDLE"
exit 0
