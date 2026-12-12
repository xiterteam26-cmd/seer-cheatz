#!/usr/bin/env bash
# Local build helper.
#   Linux : install Theos (https://theos.dev/docs/installation-linux) and run ./build.sh
#   macOS : install Theos + iOS SDK, then ./build.sh
set -euo pipefail

if [ -z "${THEOS:-}" ]; then
  echo "THEOS is not set. Export it first, e.g.: export THEOS=\$HOME/theos"
  exit 1
fi

make clean || true
make FINALPACKAGE=1

echo
echo "Built dylibs:"
find .theos -name '*.dylib' -print | while read -r f; do
  echo "  $(basename "$f")   ->  $f"
done
