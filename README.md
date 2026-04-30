# sessionx-hooks

Stack-specific shell recipes for [`sessionx`](https://github.com/jeromecoloma/sessionx) `post_create` / `pre_remove` hooks.

These recipes are **not** bundled in the sessionx binary. The `sessionx hooks` subcommand fetches a pinned version of this repo and installs the chosen recipe's scripts into `~/.sessionx/scripts/<recipe>/`.

## Usage

```sh
sessionx hooks list                  # show available recipes
sessionx hooks info laravel-herd     # describe one
sessionx hooks install laravel-herd  # install scripts to ~/.sessionx/scripts/laravel-herd/
sessionx hooks update                # refresh the cache to the pinned ref
```

`sessionx init` calls `install` automatically when the user opts into a recipe in the wizard.

## Available recipes

| ID | Stack | Description |
|----|-------|-------------|
| [`laravel-herd`](recipes/laravel-herd/README.md) | PHP | Per-branch DB, Herd link, Vite port, `.env` rewrite for Laravel + Herd worktrees. |

## Repo layout

```
recipes.yaml                 manifest consumed by sessionx
lib/env.sh                   shared get_env / set_env / slugify
recipes/<id>/setup.sh        post_create hook
recipes/<id>/teardown.sh     pre_remove hook
recipes/<id>/README.md       prerequisites + env vars
```

## Contributing a new recipe

1. Add `recipes/<id>/{setup.sh,teardown.sh,README.md}`.
2. Source `lib/env.sh` for `get_env` / `set_env` / `slugify`.
3. Use the `SX_*` env contract — see [`recipes/laravel-herd/README.md`](recipes/laravel-herd/README.md) for the full list provided by sessionx.
4. Add an entry to `recipes.yaml` with `stack`, `description`, `required_env`, `optional_env`, `secrets`, `requires_bins`.
5. Open a PR.

## Versioning

Recipes are tagged together. `sessionx` pins a specific tag (e.g. `v0.1.0`); `sessionx hooks update` advances to the pinned ref. Override with `SX_HOOKS_REPO` / `SX_HOOKS_REF` env vars when developing.

## License

MIT — see [LICENSE](LICENSE).
