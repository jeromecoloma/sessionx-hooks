# Changelog

## v0.1.0 — initial

- `laravel-herd`: full Laravel + Herd worktree provisioner ported from the workmux scripts.
  - Per-branch DB (MySQL/MariaDB/PostgreSQL/SQLite).
  - Herd link with auto-derived hostname.
  - Vite port allocation (5100–5199 range, configurable).
  - `.env` rewrite (APP_URL, APP_HOSTNAME, DB_DATABASE, VITE_PORT, SESSION_DOMAIN, SESSION_SECURE_COOKIE, SANCTUM_STATEFUL_DOMAINS).
  - CoW vendor + node_modules copy.
  - `key:generate` + `storage:link` + `migrate` (optional `--seed`).
  - Idempotent via `.worktree-ready` marker.
  - Teardown: herd unlink, kill stray vite, drop per-worktree DB with handle-suffix safety guard.
- Shared `lib/env.sh` with `get_env` / `set_env` / `slugify`.
- Worktree-path safety check in teardown generalized to "must be under `SX_PROJECT_ROOT`" (workmux hardcoded `<project>/.worktrees/`).
