#!/bin/zsh
# Adds new text from the last build to the string catalog and fails if any of it has no German translation.
# check-translations.sh <derived data folder>
set -euo pipefail
cd "$(dirname "$0")/.."
catalog=Foretop/Resources/Localizable.xcstrings
xcrun xcstringstool sync $catalog --stringsdata $1/Build/Intermediates.noindex/Foretop.build/Debug-iphonesimulator/Foretop.build/Objects-normal/*/*.stringsdata
python3 - $catalog Foretop/Resources/Settings.xcstrings <<'P'
import json, sys
missing = [f"{path}: {text}" for path in sys.argv[1:] for text, entry in json.load(open(path))["strings"].items()
           if entry.get("shouldTranslate", True) and "de" not in entry.get("localizations", {})]
sys.exit("No German translation:\n" + "\n".join(missing) if missing else 0)
P
