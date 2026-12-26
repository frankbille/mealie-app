#!/bin/sh
# Starts a seeded Mealie without Docker, which GitHub's macOS runners can't run. Without the web pages, so no web sign-in.
# Usage: scripts/ci_server.sh [port]   (needs uv; data and log in .build/ci-server, process id in .build/ci-server/pid)
set -eu
cd "$(dirname "$0")/.."
version=v3.33.0 port=${1:-9925} data=$PWD/.build/ci-server src=.build/mealie-$version
[ -d "$src" ] || git -c advice.detachedHead=false clone -q --depth 1 --branch "$version" https://github.com/mealie-recipes/mealie.git "$src"
uv sync -q --project "$src" --frozen --no-dev
rm -rf "$data"; mkdir -p "$data"
PRODUCTION=true DATA_DIR=$data API_HOST=127.0.0.1 API_PORT=$port BASE_URL=http://localhost:$port \
  nohup "$src/.venv/bin/mealie" >"$data/log" 2>&1 &
echo $! >"$data/pid"
curl -s -o /dev/null --retry 240 --retry-delay 1 --retry-all-errors "http://localhost:$port/api/app/about" || { tail -40 "$data/log"; exit 1; }
python3 scripts/seed_dev_server.py --url "http://localhost:$port"
