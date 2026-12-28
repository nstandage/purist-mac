#!/bin/sh
# Build and show only the errors and warnings. Fails when the build does.
cd "$(dirname "$0")/.."; mkdir -p .build
if scripts/build.sh "$@" > .build/log 2>&1; then status=0; else status=1; fi
grep -E "(error|warning):|FAILED" .build/log | grep -v appintents | sort -u | head -${LINES_MAX:-40}
[ $status = 0 ] && tail -1 .build/log; exit $status
