#!/bin/sh
set -eu

mcu_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
test_dir="$mcu_dir/tests/host"
build_dir=$(mktemp -d "${TMPDIR:-/tmp}/chromatic-host.XXXXXX")
trap 'rm -rf -- "$build_dir"' EXIT

case "$(uname -s)" in
    Darwin)
        platform_flags='-D_DARWIN_C_SOURCE'
        linker_flag='-Wl,-dead_strip'
        ;;
    *)
        platform_flags='-D_POSIX_C_SOURCE=200809L'
        linker_flag='-Wl,--gc-sections'
        ;;
esac

compile_test() {
    name=$1
    source=$2
    "${CC:-cc}" -std=c11 "$platform_flags" \
        -ffunction-sections -fdata-sections "$linker_flag" \
        -I"$test_dir/stubs" -I"$mcu_dir/main" \
        -I"$mcu_dir/components/snapshot" \
        "$test_dir/virtual_${name}_test.c" "$mcu_dir/main/$source" \
        -o "$build_dir/$name"
}

compile_test geometry cart_mapper.c
compile_test transition cart_rtc.c

"$build_dir/geometry" rom
"$build_dir/geometry" ram
"$build_dir/geometry" paths
"$build_dir/transition"
