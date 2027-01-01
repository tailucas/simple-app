# simple-app

A minimal reference application extending [base-app](https://github.com/tailucas/base-app) with practical examples of multi-language application development (Python, Java, Rust) within a containerized environment.

**Key Features:**
- Extends [base-app](https://github.com/tailucas/base-app) Docker image from [GitHub Container Registry](https://github.com/tailucas/base-app/pkgs/container/base-app)
- Multi-language support: Python 3.12+ with async patterns, Java 25 with Spring Boot parent, Rust (2021 edition)
- Demonstrates practical threading, configuration management, and inter-process communication patterns
- Example cron job integration (`simplejob.sh` runs every 5 minutes)
- Ready for development via VS Code dev containers with Docker-out-of-Docker support
- Licensed under MIT

# Getting Started

This project uses [VS Code Dev Containers](https://containers.dev/) for a consistent development environment. You will need:

1. **[Docker](https://docs.docker.com/engine/install/)** with Compose and proper user group configuration:
   ```bash
   # Add current user to docker group to avoid sudo requirement
   sudo usermod -aG docker $USER
   ```
   Also install the [Docker Compose CLI plugin](https://docs.docker.com/compose/install).

2. **[Dev Container CLI](https://code.visualstudio.com/docs/devcontainers/devcontainer-cli)**: Requires [Node.js](https://nodejs.org/en/download/package-manager) for installation.

3. **This project**: Clone the repository
   ```bash
   git clone https://github.com/tailucas/simple-app.git
   cd simple-app
   ```

## Starting the Development Container

### Option A: Using Make (recommended)
```bash
make
```

The `Makefile` default target automatically:
- Builds the dev container
- Starts the container
- Connects your terminal to a `vscode` user session inside the container

```
vscode ➜ /workspace/simple-app (main) $ whoami
vscode
```

### Option B: Using VS Code
1. Open the `simple-app` folder in [VS Code](https://code.visualstudio.com/)
2. VS Code automatically detects `.devcontainer/` configuration
3. Click "Reopen in Container" when prompted
4. Open a terminal within VS Code to use the dev container environment

## Exploring the Project

The development container includes all build tools: Python 3, Java 25, Rust, Maven, and uv dependency manager.

### Python Application
- **File**: `./app/__main__.py` (70 lines)
- **Demonstrates**:
  - Async patterns using `asyncio`
  - Configuration loading with `app_config`
  - Signal handling and graceful shutdown
  - Threading with `thread_nanny` for automatic thread lifecycle management
  - Integration with [tailucas_pylib][pylib-url]
- **Dependencies**: Managed with [uv][uv-url] (see [pyproject.toml](pyproject.toml))
  - Requires: `tailucas-pylib>=0.6.3`
- **Run in container**: `uv run python app/__main__.py`

### Java Application
- **File**: `./src/main/java/simple/app/App.java`
- **Demonstrates**:
  - Spring Boot parent project integration
  - SLF4J logging with proper JVM locale handling
  - INI configuration file reading
  - Shutdown hook patterns
- **Parent**: Spring Boot 3.4.13
- **Build**: Maven 3.9+ (executed during container build)
- **Output JAR**: `app.jar` (compiled into container)
- **Dependencies**: ini4j, commons-lang3, SLF4J, Jackson, ZeroMQ, MQTT, RabbitMQ, Sentry, Prometheus metrics

### Rust Components
- **Library** (`rlib/`): Shared utility functions
- **Application** (`rapp/`): Example binary demonstrating library usage
- **Demonstrates**: Workspace structure with library and binary crates

## Configuration

The application inherits all base-app configuration patterns. Key customizations:

### Application Configuration
- **File**: `./config/app.conf`
- **Settings**:
  - `shutting_down_grace_secs=5`: Graceful shutdown timeout
  - `simple_config=42`: Example configuration value (accessed by Java and Python apps)

### Cron Jobs
- **File**: `./config/cron/simplejob`
- **Schedule**: Runs every 5 minutes (`*/5 * * * *`)
- **Script**: `./simplejob.sh` - Demonstrates environment variable loading and syslog integration

### Custom Entrypoint
- **File**: `./app_entrypoint.sh`
- **Purpose**: Allows custom initialization logic before application startup

## Building and Running

`make` is the only entry point — `Taskfile.yml` is gone.

| Target | What it does |
|---|---|
| `make` / `make dev` | build, start and enter the VS Code dev container |
| `make env` | copy `base.env` to `.env` (template default: **no 1Password needed**) |
| `make configure` | regenerate `.env` from 1Password (`dot_env`, no image needed) |
| `make build` | build the image, exactly as CI does |
| `make up` / `make down` | start / stop the stack detached |
| `make logs` | follow container logs |
| `make smoke` | the same assertions the deploy workflow makes |

### Build the Application Container
```bash
make build
```

This uses Docker to compile, inside the container image:
- Java application via Maven (produces `app.jar`)
- Python dependencies via uv
- Rust components

No local toolchain and no secrets are required: this template never resolves
credentials at runtime.

### Configure Runtime Environment
```bash
make env         # template default: PROJECT_NAME, CONTAINER_NAME, ports, locale
make configure   # a derived project: regenerate .env from 1Password
```

`make env` is enough to run this template, which needs no credentials at all.
`make configure` is the path for a **derived** project: it runs `dot_env` from
`tailucas-pylib` (`uvx --from tailucas-pylib[creds]==0.10.1 dot_env`) against the
`ENV.<PROJECT_NAME>` item and writes `.env` at `0600`. Nothing is built and no
image is pulled -- if `uv` can reach the network, the tool can run. It needs
either `OP_CONNECT_HOST` + `OP_CONNECT_TOKEN` + `OP_VAULT`, or
`OP_SERVICE_ACCOUNT_TOKEN`; `--check` reports drift by key name only.

### Run the Application
```bash
make up      # detached; restart: unless-stopped
make logs
make smoke   # image, status, health and the last 20 log lines
make down
```

`make up` works from the host or from inside the dev container, which has
`docker-outside-of-docker` enabled — so the container keeps running after you
leave the dev shell.

### View Application Logs
Application logs are sent to syslog. Inside the container:
```bash
tail -f /var/log/syslog | grep simple-app
```

Or on the host machine:
```bash
docker logs <container-name>
```

## Release and deploy

Two workflows, one owner each:

| Workflow | Runs on | Does |
|---|---|---|
| `.github/workflows/ci.yml` | `ubuntu-latest` | builds the image (the build runs the tests) and publishes `ghcr.io/<owner>/<repo>:<sha>` and `:latest` |
| `.github/workflows/deploy.yml` | a self-hosted runner **on the host** | pulls one immutable tag, retags it `:latest` locally, recreates the stack |

`deploy.yml` never builds, never fetches secrets and never edits
`docker-compose.yml` or `.env` — the host owns those. It triggers on
`workflow_run`, so the workflow definition always comes from the default branch
and a pull request cannot rewrite it; it can also be run by hand:

```bash
gh workflow run deploy.yml -f image_tag=<sha>     # deploy a specific build
gh workflow run deploy.yml -f image_tag=latest    # deploy the newest build
```

Rollback is the same command with the previous sha.

### One-time host bootstrap
The runner host needs a stack directory before the first deploy:

```bash
# on the host
mkdir -p /home/tai/simple-app && cd /home/tai/simple-app
cp /path/to/simple-app/docker-compose.yml .
cp /path/to/simple-app/base.env .env
```

Nothing else is required — `docker compose` reads `.env` from the project
directory. Publishing to GHCR needs no repository secret; to publish to Docker
Hub instead, change `IMAGE` in `ci.yml` and `CONTAINER_NAME` in `base.env`, and
add a `DOCKER_HUB_ACCESS_TOKEN` secret.


## Project Structure

```
simple-app/
├── app/                          # Python application
│   ├── __init__.py
│   └── __main__.py               # Async app with signal handling
├── src/                          # Java application
│   ├── main/java/simple/app/
│   │   └── App.java              # Spring Boot example
│   └── test/java/simple/app/
│       └── AppTest.java
├── rapp/                         # Rust application (binary)
│   ├── Cargo.toml
│   └── src/main.rs
├── rlib/                         # Rust library
│   ├── Cargo.toml
│   └── src/lib.rs
├── config/                       # Application configuration
│   ├── app.conf                  # INI-format configuration
│   └── cron/simplejob            # Cron schedule (every 5 min)
├── Dockerfile                    # Multi-stage build extending base-app
├── docker-compose.yml            # Runtime contract (no credentials)
├── Makefile                      # Dev container + container lifecycle
├── base.env                      # Defaults for .env (no secrets)
├── env.template                  # Required .env keys (names only)
├── pyproject.toml               # Python project config (uv)
├── pom.xml                      # Java project config (Maven)
├── Cargo.toml                   # Rust workspace config
├── .github/workflows/           # ci.yml (build+publish), deploy.yml (host pull)
└── .devcontainer/               # VS Code dev container
    ├── Dockerfile
    ├── devcontainer.json        # Configuration
    └── dev-env-deps.sh          # Post-create setup script
```

## Build System Overview

### Task CLI (Taskfile.yml)
Removed. `Taskfile.yml` referenced an `app.yml` that no longer exists and
duplicated what the `Makefile` now owns; see *Make (Makefile)* below.

### Make (Makefile)
The single entry point:
- `make` / `make dev` - Build and enter the dev container
- `make check` - Verify Docker + Compose are available
- `make env` - Bootstrap `.env` from `base.env` (no secrets)
- `make configure` - Regenerate `.env` from 1Password
- `make build` - Build the image (the same command CI runs)
- `make up` / `make down` / `make logs` / `make smoke`
- `make push` - Push the built image to the registry named in `base.env`

### Dockerfile
Multi-stage build extending `ghcr.io/tailucas/base-app:${BASE_TAG}`:
1. **Builder stage**: Compiles Java artifacts
2. **Final stage**:
   - Installs additional system packages (html-xml-utils, wget)
   - Copies Python application code
   - Copies Rust source files
   - Builds and optimizes all components
   - Runs as user `app` (UID 999)

### Docker Compose
- Uses `base.env` for defaults and `.env` for the runtime environment
- Carries **no credentials**: this template runs without 1Password
- Host ports are overridable (`PORT_HTTP`, `PORT_METRICS`, …); defaults are free on `acer`
- Mounts shared data volume at `/data`
- Logs to syslog on Docker host
- Inherits the base image's `HEALTHCHECK` (`/opt/app/healthcheck.sh`), which
  queries supervisord over `/data/supervisor.sock` and requires every
  supervised program to be `RUNNING`; the app's own `Startup complete` log line
  remains the startup assertion in `make smoke` and `deploy.yml`
- Derived apps that resolve secrets add `OP_CONNECT_*` to their own `.env`

## Dependencies

### Python (via uv)
- `tailucas-pylib>=0.6.3` - Common utilities for threading, configuration, credentials, logging

### Java (via Maven)
- **Spring Boot 3.4.13** - Parent project
- Core: commons-lang3, ini4j, SLF4J
- Messaging: ZeroMQ, RabbitMQ, MQTT/Paho
- Monitoring: Sentry, Prometheus metrics
- Data: Jackson (JSON/MessagePack)

### Rust (Cargo)
- `rlib` - Local library dependency in `rapp`

### Base-App Inheritance
This project extends `ghcr.io/tailucas/base-app:${BASE_TAG}` which provides:
- Ubuntu base image with build tools
- Java 25 (Amazon Corretto via SDKMan)
- Python 3.12+ with uv
- Rust toolchain
- Supervisor process management
- Cron integration
- Syslog configuration
- ZeroMQ support
- AWS CLI support
- 1Password Secrets Automation integration

## Development Workflow

### Direct Application Execution (for testing)

**Python**: Inside dev container
```bash
uv run python app/__main__.py
```

**Java**: Run directly from VS Code or command-line
```bash
java -cp target/app-0.1.0.jar:target/dependency/* simple.app.App
```

**Rust**: Build and run
```bash
cargo run --manifest-path rapp/Cargo.toml
```

### Container-Based Execution (for integration testing)

Build the full application container and run with all components:
```bash
make build      # Compile Java/Python/Rust, create Docker image
make env        # Bootstrap .env (no secrets) — or `make configure` for 1Password
make up         # Start container with all services via supervisor
make smoke      # Assert the app reached 'Startup complete'
```

The container runs:
- **Python** app via supervisor (`app` program section)
- **Java** app via supervisor (`java` program section)
- **Cron** daemon (configured in supervisor)
- **Syslog** logging aggregation

## Notes

### Environment Variables

Key environment variables that affect behavior:

- `NO_PYTHON_APP`: Set to any value to skip Python app startup
- `RUN_JAVA_APP`: Set to `false` to skip Java app startup (default: `true`)
- `CONTAINER_NAME`: Docker image name (set in `base.env`)
- `DEVICE_NAME`: Container hostname (set via 1Password secrets)
- `LC_ALL` / `LANG` / `LANGUAGE`: Locale settings for currency/date formatting

### Extending Simple-App

To use this as a template for your own application:

1. Modify `app/__main__.py` for your Python logic
2. Replace `src/main/java/simple/app/App.java` with your Java code
3. Update `rapp/` for your Rust binary logic
4. Customize `config/app.conf` and `config/cron/*` for your needs
5. Update entrypoint scripts as needed

### Troubleshooting

**Import errors in Python development:**
- Ensure VS Code has selected `./.venv/bin/python` as the Python runtime
- Run `uv sync` to install dependencies in the virtual environment

**Java compilation errors:**
- Verify `javac` and `mvn` are available: `javac -version && mvn -v`
- Check Maven dependencies: `mvn dependency:tree`

**Application logs not visible:**
- Inside container: `tail -f /var/log/syslog | grep simple-app`
- From host: `docker logs <container-name>` or check Docker syslog driver output
- Verify syslog is running: `sudo systemctl status rsyslog`

**1Password Connect issues:**
- Ensure 1Password Connect server container is running on host
- Verify `OP_CONNECT_HOST`, `OP_CONNECT_TOKEN`, `OP_VAULT` environment variables
- Test the credential path: `make configure` (runs `dot_env` on the host,
  no container involved)

## License

Distributed under the MIT License. See [LICENSE](LICENSE) for more information.

## References

- [base-app](https://github.com/tailucas/base-app) - Extended base image
- [tailucas-pylib][pylib-url] - Python utilities
- [Spring Boot](https://spring.io/projects/spring-boot) - Java framework parent
- [uv][uv-url] - Python package manager
- [Rust Edition 2021](https://doc.rust-lang.org/edition-guide/rust-2021/index.html)
- [ZeroMQ][zmq-url] - Message queue library
- [1Password Secrets Automation][1p-url] - Secrets management

<!-- MARKDOWN LINKS -->
[1p-url]: https://developer.1password.com/docs/connect/
[pylib-url]: https://github.com/tailucas/pylib
[uv-url]: https://docs.astral.sh/uv/
[zmq-url]: https://zeromq.org/
