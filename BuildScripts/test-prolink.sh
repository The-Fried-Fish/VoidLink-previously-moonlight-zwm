#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
sources=VoidLink/ProLink
tests=BuildScripts/ProLinkTests
scratch="$(mktemp -d)"
trap 'rm -f "$scratch/test"; rmdir "$scratch"' EXIT

for suite in JoyLab Handshake ProInput Feedback; do
  xcrun swiftc -D JOY_TEST -swift-version 5 -parse-as-library \
    "$sources"/PL{Protocol,Handshake,Discovery,JoyRouting,ProInput,Feedback}.swift \
    "$tests/${suite}Tests.swift" -o "$scratch/test"
  "$scratch/test"
done

xcrun swiftc -swift-version 5 -parse-as-library \
  "$sources"/PL{Protocol,Handshake,JoyRouting,ProInput,ProLinkBridge,Feedback}.swift \
  "$tests/BridgeTests.swift" -o "$scratch/test"
"$scratch/test"
