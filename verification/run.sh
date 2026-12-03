#!/bin/sh
set -eu
cd "$(dirname "$0")/.."

if [ -x .toolchain/iverilog/bin/iverilog ]; then
    export PATH="$PWD/.toolchain/iverilog/bin:$PATH"
    export IVERILOG_LIB="$PWD/.toolchain/iverilog/lib/ivl"
fi
if [ -x .toolchain/ghdl/bin/ghdl ]; then
    export PATH="$PWD/.toolchain/ghdl/bin:$PATH"
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
for name in snapshot_slot virtual_snapshot_slot; do
    "${CC:-cc}" -std=c11 -Wall -Wextra -Werror \
        -Imcu/components/snapshot "mcu/tests/${name}_test.c" \
        mcu/components/snapshot/slot.c -o "$tmp/$name"
    "$tmp/$name"
done

for name in fpga_rx_framing snapshot_menu snapshot_files snapshot_import snapshot_transport rom_catalog; do
    python3 -B "mcu/tests/${name}_test.py"
done
if [ -n "${IDF_PATH:-}" ]; then
    python3 -B mcu/tests/rom_unicode_test.py
fi
sh mcu/tests/run_virtual_cart_host.sh
python3 -B diagnostics/d7S3.2/check_mapper_snapshot_rom.py
python3 -B fpga/tests/run_snapshot.py
