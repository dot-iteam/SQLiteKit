#!/bin/sh
# Build the opt-in library and run the public API suite as an Embedded executable.
set -eu
cd "$(dirname "$0")/.."

target_info=$(swiftc -print-target-info)
resource_path=$(printf '%s\n' "$target_info" | sed -n 's/.*"runtimeResourcePath"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
target_triple=$(printf '%s\n' "$target_info" | sed -n 's/.*"moduleTriple"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
embedded_lib="${SWIFT_EMBEDDED_LIB:-$resource_path/embedded/$target_triple}"
if [ ! -f "$embedded_lib/libswiftUnicodeDataTables.a" ]; then
    echo "Missing Embedded Unicode tables at $embedded_lib" >&2
    echo "Select a Swift toolchain with Embedded Swift support for $target_triple." >&2
    exit 1
fi

case "$(uname -s)" in
    Darwin)
        linker_flag=-dead_strip_dylibs
        set --
        ;;
    Linux)
        linker_flag=--as-needed
        # SwiftBuild's Linux executable link currently adds full Swift image registration.
        # The native build system preserves the Embedded Swift driver's linker behavior.
        set -- --build-system native
        ;;
    *) echo "Unsupported test host: $(uname -s)" >&2; exit 1 ;;
esac

swift --version
for configuration in debug release; do
    swift build --traits Embedded -c "$configuration"
    swift run "$@" --package-path Tests/EmbeddedSmoke \
        --scratch-path "$PWD/.build/embedded-smoke" -c "$configuration" \
        -Xlinker -L -Xlinker "$embedded_lib" \
        -Xlinker "$linker_flag" EmbeddedSmoke
    bin_path=$(swift build "$@" --package-path Tests/EmbeddedSmoke \
        --scratch-path "$PWD/.build/embedded-smoke" -c "$configuration" --show-bin-path)
    case "$(uname -s)" in
        Darwin) dependencies=$(otool -L "$bin_path/EmbeddedSmoke") ;;
        Linux) dependencies=$(ldd "$bin_path/EmbeddedSmoke") ;;
    esac
    printf '%s\n' "$dependencies"
    if printf '%s\n' "$dependencies" | grep -Eq 'libswift|libFoundation|Foundation.framework|libobjc'; then
        echo "Unexpected full Swift or Foundation runtime dependency in Embedded executable" >&2
        exit 1
    fi
done
