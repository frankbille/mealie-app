#!/bin/sh
# Runs the tests that cover what changed since main. The pull request runs everything.
# Usage: scripts/test_changed.sh [simulator-udid]   (without a simulator, it leaves out the smoke tests)
set -eu
cd "$(dirname "$0")/.."
package="" strings="" app="" status=0
base=$(git merge-base origin/main HEAD)
files=$({ git diff --name-only "$base"; git ls-files --others --exclude-standard; } | sort -u)
for file in $files; do
  case $file in Packages/*|App/Logic/*) package=1;; esac
  case $file in *.xcstrings) strings=1;; esac
  case $file in App/*|TimerWidget/*|UITests/*|project.yml|Packages/*/Sources/*) app=1;; esac
done
if [ -n "$package" ]; then
  mkdir -p .build; swift test --package-path Packages/MealieKit >.build/package.log 2>&1 || status=1
  grep -E "error:|✘|Test run with" .build/package.log || true
fi
[ -z "$strings" ] || scripts/check_strings.sh || status=1
[ -n "$app" ] || exit $status
if [ $# -eq 0 ]; then echo "The app changed: pass a simulator to run the smoke tests."
else scripts/bt.sh "$1" && scripts/ui_test.sh "$1" changed || status=1; fi
exit $status
