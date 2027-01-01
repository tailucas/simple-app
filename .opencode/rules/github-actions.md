---
globs:
  - '.github/**'
  - 'Makefile'
  - 'Dockerfile'
  - 'docker-compose.yml'
  - 'base.env'
  - '*.sh'
keywords:
  - deploy
  - rollback
  - workflow
  - acer
  - image_tag
---
# GitHub Actions — build and deploy for this repo

This project is the reference implementation of the lab's build/deploy
mechanism: `ci.yml` builds the image on `ubuntu-latest` and publishes
`ghcr.io/<owner>/<repo>:<sha>` plus `:latest`; `deploy.yml` runs on a
self-hosted runner **on the target host** and only pulls, retags and recreates
this one stack.

Facts about the runner itself (install, labels, service unit, security posture)
belong to the host and live in the home-lab repo — `.opencode/rules/github-runner.md`
and `docs/ci-deploy.md`. **This file is about what this repository must look
like for that pipeline to work**, and specifically about the environment and
1Password decisions that made the difference between "builds locally" and
"deploys unattended".

Derived projects copy this repo. Of the rows in §2, the three a copy is most
likely to get wrong silently are the Maven `PATH`, the `.python-version` pin and
the explicit build arguments: each of them fails only in CI, or only on a
machine whose shell differs from the author's.

## 1. The boundary

| Artefact | Owner |
|---|---|
| `Dockerfile`, `base.env`, `.github/workflows/*` | this repo |
| `docker-compose.yml` **on the host** | the host (the home-lab catalog, for a catalogued stack) |
| `.env` **on the host** | the host — CI only checks that it exists |
| which image is running | `deploy.yml` |

CI never writes `docker-compose.yml` or `.env`. A deploy job that rewrote either
would replace the host's configuration with the repo's idea of it, and for a
catalogued stack the next Ansible/Nix run would revert it anyway. `deploy.yml`
therefore treats both as read-only inputs and fails the preflight if they are
missing.

## 2. What had to change, and why

| Change | Why it was required |
|---|---|
| `Taskfile.yml` deleted; `make` is the entry point | Taskfile's `configure` target and its `GITHUB_ENV` branch referenced an `app.yml` that no longer existed, so `.env` generation could never have run — not locally and not in CI |
| `ENV PATH=".../maven/current/bin"` in the builder stage | the published `tailucas/base-app` image does not put Maven on `PATH`, so the build died with `mvn: command not found` (exit 127) |
| `.python-version` = `3.14`, copied into the image | `uv python install` is unpinned; CI resolved CPython 3.15, which has no `pydantic-core` wheel, so uv built it from source and `maturin`/pyo3 aborted. Local had resolved 3.14 and passed — it looked CI-only |
| `LANG`/`LANGUAGE` passed with `--build-arg` | a shell `LANG` outranks compose interpolation, so the image generated the wrong locale and the app died on `LC_ALL` — see §3 |
| `.dockerignore` added | build context dropped to ~130 kB; every ignored megabyte is uploaded on every push and on every cold cache |
| `GITHUB_ACTIONS=true` build arg | Docker does not inherit the runner environment, so `java_setup.sh` cannot see `GITHUB_ACTIONS` unless the workflow passes it; this activates Maven `-q` in CI builds |
| host ports become `${PORT_*:-default}` | the fixed `4041/8085/8095/9400` collided with event-processor on the same host |
| compose `secrets:` block removed | it resolved `OP_*` from the exporting **shell**, which an unattended runner never has — see §4 |
| `HEALTHCHECK` inherited; `Verify` waits for health and greps `Startup complete` | `base-app` now enables the supervisord control socket at `/data/supervisor.sock` and ships `healthcheck.sh`, so `docker ps` reports health from the real supervised program state; the log check remains the startup assertion on recreate |
| `EXPOSE 8080` | documents the port a derived project serves on |
| `data/` gitignored; uid 999 on the host | the container runs as `app` (uid 999) and needs a writable `/data` for `supervisor.sock` and logs |

## 3. Environment

`.env` is the runtime contract. `env_file: .env` in compose hands it to the
container, and the same file is the interpolation source for
`${CONTAINER_NAME}`, `${DEVICE_NAME}` and `${PORT_*}`.

* **Interpolation precedence: shell environment beats the env file.** This is
  the trap. `LANG=... docker compose build` does *not* use the
  `${LANG:-en_ZA.UTF-8}` default in `docker-compose.yml`. Build arguments must
  be passed explicitly (`make build` does; `ci.yml` passes the same values) or
  the image and the runtime environment disagree.
* **`base.env` is committed defaults; `.env` is per-host state.** `.env` is
  git-ignored and `0600` on the host. Required keys are listed in
  `env.template`; `CONTAINER_NAME` is the **full image reference**, because CI
  publishes `:<sha>` and `:latest` from it.
* **Locale is functional, not cosmetic.** The app reads `LC_ALL`, then asserts
  on locale-derived currency symbols and exits with
  `locale.Error: unsupported locale setting` if the image never generated that
  locale. `LANG`, `LANGUAGE` and `LC_ALL` must agree with the build args.
* **`data/` must be writable by uid 999.** `make datadir` does the `chown`; the
  deploy job assumes it was done during host bootstrap.
* **No secret ever goes in `base.env`.** It is committed.

## 4. 1Password

**This template deliberately needs no 1Password at all.** It never calls
`Creds()`; it imports only `app_config`, `log`, `WORK_DIR`, `threads`,
`process` and `zmq` helpers, none of which resolve a credential. That is a
property worth preserving: CI, a fresh clone and a first deploy all work with
zero credentials, which is what made the pilot provable.

What that changed:

* The old compose file declared `secrets: environment:` for
  `OP_SERVICE_ACCOUNT_TOKEN`, `OP_CONNECT_TOKEN` and `OP_VAULT`. Compose resolves
  those from the **exporting shell**, so `docker compose up` only worked for a
  human who had the tokens in their environment. An unattended runner has none,
  so the block had to go.
* `.env` generation is now `dot_env` from `tailucas-pylib`, run by
  `make configure` from the `uv` tool cache -- no image build, no container,
  no `app.yml` branch. It merges the `ENV.<PROJECT_NAME>` item over `base.env`,
  writes `0600` atomically, and refuses duplicate keys.
* **The build never needs a credential**: the Java tests mock the 1Password
  client, `uv sync --frozen` resolves from PyPI, and there is no BuildKit
  secret. If a change would make the build need one, that is a project problem,
  not something to solve by adding a secret to CI.

### For a derived project that *does* use credentials

1Password is a **runtime** dependency there, not a build or deploy-time one —
`event-processor` resolves `frontend/Flask/secret_key` at import, so a missing
Connect server crash-loops it rather than failing the deploy.

* Supply `OP_CONNECT_HOST=http://host.docker.internal:8082`,
  `OP_CONNECT_TOKEN` and `OP_VAULT` through `.env` (`0600`), **not** compose
  `secrets:`. `tailucas_pylib.creds` reads `/run/secrets/<lowercase>` first and
  falls back to the environment, so `.env` works and needs no exported shell.
* Add a preflight to that project's `deploy.yml` before the recreate step, so a
  dead Connect server fails the deploy instead of the app:
  `curl -fsS -o /dev/null --max-time 10 http://127.0.0.1:8082/health`
* Never bake a credential into the image or into `base.env`; the image is
  published to a registry.
* Note the coupling: dropping `/run/secrets/*` without putting `OP_*` in `.env`
  makes the app fail at import with
  `AssertionError: No credential client available`.

## 5. Invariants (do not break these)

* CI builds and pushes; it **never** deploys.
* `deploy.yml` pulls, retags and recreates; it **never** builds, never fetches
  secrets and never edits compose or `.env`.
* Do **not** add `docker compose pull` to the deploy job: it re-resolves
  `:latest` from the registry and undoes the retag pin.
* Do **not** rely on `compose up` to fetch a new image: the host runs with
  `pull_policy: missing`.
* The deploy job must pull **before** `up`. The compose file still carries a
  `build:` section for local development, so with no local image `up` would
  build on the runner.
* Keep `.env` out of git and `0600` on the host.

## 6. Local validation must match CI

```bash
make build            # same Dockerfile and the same explicit build args as ci.yml
make env              # or `make configure` when 1Password is in play
make up && make smoke
```

`make smoke` asserts what `deploy.yml`'s Verify step asserts: the container is
running and the app logged `Startup complete`. A green `make smoke` is the only
evidence that matters before pushing.

## 7. Verifying a deploy landed

* `docker compose ps` shows the running image; `docker image inspect
  <ref>:latest --format '{{index .RepoDigests 0}}'` prints the digest.
* `:<sha>` and `:latest` must share an image id — that proves the retag, and
  therefore the pin, happened.
* Rollback is `gh workflow run deploy.yml -f image_tag=<previous-sha>`; the
  previous image is still in the registry and nothing on the host changed.

## Base image pinning

`Dockerfile` reads `FROM ghcr.io/tailucas/base-app:${BASE_TAG}` with
`ARG BASE_TAG=python-java`, so a local `make build` needs no ceremony. CI passes
the tag from `.base-app-tag` (the same value `make build` uses), which makes a rebuild
reproducible: bump that file deliberately to take a new base image, and roll a bad
one back by restoring the previous line. The base publishes per-runtime variants
(`python`, `python-java`, `python-golang`, `golang`) as `:<variant>` and
`:<variant>-<commit sha>`, and the package is public, so no registry credential is
involved. Variants provide toolchains only; they do not set `RUN_JAVA_APP` or
`RUN_GO_APP`. A derived image that also supervises a Java or Go program must
enable it explicitly (and its program must stay alive for the inherited
healthcheck).
