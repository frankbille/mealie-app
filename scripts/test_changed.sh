#!/bin/sh
# Runs the tests that cover what changed since main, as long as they are few. The pull request runs everything.
# Usage: scripts/test_changed.sh [simulator-udid]   (without a simulator, it only names the UI tests)
set -eu
cd "$(dirname "$0")/.."
limit=6 package="" strings="" ui="" wide=""
base=$(git merge-base origin/main HEAD)
files=$({ git diff --name-only "$base"; git ls-files --others --exclude-standard; } | sort -u)
for file in $files; do
  case $file in Packages/*) package=1;; *.xcstrings) strings=1;; esac
  case $file in
    UITests/UITestCase.swift) wide=1;;
    UITests/*Tests.swift) ui="$ui $(basename "$file" .swift)";;
    *.xcstrings) ui="$ui DanishTests";;
    App/Sources/Cooking/MadeFeedback.swift) ui="$ui MadeTests";;
    App/Sources/Cooking/*|TimerWidget/*) ui="$ui CookingTests";;
    App/Sources/Library/*) ui="$ui LibraryTests";;
    App/Sources/Recipe/RecipeSharing.swift) ui="$ui ShareTests";;
    App/Sources/Recipe/StepImageView.swift|App/Sources/Recipe/MarkdownView.swift) ui="$ui StepImageTests";;
    App/Sources/Recipe/RecipeHeader.swift) ui="$ui MadeTests JourneyTests LibraryTests";;
    App/Sources/Recipe/*) ui="$ui JourneyTests LibraryTests";;
    App/Sources/Settings/*|App/Sources/Shared/AppAppearance.swift) ui="$ui AppearanceTests";;
    App/Sources/SignIn/*|*/MealieKit/Auth/*) ui="$ui SignInTests";;
    App/*|project.yml|*/MealieKit/Sources/*) wide=1;;
  esac
done
status=0
if [ -n "$package" ]; then
  mkdir -p .build; swift test --package-path Packages/MealieKit >.build/package.log 2>&1 || status=1
  grep -E "error:|✘|Test run with" .build/package.log || true
fi
[ -z "$strings" ] || scripts/check_strings.sh || status=1
[ -z "$wide" ] || echo "Some changes reach the whole app: let a draft pull request run all UI tests."
ui=$(for class in $ui; do [ ! -f "UITests/$class.swift" ] || echo "$class"; done | sort -u)
[ -n "$ui" ] || exit $status
count=$(for class in $ui; do grep "func test" "UITests/$class.swift"; done | wc -l | tr -d ' ')
echo "Relevant UI tests ($count):" $ui
if [ "$count" -gt "$limit" ]; then echo "Too many to run here: push a draft pull request, or name a single one with scripts/ui_test.sh."
elif [ $# -eq 0 ]; then echo "Pass a simulator to run them."
else scripts/bt.sh "$1" && scripts/ui_test.sh "$1" changed $ui || status=1; fi
exit $status
