#!/usr/bin/env bash
# Shared helpers for sessionx-hooks recipes.
# Source from a recipe script as:
#   source "$(dirname "$0")/../../lib/env.sh"

# Read a key=value line from a dotenv file. Strips matching surrounding
# quotes. Returns empty string if missing.
get_env() {
    local key="$1" file="$2"
    [[ -f "$file" ]] || { echo ""; return; }
    grep -E "^${key}=" "$file" 2>/dev/null \
        | tail -n1 \
        | cut -d= -f2- \
        | sed -e 's/^"//' -e 's/"$//' -e "s/^'//" -e "s/'\$//"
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
