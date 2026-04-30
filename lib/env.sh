#!/usr/bin/env bash
# Shared helpers for sessionx-hooks recipes.
# Source from a recipe script as:
#   source "$(dirname "$0")/../../lib/env.sh"

# --- Pretty logging ----------------------------------------------------------
# Colors only when stdout is a TTY (pipes/CI stay plain).
if [[ -t 1 ]]; then
    SX_C_DIM=$'\033[2m'; SX_C_RESET=$'\033[0m'
    SX_C_GREEN=$'\033[32m'; SX_C_BLUE=$'\033[34m'
    SX_C_YELLOW=$'\033[33m'; SX_C_RED=$'\033[31m'; SX_C_BOLD=$'\033[1m'
else
    SX_C_DIM=""; SX_C_RESET=""; SX_C_GREEN=""; SX_C_BLUE=""
    SX_C_YELLOW=""; SX_C_RED=""; SX_C_BOLD=""
fi

# Recipe scripts can override SX_TAG to customise the bracketed prefix.
SX_TAG="${SX_TAG:-sessionx}"

_sx_prefix() { printf '%s[%s]%s ' "$SX_C_DIM" "$SX_TAG" "$SX_C_RESET"; }

# Section heading: bold, blank line above.
section() { printf '\n%s%s%s%s%s\n' "$(_sx_prefix)" "$SX_C_BOLD" "$SX_C_BLUE" "$*" "$SX_C_RESET"; }

# Step in progress.
step() { printf '%s%s▸%s %s\n' "$(_sx_prefix)" "$SX_C_BLUE" "$SX_C_RESET" "$*"; }

# Step succeeded.
ok()   { printf '%s%s✓%s %s\n' "$(_sx_prefix)" "$SX_C_GREEN" "$SX_C_RESET" "$*"; }

# Non-fatal warning.
warn() { printf '%s%s⚠%s %s\n' "$(_sx_prefix)" "$SX_C_YELLOW" "$SX_C_RESET" "$*" >&2; }

# Fatal error + exit.
die()  { printf '%s%s✗ %s%s\n' "$(_sx_prefix)" "$SX_C_RED" "$*" "$SX_C_RESET" >&2; exit 1; }

# Plain dim info line.
info() { printf '%s%s%s%s\n' "$(_sx_prefix)" "$SX_C_DIM" "$*" "$SX_C_RESET"; }

# Run a command quietly: capture output, emit only on failure.
# Usage: run_quiet "label" cmd args...
run_quiet() {
    local label="$1"; shift
    local tmp; tmp="$(mktemp)"
    if "$@" >"$tmp" 2>&1; then
        ok "$label"
        rm -f "$tmp"
    else
        local rc=$?
        printf '%s%s✗%s %s (exit=%d)\n' "$(_sx_prefix)" "$SX_C_RED" "$SX_C_RESET" "$label" "$rc" >&2
        printf '%s\n' "--- output ---" >&2
        cat "$tmp" >&2
        printf '%s\n' "--- end ---" >&2
        rm -f "$tmp"
        return "$rc"
    fi
}

# Read a key=value line from a dotenv file. Strips matching surrounding
# quotes. Returns empty string if missing. Always exits 0 — safe under
# `set -euo pipefail` even when the key is absent.
get_env() {
    local key="$1" file="$2"
    [[ -f "$file" ]] || { echo ""; return 0; }
    awk -v k="$key" '
        BEGIN { val = "" }
        $0 ~ "^" k "=" {
            val = $0
            sub(/^[^=]+=/, "", val)
            # strip matching surrounding double or single quotes
            n = length(val)
            if (n >= 2) {
                first = substr(val, 1, 1)
                last  = substr(val, n, 1)
                if ((first == "\"" && last == "\"") || (first == "'\''" && last == "'\''")) {
                    val = substr(val, 2, n - 2)
                }
            }
        }
        END { print val }
    ' "$file"
    return 0
}

# Set or replace a key=value line in a dotenv file. Creates the file
# (with the line) if it doesn't exist. macOS-safe (no GNU sed -i).
set_env() {
    local key="$1" value="$2" file="$3"
    if [[ ! -f "$file" ]]; then
        printf '%s=%s\n' "$key" "$value" > "$file"
        return
    fi
    if grep -qE "^${key}=" "$file"; then
        local tmp; tmp="$(mktemp)"
        awk -v k="$key" -v v="$value" -F= '
            BEGIN{set=0}
            $1==k { print k "=" v; set=1; next }
            { print }
            END{ if(!set) print k "=" v }
        ' "$file" > "$tmp" && mv "$tmp" "$file"
    else
        printf '\n%s=%s\n' "$key" "$value" >> "$file"
    fi
}

# Lowercase, replace non-alphanumeric runs with single dashes, trim leading/trailing dashes.
slugify() {
    printf '%s' "$1" \
        | tr '[:upper:]' '[:lower:]' \
        | sed -E 's/[^a-z0-9]+/-/g' \
        | sed -E 's/^-+|-+$//g'
}
