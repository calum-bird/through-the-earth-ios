#!/bin/sh
# Xcode Cloud runs this straight after cloning. The Xcode project is not kept in the repository
# (XcodeGen builds it from project.yml), so it has to be generated before the build can start.
set -e

cd "$CI_PRIMARY_REPOSITORY_PATH"

# Signing is kept out of the repository too; Xcode Cloud supplies the team it is building for.
if [ -n "$CI_TEAM_ID" ]; then
    echo "DEVELOPMENT_TEAM = $CI_TEAM_ID" > Signing.local.xcconfig
fi

HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1 brew install xcodegen
xcodegen generate
