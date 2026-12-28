#!/bin/sh
# Tells "Purist Dev" which test Obsidian to use. The app checks all three again and refuses anything real.
#   scripts/configure-dev.sh            test-vault
#   source scripts/synthetic-env.sh && scripts/configure-dev.sh      the synthetic vault
set -eu
plugin=${PURIST_PLUGIN_REPO:-$HOME/Developer/Purist---Obsidian-Tasks}
folder="$HOME/Library/Application Support/com.nathanstandage.purist.dev"
mkdir -p "$folder"
chmod 700 "$folder"
/usr/bin/python3 - "$folder/dev-instance.json" "${PURIST_TEST_HOME:-$HOME/.purist-test-home}" "${PURIST_TEST_PROFILE:-$plugin/.obsidian-test-profile}" "${PURIST_TEST_VAULT:-$plugin/test-vault}" <<'PY'
import json, sys
json.dump({"home": sys.argv[2], "profile": sys.argv[3], "vault": sys.argv[4]}, open(sys.argv[1], "w"), indent=2)
PY
cat "$folder/dev-instance.json"; echo
