#!/usr/bin/env python3
"""Exercise USB CDC descriptors and control requests without a physical device."""
import os
from pathlib import Path
import re
import subprocess
import tempfile

usb = Path(__file__).resolve().parents[1] / "esp32t/src/rtl/USB/USBUVCUART"
source = (usb / "usbuvcuart_top.v").read_text()
control = re.search(r"^module ctrl_uart\b.*?^endmodule\b", source, re.M | re.S).group()

TESTBENCH = r"""
module tb;
    reg clk = 0, reset = 0, high_speed = 0;
    always #5 clk = ~clk;
    reg [7:0] player = 8'd8;
    reg [15:0] address = 0;
    wire [7:0] value;
    wire [15:0] dev, dev_len, qual, qual_len, fs, fs_len, hs, hs_len, other;
    wire [15:0] product, product_len;
    usb_cdc_desc descriptors (
        .CLK(clk), .RESET(reset), .playerNum(player), .high_speed(high_speed),
        .i_descrom_raddr(address), .o_descrom_rdat(value),
        .o_desc_dev_addr(dev), .o_desc_dev_len(dev_len),
        .o_desc_qual_addr(qual), .o_desc_qual_len(qual_len),
        .o_desc_fscfg_addr(fs), .o_desc_fscfg_len(fs_len),
        .o_desc_hscfg_addr(hs), .o_desc_hscfg_len(hs_len),
        .o_desc_oscfg_addr(other), .o_desc_strproduct_addr(product),
        .o_desc_strproduct_len(product_len)
    );

    reg [15:0] control_iface = 0, wvalue = 0, wlength = 0, offset = 0;
    reg [7:0] request_type = 0, request = 0, rx_data = 0;
    reg header_ready = 0, rxact = 0, rxval = 0, txpop = 0;
    wire valid;
    wire [11:0] txlen;
    wire [7:0] txdata;
    wire [1:0] dtr_rts;
    wire [31:0] baud;
    wire [7:0] stop_bits, parity, data_bits;
    ctrl_uart uart (
        .RESET_IN(reset), .pClk(clk), .header_ready(header_ready),
        .bmRequestType(request_type), .bRequest(request), .wValue(wvalue),
        .wIndex(control_iface), .wLength(wlength), .cdata_ofs(offset),
        .usb_rxdat(rx_data), .usb_rxact(rxact), .usb_rxval(rxval),
        .usb_txpop(txpop), .usb_txval(valid), .usb_txdat_len(txlen),
        .usb_txdat(txdata), .s_ctl_sig(dtr_rts), .s_dte1_rate(baud),
        .s_char1_format(stop_bits), .s_parity1_type(parity), .s_data1_bits(data_bits)
    );

    task dump(input string name, input [15:0] base, input [15:0] length);
        $write("%s:", name);
        for (integer i = 0; i < length; i = i + 1) begin
            address = base + i;
            #1 $write(" %02x", value);
        end
        $display("");
    endtask

    task line_byte(input [15:0] index, input [7:0] data);
        @(negedge clk) offset = index;
        rx_data = data;
        rxact = 1'b1;
        rxval = 1'b1;
    endtask

    initial begin
        #1 reset = 1;
        @(negedge clk) reset = 0;
        repeat (2) @(negedge clk);
        dump("device", dev, dev_len);
        dump("qualifier", qual, qual_len);
        dump("full", fs, fs_len);
        dump("high", hs, hs_len);
        dump("other_while_full", other, fs_len);
        high_speed = 1;
        dump("other_while_high", other, hs_len);
        dump("product", product, product_len);
        if (baud != 115200 || data_bits != 8 || dtr_rts != 0) $fatal(1, "default UART");

        @(negedge clk) header_ready = 1;
        control_iface = 2;
        request_type = 8'h21;
        request = 8'h22;
        wvalue = 16'h0003;
        @(negedge clk);
        if (dtr_rts != 0) $fatal(1, "old interface is still active");
        control_iface = 0;
        wvalue = 16'h0001;
        @(negedge clk);
        if (dtr_rts != 1) $fatal(1, "DTR did not assert on interface zero");
        wvalue = 16'h0002;
        @(negedge clk);
        if (dtr_rts != 2) $fatal(1, "RTS did not assert on interface zero");

        request = 8'h20;
        wlength = 7;
        line_byte(0, 0);
        line_byte(1, 8'h08);
        line_byte(2, 8'h07);
        line_byte(3, 0);
        line_byte(4, 0);
        line_byte(5, 0);
        line_byte(6, 8);
        @(negedge clk) rxact = 0;
        rxval = 0;
        if (baud != 460800 || stop_bits != 0 || parity != 0 || data_bits != 8)
            $fatal(1, "SET_LINE_CODING did not set esptool baud");
        request_type = 8'ha1;
        request = 8'h21;
        offset = 0;
        @(negedge clk);
        if (valid != 1 || txlen != 7 || txdata != 0) $fatal(1, "GET_LINE_CODING response");
        txpop = 1;
        @(negedge clk);
        if (txdata != 8'h08) $fatal(1, "GET_LINE_CODING baud byte");
        $finish;
    end
endmodule
"""


def verify_config(data, descriptor_type, packet_size, interval):
    assert list(data[:9]) == [9, descriptor_type, 75, 0, 2, 1, 0, 128, 250]
    interfaces = {}
    endpoints = {}
    current = None
    offset = 9
    while offset < len(data):
        length, kind = data[offset:offset + 2]
        assert length >= 2 and offset + length <= len(data)
        descriptor = data[offset:offset + length]
        if kind == 4:
            current = descriptor[2]
            assert current not in interfaces and descriptor[3] == 0
            interfaces[current] = (descriptor[4], descriptor[5], descriptor[6])
        if kind == 5:
            endpoints[descriptor[2]] = (current, descriptor[3],
                                       int.from_bytes(descriptor[4:6], "little"), descriptor[6])
        if kind == 11:
            assert list(descriptor[2:6]) == [0, 2, 2, 2]
        if kind == 0x24 and descriptor[2] == 6:
            assert list(descriptor[3:5]) == [0, 1]
        offset += length
    assert offset == len(data) == 75
    assert interfaces == {0: (1, 2, 2), 1: (2, 10, 0)}
    assert endpoints == {0x84: (0, 3, 8, interval),
                         0x83: (1, 2, packet_size, 0), 0x03: (1, 2, packet_size, 0)}


with tempfile.TemporaryDirectory() as tmp:
    test = Path(tmp) / "tb.sv"
    test.write_text((usb / "usb_video/uart_defs.v").read_text() + "\n" + control + "\n" + TESTBENCH)
    library = os.environ.get("IVERILOG_LIB")
    ivl = ["iverilog"] + (["-B", library] if library else [])
    vvp = ["vvp"] + (["-M", library] if library else [])
    subprocess.run(ivl + ["-g2012", "-s", "tb", "-o", "model", str(test),
                           str(usb / "usb_video/usb_descriptor_cdc.v")], cwd=tmp, check=True)
    out = subprocess.check_output(vvp + ["model"], cwd=tmp, text=True)
    raw = dict(line.split(":", 1) for line in out.splitlines() if re.match(r"^[a-z_]+:", line))
    data = {name: bytes.fromhex(value) for name, value in raw.items()}
    assert data["device"][8:14] == bytes.fromhex("4e 37 08 01 01 02")
    assert data["qualifier"][8] == 1
    verify_config(data["full"], 2, 64, 8)
    verify_config(data["high"], 2, 512, 7)
    verify_config(data["other_while_full"], 7, 512, 7)
    verify_config(data["other_while_high"], 7, 64, 8)
    assert data["product"][2:].decode("utf-16le") == "Chromatic - Player 08"

print("PASS CDC descriptor layouts, original USB identity, ESP32 DTR/RTS and UART line coding")
