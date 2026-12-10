#!/bin/sh
# Xcode Cloud runs this right after cloning. The .xcodeproj isn't in git (it is
# generated from project.yml), so generate it before Xcode Cloud looks for it.
set -e
cd "$CI_PRIMARY_REPOSITORY_PATH"
if ! command -v xcodegen >/dev/null 2>&1; then
  brew install xcodegen
fi
xcodegen generate
