import 'justfile.base'
import? 'justfile.renovate'

set dotenv-load := true

# list available commands
default:
    @"{{ just_executable() }}" --list

# Create a valid .env if none exists
_dotenv:
    #!/usr/bin/env bash
    set -euo pipefail

    if [[ ! -f .env ]]; then
      echo "No '.env' file found; creating a default '.env' from 'dotenv-sample'"
      cp dotenv-sample .env
    fi

# Check if a .env exists
# Use this (rather than _dotenv or devenv) for recipes that require that a .env file exists.
# just will not pick up environment variables from a .env that it's just created,
# and there isn't an easy way to load those into the environment, so we just

# prompt the user to run just devenv to set up their local environment properly.
_checkenv:
    #!/usr/bin/env bash
    set -euo pipefail

    if [[ ! -f .env ]]; then
        echo "No '.env' file found; run 'just devenv' to create one"
        exit 1
    fi

    target="${WRITEABLE_DIR}/repos_config.yaml"
    if [[ ! -f "$target" ]]; then
      config_example="repos_config.sample.yaml"
      echo "No 'repos_config.yaml' found in WRITEABLE_DIR; copying from $config_example"
      mkdir -p "$WRITEABLE_DIR"
      cp "$config_example" "$target"
    fi

# clean up temporary files
clean:
    rm -rf .venv

# Install production requirements into and remove extraneous packages from venv
prodenv:
    uv sync --no-dev

# && dependencies are run after the recipe has run. Needs just>=0.9.9. This is
# a killer feature over Makefiles.
#

# Install dev requirements into venv without removing extraneous packages
devenv: _dotenv && install-precommit
    uv sync --inexact

# Ensure precommit is installed
install-precommit:
    #!/usr/bin/env bash
    set -euo pipefail

    BASE_DIR=$(git rev-parse --show-toplevel)
    test -f $BASE_DIR/.git/hooks/pre-commit || uv run pre-commit install

# recipe is only used if we want upgrade packages outside of dependabot
upgrade-package package cooldown="7 days ago": && devenv
    uv lock --upgrade-package {{ package }}

# The upgrade-all recipe is used for doing lockfileMaintenance via update-dependencies action, until min release age is respected fo uv
# Note that we run devenv with && to remove the timestamp written into the uv.lock file

# upgrade all dependencies with specified cooldown
upgrade-all cooldown="7 days ago": && devenv
    uv lock --upgrade --exclude-newer "{{ cooldown }}"

# update the companion requirements formatted file
uvmirror file="requirements.uvmirror":
    rm -f {{ file }}
    uv export --format requirements-txt --frozen --no-hashes --all-groups --all-extras > {{ file }}

update-dependencies: upgrade-all && uvmirror

# *ARGS is variadic, 0 or more. This allows us to do `just test -k match`, for example.

# Run the tests
test *ARGS:
    uv run coverage run --module pytest {{ ARGS }}
    uv run coverage report || $BIN/coverage html

format *args:
    uv run ruff format --diff --quiet {{ args }} .

lint *args:
    uv run ruff check {{ args }} .

shellcheck:
    {{ docker_run_safe }} -v "$PWD:/mnt:ro" koalaman/shellcheck:{{ shellcheck_version }} scripts/*

lint-actions:
    {{ docker_run_safe }} -v $(pwd):/repo:ro --workdir /repo kjanat/actionlint:{{ actionlint_version }} -color

# Run the various dev checks but does not change any files
check:
    #!/usr/bin/env bash
    set -euo pipefail

    failed=0

    check() {
      echo -e "\e[1m=> ${1}\e[0m"
      rc=0
      # Run it
      eval $1 || rc=$?
      # Increment the counter on failure
      if [[ $rc != 0 ]]; then
        failed=$((failed + 1))
        # Add spacing to separate the error output from the next check
        echo -e "\n"
      fi
    }

    check "just format"
    check "just lint"
    check "just lint-actions"
    check "just shellcheck"
    test -d docker/ && check "just docker/lint"

    if [[ $failed > 0 ]]; then
      echo -en "\e[1;31m"
      echo "   $failed checks failed"
      echo -e "\e[0m"
      exit 1
    fi

# Fix formatting and import sort ordering
fix:
    uv run ruff check --fix .
    uv run ruff format .
    just --fmt --unstable
    just --fmt --unstable --justfile docker/justfile

# Run the dev project
run SERVICE: _checkenv
    uv run python -m bennettbot.{{ SERVICE }}

fetch-renovate-recipes:
    curl -fsSL https://raw.githubusercontent.com/bennettoxford/renovate-config/main/justfile.renovate -o justfile.renovate
