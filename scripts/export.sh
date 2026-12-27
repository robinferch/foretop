#!/bin/zsh
# Signs build/Foretop.xcarchive for the App Store and saves or uploads it. Used by the TestFlight workflow.
# export.sh <export|upload> <folder>    needs TEAM, KEY_ID, ISSUER_ID and KEY_FILE
set -euo pipefail
cd "$(dirname "$0")/.."
options=$(mktemp -d)/options.plist
plutil -create xml1 $options
plutil -insert method -string app-store-connect $options
plutil -insert destination -string $1 $options
plutil -insert signingStyle -string automatic $options
plutil -insert teamID -string $TEAM $options
plutil -insert manageAppVersionAndBuildNumber -bool false $options
xcodebuild -exportArchive -archivePath build/Foretop.xcarchive -exportPath $2 -exportOptionsPlist $options \
  -allowProvisioningUpdates -authenticationKeyPath ${KEY_FILE:A} -authenticationKeyID $KEY_ID -authenticationKeyIssuerID $ISSUER_ID
