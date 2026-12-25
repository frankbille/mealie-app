#!/bin/sh
# Starts a seeded Mealie without Docker, which GitHub's macOS runners can't run. Without the web pages, so no web sign-in.
# Usage: scripts/ci_server.sh [port]   (data and log in .build/ci-server, process id in .build/ci-server/pid)
# The first time it installs and seeds Mealie in .build/mealie-server (needs uv). GitHub caches that folder, and each start
# takes a fresh copy of the seeded data. Delete the folder after changing the version or the seeding.
set -eu
cd "$(dirname "$0")/.."
version=v3.33.0 port=${1:-9925} url=http://localhost:${1:-9925}
server=$PWD/.build/mealie-server data=$PWD/.build/ci-server

start() {
  PRODUCTION=true DATA_DIR=$data API_HOST=127.0.0.1 API_PORT=$port BASE_URL=$url nohup "$server/src/.venv/bin/mealie" >"$data/log" 2>&1 &
  echo $! >"$data/pid"
  curl -s -o /dev/null --retry 120 --retry-delay 1 --retry-all-errors "$url/api/app/about" || { tail -40 "$data/log"; exit 1; }
}

rm -rf "$data"
if [ ! -d "$server/seeded" ]; then
  rm -rf "$server"; mkdir -p "$data"
  git -c advice.detachedHead=false clone -q --depth 1 --branch "$version" https://github.com/mealie-recipes/mealie.git "$server/src"
  UV_PYTHON_INSTALL_DIR=$server/python uv sync -q --project "$server/src" --frozen --no-dev --managed-python
  rm -rf "$server/src/.git" "$server/src/frontend" "$server/src/docs"
  start
  python3 scripts/seed_dev_server.py --url "$url"
  # Stopped before copying, so that the database is complete.
  pid=$(cat "$data/pid"); kill "$pid"; while kill -0 "$pid" 2>/dev/null; do sleep 0.2; done
  rm "$data/pid" "$data/log"; mv "$data" "$server/seeded"
fi
cp -R "$server/seeded" "$data"
start
