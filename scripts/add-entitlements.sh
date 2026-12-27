#!/bin/zsh
# Gives an archive that was built without signing its entitlements, so the export knows what to ask Apple for.
# add-entitlements.sh <archive> <team> <bundle id>
set -euo pipefail
cd "$(dirname "$0")/.."
app=$1/Products/Applications/Foretop.app team=$2 id=$3
work=$(mktemp -d)
sign() {
  sed -e "s/\$(AppIdentifierPrefix)/$team./g" -e "s/\$(APP_BUNDLE_ID)/$id/g" $2 > $work/entitlements.plist
  plutil -insert application-identifier -string $team.$3 $work/entitlements.plist
  plutil -insert 'com\.apple\.developer\.team-identifier' -string $team $work/entitlements.plist
  codesign --force --sign - --entitlements $work/entitlements.plist --generate-entitlement-der $1
}
for framework in $app/Frameworks/*.framework(N); do codesign --force --sign - $framework; done
sign $app/PlugIns/NotificationService.appex NotificationService/NotificationService.entitlements $id.notifications
sign $app Foretop/Foretop.entitlements $id
codesign --verify --deep --strict $app
