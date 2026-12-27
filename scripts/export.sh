#!/bin/zsh
# Signs build/Foretop.xcarchive for the App Store and saves or uploads it. Used by the TestFlight workflow.
# export.sh <export|upload> <folder>    needs TEAM, KEY_ID, ISSUER_ID and KEY_FILE
set -euo pipefail
cd "$(dirname "$0")/.."
settings=$(mktemp -d)/options.plist
plutil -create xml1 $settings
plutil -insert method -string app-store-connect $settings
plutil -insert destination -string $1 $settings
plutil -insert signingStyle -string automatic $settings
plutil -insert teamID -string $TEAM $settings
plutil -insert manageAppVersionAndBuildNumber -bool false $settings
xcodebuild -exportArchive -archivePath build/Foretop.xcarchive -exportPath $2 -exportOptionsPlist $settings \
  -allowProvisioningUpdates -authenticationKeyPath ${KEY_FILE:A} -authenticationKeyID $KEY_ID -authenticationKeyIssuerID $ISSUER_ID
