#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/engine.sh
MACOSX_DEPLOYMENT_TARGET=26.0 cargo test --release --locked --manifest-path Rust/Cargo.toml
for variant in rust swift optimized; do
    engine_options "$variant"
    printf '\nMotor: %s\n' "$variant"
    swift test -c release "${SWIFT_OPTIONS[@]}"
done
