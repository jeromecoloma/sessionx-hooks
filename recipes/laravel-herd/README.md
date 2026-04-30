# laravel-herd

Provisions a Laravel + [Herd](https://herd.laravel.com/) worktree on `sessionx add`, and tears it back down on `sessionx rm`.

## What it does (setup.sh)

For each new worktree:

- Detects the Laravel app dir (`./`, `www/`, `app/`, `src/`, or `$SX_LARAVEL_DIR`).
- Reads the **main** project's `.env` to derive APP_URL / DB_* / etc.
- Generates a per-branch hostname: `<branch-slug>.<main-host-no-test>.test`.
- Generates a per-branch DB name: `<main-db>_<branch_slug_underscored>`.
- Allocates a free Vite port in `5100-5199` (configurable).
- Copies vendor + node_modules CoW (APFS clone on macOS, `--reflink=auto` on Linux), then runs `composer install` / `npm install` to refresh autoloads.
- Rewrites the worktree's `.env`: `APP_URL`, `APP_HOSTNAME`, `DB_DATABASE`, `VITE_PORT`, `SESSION_DOMAIN`, `SESSION_SECURE_COOKIE`, `SANCTUM_STATEFUL_DOMAINS`.
- Runs `php artisan key:generate` (only if APP_KEY is empty/placeholder) and `storage:link`.
- Creates the per-branch DB (MySQL/MariaDB/PostgreSQL/SQLite). Grants existing host patterns of the app user.
- Runs `php artisan migrate` (and `--seed` if requested).
- `herd link <link-name>` (and `herd secure` for HTTPS schemes).
- Writes a `.worktree-ready` marker so re-runs are idempotent.

## What it does (teardown.sh)

On `sessionx rm`:

- Refuses to operate unless `SX_WORKTREE_PATH` is under `SX_PROJECT_ROOT`.
- `herd unlink` (derived from `.env` APP_URL).
- Kills any process listening on the recorded `VITE_PORT`.
- Drops the per-worktree DB **only if** its name carries the worktree handle as a suffix (safety guard against dropping the main DB).
- Never blocks worktree removal — all errors are logged and ignored.

## Required env (provided by sessionx)

| Var | Purpose |
|-----|---------|
| `SX_WORKTREE_PATH` | Absolute path to the worktree |
| `SX_PROJECT_ROOT` | Absolute path to the main project |
| `SX_HANDLE` | Worktree handle (sessionx `add <handle>`) |
| `SX_BRANCH_NAME` | Git branch (auto-derived if missing) |

## Optional env (set in `.sessionx.yaml`)

| Var | Default | Purpose |
|-----|---------|---------|
| `SX_LARAVEL_DIR` | auto-detect | Subdir holding `artisan` (`.`, `www`, `app`, `src`) |
| `SX_VITE_PORT_MIN` | `5100` | Vite port allocation lower bound |
| `SX_VITE_PORT_MAX` | `5199` | Vite port allocation upper bound |
| `SX_RUN_MIGRATIONS` | `1` | Run `php artisan migrate --force` |
| `SX_RUN_SEED` | `0` | Add `--seed` to migrate |
| `SX_DROP_DB` | `1` | Drop the per-worktree DB during teardown |

## Secrets

Sourced from `~/.sessionx/secrets.env` if present. **Not committed; not synced.**

```sh
# ~/.sessionx/secrets.env
SX_DB_ADMIN_USER=root
SX_DB_ADMIN_PASSWORD=
```

Defaults work for Herd's bundled MySQL (root, no password).

## Required binaries

`git`, `php`, `composer`, `npm`, `herd`, plus one of `mysql` / `psql` / sqlite (depending on `DB_CONNECTION`), and `lsof` for port management.

## Wiring (handled automatically by `sessionx init`)

```yaml
# .sessionx.yaml
post_create:
  - bash ~/.sessionx/scripts/laravel-herd/setup.sh
pre_remove:
  - bash ~/.sessionx/scripts/laravel-herd/teardown.sh
```
