# The base image is pinned by CI through BASE_TAG (see .base-app-tag);
# a local build defaults to :latest.
ARG BASE_TAG=python-java
FROM ghcr.io/tailucas/base-app:${BASE_TAG} AS builder
# Maven is installed on disk but its bin dir is not on PATH in the published
# image (SDKMAN's init script is not sourced at build time).
ENV PATH="${PATH}:/opt/app/.sdkman/candidates/maven/current/bin"
# dependency manifest first (rarely changes — cached unless pom.xml is touched)
COPY java_setup.sh pom.xml rules.xml ./
# pre-download all Maven dependencies (layer cached unless pom.xml changes)
RUN mvn --no-transfer-progress dependency:go-offline
# source code (changes most frequently — only invalidates compile, not download)
COPY src ./src/
# Docker does not inherit the runner's GITHUB_ACTIONS env; CI passes this build arg.
ARG GITHUB_ACTIONS
RUN "${APP_DIR}/java_setup.sh"

###############################################################################

FROM ghcr.io/tailucas/base-app:${BASE_TAG}
# for system/site packages
USER root
ARG DEBIAN_FRONTEND=noninteractive
# system setup
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        html-xml-utils \
        wget \
    && rm -rf /var/lib/apt/lists/*
# generate correct locales
ARG LANG
ARG LANGUAGE
RUN locale-gen ${LANGUAGE} \
    && locale-gen ${LANG} \
    && update-locale \
    && locale -a
# user scripts
COPY simplejob.sh .
# cron jobs
RUN rm -f ./config/cron/base_job
COPY config/cron/simplejob ./config/cron/
# apply override
RUN "${APP_DIR}/app_setup.sh"
# add the project application
COPY app/__main__.py ./app/
# Python
COPY app ./app
COPY .python-version pyproject.toml uv.lock ./
RUN chown app:app uv.lock
# switch to run user now because uv does not use the environment to infer
USER app
RUN "${APP_DIR}/rust_setup.sh"
RUN "${APP_DIR}/python_setup.sh"
# Java fat jar (copied late so a Java change does not invalidate Rust/Python setup)
COPY --from=builder "${APP_DIR}/target/app-0.1.0.jar" ./app.jar
# override configuration (frequent edits, cheap to invalidate)
COPY --chown=app:app config/app.conf ./config/app.conf
# example HTTP backend — derived projects expose what they actually serve
EXPOSE 8080
# No HEALTHCHECK on purpose: in this image family supervisord has no
# [unix_http_server] section, so there is no control socket to query and a
# process-count check would only prove that supervisord itself is up. The
# meaningful assertion is the app's own "Startup complete" log line — the
# deploy workflow greps for it.
# override entrypoint
COPY app_entrypoint.sh .
CMD ["/opt/app/entrypoint.sh"]
