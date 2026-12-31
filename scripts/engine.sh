#!/bin/bash
# Source from build/benchmark scripts after changing to the repository root.
engine_options() {
    local variant="$1"
    export CLANG_MODULE_CACHE_PATH="$PWD/.build/ModuleCache"
    export SWIFTPM_MODULECACHE_OVERRIDE="$CLANG_MODULE_CACHE_PATH"
    SCRATCH_PATH="$PWD/.build/$variant"
    SWIFT_OPTIONS=(--disable-sandbox --scratch-path "$SCRATCH_PATH"
        --cache-path "$PWD/.build/cache" --config-path "$PWD/.build/config"
        --security-path "$PWD/.build/security")
    unset LIMPIAMAC_RUST
    case "$variant" in
        swift) SWIFT_OPTIONS+=(-Xswiftc -DSWIFT_BASELINE) ;;
        optimized) ;;
        rust)
            export LIMPIAMAC_RUST=1
            MACOSX_DEPLOYMENT_TARGET=26.0 cargo build --release --locked --manifest-path Rust/Cargo.toml
            SWIFT_OPTIONS+=(-Xswiftc -DRUST_ENGINE -Xswiftc -I -Xswiftc "$PWD/Rust/Bridge"
                -Xlinker "$PWD/Rust/target/release/liblimpiamac_engine.a")
            ;;
        *) echo "Motor desconocido: $variant" >&2; return 1 ;;
    esac
}
