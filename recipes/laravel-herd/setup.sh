#!/usr/bin/env bash
# sessionx post_create hook: provision a Laravel + Herd worktree.
#
# Required env (provided by sessionx):
#   SX_WORKTREE_PATH   absolute path to the new worktree
#   SX_BRANCH_NAME     full branch name (auto-derived from git if missing)
#   SX_PROJECT_ROOT    absolute path of the main project dir
#   SX_HANDLE          worktree handle (dir basename)
#
# Optional env (set per-project in .sessionx.yaml):
#   SX_LARAVEL_DIR     subdir inside the worktree containing artisan (default: auto-detect)
#   SX_VITE_PORT_MIN   default 5100
#   SX_VITE_PORT_MAX   default 5199
#   SX_RUN_MIGRATIONS  default 1 (set to 0 to skip)
#   SX_RUN_SEED        default 0
#
# Secrets (sourced from ~/.sessionx/secrets.env if present):
#   SX_DB_ADMIN_USER       default root
#   SX_DB_ADMIN_PASSWORD   default empty (Herd's bundled mysql has root w/ no pw)

set -euo pipefail

# shellcheck disable=SC1090
[[ -f "$HOME/.sessionx/secrets.env" ]] && source "$HOME/.sessionx/secrets.env"

SX_TAG="sessionx/laravel-herd"
# shellcheck disable=SC1091
source "$(cd "$(dirname "$0")/../.." && pwd)/lib/env.sh"

: "${SX_PROJECT_ROOT:?missing}"
: "${SX_HANDLE:?missing}"

# This recipe is fundamentally a *worktree* provisioner: it derives a
# per-branch hostname, DB name, and Vite port from the worktree's branch.
# Without SX_WORKTREE_PATH there is no worktree → bail with a clear message.
if [[ -z "${SX_WORKTREE_PATH:-}" ]]; then
    die "this recipe requires worktree mode. Enable it in .sessionx.yaml (worktree_dir: .worktrees) or remove the post_create hook."
fi

# SX_BRANCH_NAME may be missing in non-worktree calls — derive from git or fall back.
if [[ -z "${SX_BRANCH_NAME:-}" ]]; then
    SX_BRANCH_NAME="$(git -C "$SX_WORKTREE_PATH" branch --show-current 2>/dev/null || true)"
    [[ -z "$SX_BRANCH_NAME" ]] && SX_BRANCH_NAME="$SX_HANDLE"
fi

VITE_PORT_MIN="${SX_VITE_PORT_MIN:-5100}"
VITE_PORT_MAX="${SX_VITE_PORT_MAX:-5199}"
RUN_MIGRATIONS="${SX_RUN_MIGRATIONS:-1}"
RUN_SEED="${SX_RUN_SEED:-0}"

# --- locate Laravel app dir inside worktree + project root --------------------
detect_laravel_dir() {
    local root="$1"
    if [[ -n "${SX_LARAVEL_DIR:-}" ]]; then
        echo "$SX_LARAVEL_DIR"
        return
    fi
    if [[ -f "$root/artisan" ]]; then
        echo "."
        return
    fi
    for sub in www app src; do
        if [[ -f "$root/$sub/artisan" ]]; then
            echo "$sub"
            return
        fi
    done
    die "could not locate Laravel app dir (no artisan found) under $root"
}

LARAVEL_SUBDIR="$(detect_laravel_dir "$SX_WORKTREE_PATH")"
WT_APP="$SX_WORKTREE_PATH/$LARAVEL_SUBDIR"
MAIN_APP="$SX_PROJECT_ROOT/$LARAVEL_SUBDIR"
[[ -f "$WT_APP/artisan" ]] || die "no artisan at $WT_APP"
[[ -f "$MAIN_APP/.env" ]] || die "no .env at $MAIN_APP — cannot derive worktree env"

section "Provisioning $SX_HANDLE"

READY_MARKER="$WT_APP/.worktree-ready"
if [[ -f "$READY_MARKER" ]]; then
    info "already provisioned ($(cat "$READY_MARKER")) — skipping"
    exit 0
fi

# --- derive names from main .env ---------------------------------------------
MAIN_APP_URL="$(get_env APP_URL "$MAIN_APP/.env")"
MAIN_DB_DATABASE="$(get_env DB_DATABASE "$MAIN_APP/.env")"
DB_CONNECTION="$(get_env DB_CONNECTION "$MAIN_APP/.env")"
DB_HOST="$(get_env DB_HOST "$MAIN_APP/.env")"
DB_PORT="$(get_env DB_PORT "$MAIN_APP/.env")"
DB_USERNAME="$(get_env DB_USERNAME "$MAIN_APP/.env")"
DB_PASSWORD="$(get_env DB_PASSWORD "$MAIN_APP/.env")"

[[ -n "$MAIN_APP_URL" ]] || die "APP_URL not set in main .env"

# strip protocol + path → bare host
MAIN_HOST="${MAIN_APP_URL#http://}"
MAIN_HOST="${MAIN_HOST#https://}"
MAIN_HOST="${MAIN_HOST%%/*}"
SCHEME="${MAIN_APP_URL%%://*}"

BRANCH_SLUG="$(slugify "$SX_BRANCH_NAME")"
[[ -n "$BRANCH_SLUG" ]] || die "could not derive slug from branch $SX_BRANCH_NAME"

# Herd link name: <branch>.<main-host-without-.test>
MAIN_HOST_NOTEST="${MAIN_HOST%.test}"
HERD_LINK="${BRANCH_SLUG}.${MAIN_HOST_NOTEST}"
NEW_HOST="${HERD_LINK}.test"
NEW_APP_URL="${SCHEME}://${NEW_HOST}"

# DB name: <main-db>_<branch_with_underscores>
DB_SUFFIX="$(printf '%s' "$BRANCH_SLUG" | tr '-' '_')"
NEW_DB="${MAIN_DB_DATABASE}_${DB_SUFFIX}"

info "branch  $SX_BRANCH_NAME  →  $BRANCH_SLUG"
info "url     $NEW_APP_URL"
info "db      $NEW_DB  (driver=$DB_CONNECTION)"

# --- pick a free Vite port ---------------------------------------------------
# Bash 3 (macOS default) lacks `declare -A`, so we use a space-padded string
# and substring matching to track ports already claimed by sibling worktrees.
pick_vite_port() {
    local p used taken=" "
    if [[ -d "$SX_PROJECT_ROOT/.worktrees" ]]; then
        while IFS= read -r envfile; do
            used="$(get_env VITE_PORT "$envfile")"
            [[ -n "$used" ]] && taken="$taken$used "
        done < <(find "$SX_PROJECT_ROOT/.worktrees" -maxdepth 4 -name .env 2>/dev/null)
    fi
    for ((p=VITE_PORT_MIN; p<=VITE_PORT_MAX; p++)); do
        [[ "$taken" == *" $p "* ]] && continue
        if ! lsof -iTCP:"$p" -sTCP:LISTEN >/dev/null 2>&1; then
            echo "$p"
            return
        fi
    done
    die "no free Vite port in $VITE_PORT_MIN-$VITE_PORT_MAX"
}
VITE_PORT="$(pick_vite_port)"
info "vite    port $VITE_PORT"

section "Worktree env"

if [[ ! -f "$WT_APP/.env" ]]; then
    cp "$MAIN_APP/.env" "$WT_APP/.env"
    ok "copied .env from main"
fi

# --- rewrite worktree .env ---------------------------------------------------
set_env APP_URL "$NEW_APP_URL" "$WT_APP/.env"
set_env APP_HOSTNAME "$NEW_HOST" "$WT_APP/.env"
set_env DB_DATABASE "$NEW_DB" "$WT_APP/.env"
set_env VITE_PORT "$VITE_PORT" "$WT_APP/.env"
set_env SESSION_DOMAIN "$NEW_HOST" "$WT_APP/.env"
set_env SESSION_SECURE_COOKIE "$([[ "$SCHEME" == "https" ]] && echo true || echo false)" "$WT_APP/.env"
ok "rewrote .env (APP_URL, DB_DATABASE, VITE_PORT, SESSION_*)"

# append to SANCTUM_STATEFUL_DOMAINS if present
if grep -qE '^SANCTUM_STATEFUL_DOMAINS=' "$WT_APP/.env"; then
    cur="$(get_env SANCTUM_STATEFUL_DOMAINS "$WT_APP/.env")"
    if [[ ",$cur," != *",$NEW_HOST,"* ]]; then
        set_env SANCTUM_STATEFUL_DOMAINS "${cur:+$cur,}$NEW_HOST" "$WT_APP/.env"
    fi
fi

section "Dependencies"

cow_copy() {
    local src="$1" dst="$2" base
    base="$(basename "$src")"
    [[ -d "$src" ]] || { info "skip CoW: $base missing in main"; return; }
    [[ -e "$dst" ]] && { info "skip CoW: $base already in worktree"; return; }
    if [[ "$(uname)" == "Darwin" ]]; then
        cp -cR "$src" "$dst" 2>/dev/null || cp -R "$src" "$dst"
    else
        cp --reflink=auto -R "$src" "$dst"
    fi
    ok "CoW copied $base"
}
cow_copy "$MAIN_APP/vendor" "$WT_APP/vendor"
cow_copy "$MAIN_APP/node_modules" "$WT_APP/node_modules"

cd "$WT_APP"
if command -v composer >/dev/null; then
    run_quiet "composer install" composer install --no-interaction --prefer-dist --no-progress \
        || die "composer install failed (see output above)"
fi
if [[ -f package.json ]] && command -v npm >/dev/null; then
    run_quiet "npm install" npm install --no-audit --no-fund --silent \
        || die "npm install failed (see output above)"
    # Build frontend assets if the project defines a `build` script.
    if grep -qE '"build"[[:space:]]*:' package.json; then
        run_quiet "npm run build" npm run build \
            || die "npm run build failed (see output above)"
    fi
fi

section "Laravel"

APP_KEY_VAL="$(get_env APP_KEY "$WT_APP/.env")"
if [[ -z "$APP_KEY_VAL" || "$APP_KEY_VAL" == "base64:" ]]; then
    php artisan key:generate --force >/dev/null
    ok "generated APP_KEY"
fi
php artisan storage:link >/dev/null 2>&1 && ok "storage:link" || info "storage:link skipped"

section "Database"

case "$DB_CONNECTION" in
    mysql|mariadb)
        if ! command -v mysql >/dev/null; then
            die "mysql client not found; cannot create $NEW_DB"
        fi
        ADMIN_USER="${SX_DB_ADMIN_USER:-root}"
        ADMIN_PASS="${SX_DB_ADMIN_PASSWORD-}"
        MYSQL_ARGS=(-h "${DB_HOST:-127.0.0.1}" -P "${DB_PORT:-3306}" -u "$ADMIN_USER")
        [[ -n "$ADMIN_PASS" ]] && MYSQL_ARGS+=(-p"$ADMIN_PASS")
        mysql "${MYSQL_ARGS[@]}" -e "CREATE DATABASE IF NOT EXISTS \`$NEW_DB\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;" \
            && ok "created mysql db $NEW_DB (admin=$ADMIN_USER)" \
            || die "failed to create mysql db $NEW_DB — set SX_DB_ADMIN_USER/SX_DB_ADMIN_PASSWORD in ~/.sessionx/secrets.env"
        # Grant only to existing host patterns of the app user (avoid auto-create)
        if [[ -n "${DB_USERNAME:-}" && "$DB_USERNAME" != "$ADMIN_USER" ]]; then
            HOSTS="$(mysql "${MYSQL_ARGS[@]}" -N -B -e \
                "SELECT Host FROM mysql.user WHERE User='${DB_USERNAME}';" 2>/dev/null || true)"
            if [[ -z "$HOSTS" ]]; then
                warn "user '$DB_USERNAME' not found in mysql.user — skipping grant"
            else
                while IFS= read -r h; do
                    [[ -z "$h" ]] && continue
                    mysql "${MYSQL_ARGS[@]}" -e \
                        "GRANT ALL PRIVILEGES ON \`$NEW_DB\`.* TO '${DB_USERNAME}'@'${h}';" \
                        && ok "granted ${DB_USERNAME}@${h} on $NEW_DB" \
                        || warn "grant ${DB_USERNAME}@${h} failed"
                done <<< "$HOSTS"
                mysql "${MYSQL_ARGS[@]}" -e "FLUSH PRIVILEGES;" >/dev/null 2>&1 || true
            fi
        fi
        ;;
    pgsql|postgres|postgresql)
        if ! command -v psql >/dev/null; then die "psql not found"; fi
        PGPASSWORD="${DB_PASSWORD:-}" psql -h "${DB_HOST:-127.0.0.1}" -p "${DB_PORT:-5432}" -U "${DB_USERNAME:-postgres}" -tc \
            "SELECT 1 FROM pg_database WHERE datname='$NEW_DB';" | grep -q 1 \
            || PGPASSWORD="${DB_PASSWORD:-}" createdb -h "${DB_HOST:-127.0.0.1}" -p "${DB_PORT:-5432}" -U "${DB_USERNAME:-postgres}" "$NEW_DB"
        ok "ensured pgsql db $NEW_DB"
        ;;
    sqlite)
        mkdir -p "$WT_APP/database"
        : > "$WT_APP/database/$NEW_DB.sqlite"
        set_env DB_DATABASE "$WT_APP/database/$NEW_DB.sqlite" "$WT_APP/.env"
        ok "created sqlite file: database/$NEW_DB.sqlite"
        ;;
    *)
        warn "unknown DB_CONNECTION='$DB_CONNECTION' — skipping db create"
        ;;
esac

if [[ "$RUN_MIGRATIONS" == "1" ]]; then
    if [[ "$RUN_SEED" == "1" ]]; then
        run_quiet "php artisan migrate --seed" php artisan migrate --seed --force \
            || die "migrate --seed failed (see output above)"
    else
        run_quiet "php artisan migrate" php artisan migrate --force \
            || die "migrate failed (see output above)"
    fi
fi

section "Herd"

if ! command -v herd >/dev/null; then
    die "herd CLI not found in PATH"
fi
( cd "$WT_APP" && herd link "$HERD_LINK" >/dev/null 2>&1 ) && ok "herd link → $HERD_LINK" \
    || die "herd link $HERD_LINK failed"
if [[ "$SCHEME" == "https" ]]; then
    ( cd "$WT_APP" && herd secure "$HERD_LINK" >/dev/null 2>&1 ) && ok "herd secure → https://$NEW_HOST" \
        || warn "herd secure failed (continuing)"
    # Herd may rewrite APP_URL — re-apply
    set_env APP_URL "$NEW_APP_URL" "$WT_APP/.env"
fi

printf '%s | %s | %s | vite=%s\n' "$(date -u +%FT%TZ)" "$NEW_APP_URL" "$NEW_DB" "$VITE_PORT" > "$READY_MARKER"

section "Ready"
ok "$NEW_APP_URL"
