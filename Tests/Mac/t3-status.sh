#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
xcrun swiftc -DAISCREEN_TEST -parse-as-library Sources/{T3Status,Events,SessionDisplay,Frame}.swift Tests/Mac/T3StatusTests.swift -o "$tmp/test"
"$tmp/test" "$@"

if [[ $# == 0 ]]; then
    export AISCREEN_TEST_INBOX="$tmp/bridge"
    printf '%s\n' '{"provider":"OpenAI","id":"local-harness-root","state":"work","caption":"Running tests"}' | "$tmp/test" --agent-event
    printf '%s\n' '{"provider":"OpenAI","id":"local-harness-child","parent_id":"local-harness-root","state":"work","caption":"synthetic private text"}' | "$tmp/test" --agent-event
    if rg -q 'local-harness|synthetic private text' "$AISCREEN_TEST_INBOX"; then
        printf '%s\n' 'Harness identifier or unapproved caption leaked.' >&2
        exit 1
    fi
    "$tmp/test" --read-bridge
fi
