#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/engine.sh
mkdir -p .build/bench
variants=(swift optimized rust)
runner=Benchmarks/run.mjs
if [[ "${1:-}" == "--full" ]]; then
    shift
    variants=(optimized rust)
    runner=Benchmarks/full.mjs
fi
for variant in "${variants[@]}"; do
    engine_options "$variant"
    flags=()
    case "$variant" in
        swift) flags+=(-DSWIFT_BASELINE) ;;
        rust) flags+=(-DRUST_ENGINE -I Rust/Bridge Rust/target/release/liblimpiamac_engine.a) ;;
    esac
    swiftc -O -whole-module-optimization -DDISK_BENCHMARK -target "$(uname -m)-apple-macosx26.0" \
        Sources/LimpiaMacCore/*.swift Benchmarks/*.swift ${flags[@]+"${flags[@]}"} -o ".build/bench/$variant"
done
node "$runner" "$@"
