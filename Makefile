# Two audiences:
#
#   make            -> the VS Code dev container (what this file used to do)
#   make build/up   -> the container lifecycle, no dev container involved
#
# This replaces Taskfile.yml. The compose file is the single runtime contract;
# everything here is a thin wrapper so CI and a human run the same commands.

.PHONY: all dev check-devcontainer check build push env configure datadir up down logs smoke clean

DOCKER_URL := https://docs.docker.com/engine/install
DOCKER_COMPOSE_URL := https://docs.docker.com/compose/install
DEVCLI_URL := https://code.visualstudio.com/docs/devcontainers/devcontainer-cli
CHECK_USER := vscode

# Everything Compose needs comes from these two files.
COMPOSE_ENV ?= base.env
BASE_TAG ?= $(shell cat .base-app-tag)
IMAGE := $(shell sed -n 's/^CONTAINER_NAME="\(.*\)"$$/\1/p' base.env)

# `.env` generation for a derived project: `dot_env` from tailucas-pylib runs
# straight from the uv tool cache, so it needs neither an image build nor this
# checkout. Pinned because it is the only step that reads the credential store.
PYLIB_SPEC ?= tailucas-pylib[creds]==0.10.1
DOT_ENV = uvx --from "$(PYLIB_SPEC)" dot_env
PROJECT := $(shell sed -n 's/^PROJECT_NAME="\(.*\)"$$/\1/p' base.env)

# Passed explicitly: without this a developer shell with LANG set changes the
# locale the image generates, and the app then fails at startup with
# "unsupported locale setting". CI passes the same values to the workflow.
BUILD_LANG ?= en_ZA.UTF-8
BUILD_LANGUAGE ?= en_ZA

# --- dev container ----------------------------------------------------------

all: dev

check-devcontainer:
	@if [ "$${USER}" = "$(CHECK_USER)" ]; then \
	  echo "Running as user $${USER}; use 'make build' or 'make up' instead."; \
	  exit 1; \
	fi
	@which docker > /dev/null || { echo "Needs Docker with compose, see $(DOCKER_URL) and $(DOCKER_COMPOSE_URL)"; exit 1; }
	@which devcontainer > /dev/null || { echo "Needs Dev Container CLI; see $(DEVCLI_URL)"; exit 1; }

dev: check-devcontainer
	devcontainer build --workspace-folder .
	devcontainer up --workspace-folder .
	devcontainer exec --workspace-folder . bash

# --- container lifecycle ----------------------------------------------------

check:
	@docker compose version > /dev/null 2>&1 || { echo "Needs Docker + Compose v2, see $(DOCKER_URL) and $(DOCKER_COMPOSE_URL)"; exit 1; }
	@test -f $(COMPOSE_ENV) || { echo "Missing $(COMPOSE_ENV)"; exit 1; }

# Template bootstrap: runs without 1Password at all. A derived project that
# needs runtime secrets uses `make configure` instead.
env: check
	@test -f .env || cp $(COMPOSE_ENV) .env
	@echo "Using .env ($$(wc -l < .env) lines)"

# Regenerate .env from the 1Password item `ENV.<project>`. This template has no
# such item (it needs no credentials), so `make env` is the path here; a derived
# project gets its own item and then this target takes over.
configure:
	@uv --version
	$(DOT_ENV) --item "ENV.$(PROJECT)" --base $(COMPOSE_ENV) --out .env \
	  --require CONTAINER_NAME,PROJECT_NAME

build: check
	docker compose --progress plain --env-file $(COMPOSE_ENV) build \
	  --build-arg LANG=$(BUILD_LANG) \
	  --build-arg LANGUAGE=$(BUILD_LANGUAGE) \
	  --build-arg BASE_TAG=$(BASE_TAG)

push: build
	docker push "$(IMAGE):latest"

# The container runs as uid 999 (`app`); /data must be writable by that user.
datadir:
	mkdir -p ./data
	-sudo chown 999:999 ./data
	-sudo chmod 755 ./data
	-sudo chmod g+rws ./data

up: check env datadir
	docker compose --env-file $(COMPOSE_ENV) up -d --remove-orphans
	docker compose --env-file $(COMPOSE_ENV) ps

down:
	docker compose --env-file $(COMPOSE_ENV) down --remove-orphans

logs:
	docker compose --env-file $(COMPOSE_ENV) logs -f --tail 50

# What the deploy workflow asserts, runnable by hand.
smoke: check
	@set -e; \
	cid=$$(docker compose --env-file $(COMPOSE_ENV) ps -q app); \
	test -n "$$cid" || { echo "app is not running"; exit 1; }; \
	docker inspect "$$cid" --format 'image={{.Config.Image}} status={{.State.Status}}'; \
	for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do \
	  docker logs "$$cid" 2>&1 | grep -q 'Startup complete' && { echo 'app reported startup complete'; break; }; \
	  if [ "$$i" = 20 ]; then echo 'app did not report startup complete'; docker logs --tail 40 "$$cid"; exit 1; fi; \
	  sleep 2; \
	done; \
	docker compose --env-file $(COMPOSE_ENV) logs --tail 10

clean: down
	-rm -f .env
