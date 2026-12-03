/******************************************************************************
Copyright 2022 GOWIN SEMICONDUCTOR CORPORATION

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

The Software is used with products manufacturered by GOWIN Semconductor only
unless otherwise authorized by GOWIN Semiconductor.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
******************************************************************************/
// The controller fetches Device, Qualifier and the two speed-specific
// configurations by address. Other-speed requests report the opposite speed.
module usb_cdc_desc #(
    parameter [15:0] VENDORID = 16'h374e,
    parameter [15:0] PRODUCTID = 16'h013f,
    parameter [15:0] VERSIONBCD = 16'h0201,
    parameter HSSUPPORT = 1,
    parameter SELFPOWERED = 0
)(
    input CLK,
    input RESET,
    input [7:0] playerNum,
    input high_speed,
    input [15:0] i_descrom_raddr,
    output reg [7:0] o_descrom_rdat,
    output [15:0] o_desc_dev_addr,
    output [15:0] o_desc_dev_len,
    output [15:0] o_desc_qual_addr,
    output [15:0] o_desc_qual_len,
    output [15:0] o_desc_fscfg_addr,
    output [15:0] o_desc_fscfg_len,
    output [15:0] o_desc_hscfg_addr,
    output [15:0] o_desc_hscfg_len,
    output [15:0] o_desc_oscfg_addr,
    output [15:0] o_desc_strlang_addr,
    output [15:0] o_desc_strvendor_addr,
    output [15:0] o_desc_strvendor_len,
    output [15:0] o_desc_strproduct_addr,
    output [15:0] o_desc_strproduct_len,
    output [15:0] o_desc_strserial_addr,
    output [15:0] o_desc_strserial_len,
    output o_descrom_have_strings
);
    localparam [15:0] DEVICE_ADDR = 0, DEVICE_LEN = 18;
    localparam [15:0] QUALIFIER_ADDR = 20, QUALIFIER_LEN = 10;
    localparam [15:0] CONFIG_LEN = 75;
    localparam [15:0] FS_ADDR = 32, HS_ADDR = FS_ADDR + CONFIG_LEN;
    localparam [15:0] OTHER_ADDR = HS_ADDR + CONFIG_LEN;
    localparam [15:0] LANG_ADDR = OTHER_ADDR + CONFIG_LEN;
    localparam [15:0] VENDOR_ADDR = LANG_ADDR + 4, VENDOR_LEN = 18;
    localparam [15:0] PRODUCT_ADDR = VENDOR_ADDR + VENDOR_LEN, PRODUCT_LEN = 44;
    localparam [15:0] SERIAL_ADDR = PRODUCT_ADDR + PRODUCT_LEN, SERIAL_LEN = 20;
    localparam [63:0] VENDOR_STRING = "ModRetro";
    localparam [167:0] PRODUCT_STRING = "Chromatic - Player XX";
    localparam [71:0] SERIAL_STRING = "012345678";
    localparam [7:0] USB_MAJOR = HSSUPPORT ? 8'h02 : 8'h01;
    localparam [7:0] USB_MINOR = HSSUPPORT ? 8'h00 : 8'h10;
    localparam [7:0] USB_ATTRIBUTES = SELFPOWERED ? 8'hc0 : 8'h80;
    localparam [DEVICE_LEN*8-1:0] DEVICE = {
        8'h12, 8'h01, USB_MINOR, USB_MAJOR, 8'hef, 8'h02, 8'h01, 8'h40,
        VENDORID[7:0], VENDORID[15:8], 8'h00, PRODUCTID[15:8],
        VERSIONBCD[7:0], VERSIONBCD[15:8], 8'h01, 8'h02, 8'h03, 8'h01
    };
    localparam [QUALIFIER_LEN*8-1:0] QUALIFIER = 80'h0a060002ef0201400100;
    localparam [CONFIG_LEN*8-1:0] FS_CONFIG = {
        8'h09, 8'h02, CONFIG_LEN[7:0], CONFIG_LEN[15:8], 8'h02,
        8'h01, 8'h00, USB_ATTRIBUTES, 8'hfa,
        64'h080b000202020000, // Interface association, CDC control + data.
        72'h090400000102020000, // CDC ACM control at interface 0.
        40'h0524002001, // CDC header, version 1.20.
        40'h0524060001, // Union associates control 0 with data 1.
        40'h0524010301, // Call management points to data interface 1.
        32'h04240202, // ACM supports line coding and control-line state.
        56'h07058403080008, // Interrupt IN notification endpoint.
        72'h09040100020a000000, // CDC data interface 1.
        56'h07058302400000, // Bulk IN, 64 bytes on full speed.
        56'h07050302400000 // Bulk OUT, can carry ESP32 ROM loader UART.
    };

    assign o_desc_dev_addr = DEVICE_ADDR;
    assign o_desc_dev_len = DEVICE_LEN;
    assign o_desc_qual_addr = QUALIFIER_ADDR;
    assign o_desc_qual_len = HSSUPPORT ? QUALIFIER_LEN : 16'd0;
    assign o_desc_fscfg_addr = FS_ADDR;
    assign o_desc_fscfg_len = CONFIG_LEN;
    assign o_desc_hscfg_addr = HS_ADDR;
    assign o_desc_hscfg_len = HSSUPPORT ? CONFIG_LEN : 16'd0;
    assign o_desc_oscfg_addr = OTHER_ADDR;
    assign o_desc_strlang_addr = LANG_ADDR;
    assign o_desc_strvendor_addr = VENDOR_ADDR;
    assign o_desc_strvendor_len = VENDOR_LEN;
    assign o_desc_strproduct_addr = PRODUCT_ADDR;
    assign o_desc_strproduct_len = PRODUCT_LEN;
    assign o_desc_strserial_addr = SERIAL_ADDR;
    assign o_desc_strserial_len = SERIAL_LEN;
    assign o_descrom_have_strings = 1'b1;

    // Player PID follows the stock USB serial discovery convention.
    reg [7:0] player;
    always @(posedge CLK or posedge RESET)
        if (RESET) player <= 8'd0;
        else player <= playerNum;

    wire [15:0] address = i_descrom_raddr;
    wire is_other = address >= OTHER_ADDR;
    wire is_hs = is_other ? !high_speed : address >= HS_ADDR;
    wire [6:0] cfg_offset = is_other ? address - OTHER_ADDR :
                            is_hs ? address - HS_ADDR : address - FS_ADDR;
    wire [4:0] qualifier_index = QUALIFIER_ADDR + QUALIFIER_LEN - 1 - address;
    wire [5:0] vendor_offset = address - VENDOR_ADDR;
    wire [5:0] product_offset = address - PRODUCT_ADDR;
    wire [5:0] serial_offset = address - SERIAL_ADDR;
    function [7:0] hex_digit(input [3:0] digit);
        hex_digit = digit > 4'd9 ? 8'h37 + digit : 8'h30 + digit;
    endfunction

    always @* begin
        o_descrom_rdat = 8'd0;
        if (address < DEVICE_LEN) begin
            o_descrom_rdat = address == 10 ? player : DEVICE[(DEVICE_LEN-1-address[4:0])*8 +: 8];
        end else if (address >= QUALIFIER_ADDR && address < QUALIFIER_ADDR + QUALIFIER_LEN) begin
            o_descrom_rdat = QUALIFIER[qualifier_index*8 +: 8];
        end else if (address >= FS_ADDR && address < LANG_ADDR) begin
            case (cfg_offset)
                1: o_descrom_rdat = is_other ? 8'h07 : 8'h02;
                51: o_descrom_rdat = is_hs ? 8'd7 : 8'd8; // 8 ms interrupt interval.
                65, 72: o_descrom_rdat = is_hs ? 8'd0 : 8'd64;
                66, 73: o_descrom_rdat = is_hs ? 8'd2 : 8'd0;
                default: o_descrom_rdat = FS_CONFIG[(CONFIG_LEN-1-cfg_offset)*8 +: 8];
            endcase
        end else if (address >= LANG_ADDR && address < VENDOR_ADDR) begin
            case (address - LANG_ADDR)
                0: o_descrom_rdat = 8'h04;
                1: o_descrom_rdat = 8'h03;
                2: o_descrom_rdat = 8'h09;
                3: o_descrom_rdat = 8'h04;
            endcase
        end else if (address >= VENDOR_ADDR && address < PRODUCT_ADDR) begin
            if (vendor_offset == 0) o_descrom_rdat = VENDOR_LEN[7:0];
            else if (vendor_offset == 1) o_descrom_rdat = 8'h03;
            else if (!vendor_offset[0]) o_descrom_rdat = VENDOR_STRING[(8-vendor_offset[5:1])*8 +: 8];
        end else if (address >= PRODUCT_ADDR && address < SERIAL_ADDR) begin
            if (product_offset == 0) o_descrom_rdat = PRODUCT_LEN[7:0];
            else if (product_offset == 1) o_descrom_rdat = 8'h03;
            else if (product_offset == 40) o_descrom_rdat = hex_digit(player[7:4]);
            else if (product_offset == 42) o_descrom_rdat = hex_digit(player[3:0]);
            else if (!product_offset[0]) o_descrom_rdat = PRODUCT_STRING[(21-product_offset[5:1])*8 +: 8];
        end else if (address >= SERIAL_ADDR && address < SERIAL_ADDR + SERIAL_LEN) begin
            if (serial_offset == 0) o_descrom_rdat = SERIAL_LEN[7:0];
            else if (serial_offset == 1) o_descrom_rdat = 8'h03;
            else if (!serial_offset[0]) o_descrom_rdat = SERIAL_STRING[(9-serial_offset[5:1])*8 +: 8];
        end
    end
endmodule
