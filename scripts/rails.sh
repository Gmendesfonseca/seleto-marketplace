#!/usr/bin/env bash
# Runs a command inside the dev container (Postgres starts alongside), e.g.:
#   scripts/rails.sh bin/rails db:migrate
#   scripts/rails.sh bundle exec rspec
#   scripts/rails.sh bundle exec rubocop
set -euo pipefail
cd "$(dirname "$0")/.."
export LOCAL_UID="${LOCAL_UID:-$(id -u)}" LOCAL_GID="${LOCAL_GID:-$(id -g)}"
exec docker compose run --rm app "$@"
