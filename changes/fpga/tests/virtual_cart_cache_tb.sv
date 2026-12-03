`timescale 1ns/1ps
module virtual_cart_cache_tb;
    localparam [22:0] ROM_BASE = 23'h080000, SAVE_BASE = 23'h480000;
    reg hclk = 0, xclk = 0, qclk = 0;
    always #30 hclk = ~hclk;
    always #7 xclk = ~xclk;
    always #13 qclk = ~qclk;
    reg reset = 1, enable = 0, quiesced = 0, access = 0, write = 0, ram = 0;
    reg [22:0] address = 0;
    reg [7:0] din = 0;
    wire [7:0] dout, qdata;
    wire ready, dirty, initialized;
    reg next_word = 0, done = 0, valid = 0;
    reg [15:0] memory_input = 0;
    wire request, read;
    wire [22:0] destination;
    wire [15:0] memory_output;
    wire [10:0] length;
    reg save_toggle = 0;
    reg [9:0] qaddress = 0;
    wire save_ready;
    wire [15:0] save_sequence;
    virtual_cart_cache cache (
        .hclk(hclk), .hreset(reset), .henable(enable), .hquiesced(quiesced),
        .haccess(access), .hwrite(write), .hram(ram), .haddress(address),
        .hwritedata(din), .hreplay_snapshot(1'b0), .hload_complete(1'b0), .hreaddata(dout), .hready(ready), .hdirty(dirty),
        .hinitialized(initialized), .xclk(xclk), .xreset(reset),
        .xrequest(request), .xread(read), .xaddress(destination), .xwritedata(memory_output),
        .xlength(length), .xwrite_next(next_word), .xdone(done), .xread_valid(valid),
        .xreaddata(memory_input), .xsnapshot_request_toggle(save_toggle), .xsnapshot_block(7'd0),
        .xsnapshot_sequence(16'h1234), .xsnapshot_ready(save_ready),
        .xsnapshot_ready_sequence(save_sequence), .qclk(qclk),
        .qsnapshot_address(qaddress), .qsnapshot_data(qdata)
    );

    reg [7:0] backing_sram [0:4095];
    integer rom_reads = 0, ram_reads = 0, ram_writes = 0;
    function automatic [7:0] rom_byte(input [22:0] addr);
        return addr[7:0] ^ addr[15:8] ^ 8'ha3;
    endfunction

    // The memory model reads and writes every word independently of the
    // cache and presents the same byte order and look-ahead as MultiPortRamCtrl.
    always @(posedge request) begin : psram_transaction
        logic [22:0] phys;
        integer offset;
        phys = destination;
        offset = int'(phys) - int'(SAVE_BASE);
        if (length != 64 || phys[5:0] != 0) $fatal(1, "invalid PSRAM line");
        repeat (5) @(negedge xclk);
        if (read) begin
            if (phys < SAVE_BASE) rom_reads++;
            else ram_reads++;
            for (integer i = 0; i < 32; i++) begin
                if (phys < SAVE_BASE) memory_input = {rom_byte(phys+1), rom_byte(phys)};
                else memory_input = {backing_sram[offset+1], backing_sram[offset]};
                valid = 1;
                phys = phys + 2;
                offset = offset + 2;
                @(negedge xclk);
                valid = 0;
                @(negedge xclk);
            end
        end else begin
            if (offset < 0 || offset > 4032) $fatal(1, "write outside SRAM");
            ram_writes++;
            for (integer i = 0; i < 32; i++) begin
                {backing_sram[offset+1], backing_sram[offset]} = memory_output;
                next_word = 1;
                offset = offset + 2;
                @(negedge xclk);
                next_word = 0;
                @(negedge xclk);
            end
        end
        done = 1;
        @(negedge xclk);
        done = 0;
    end

    task automatic bus_write(input [22:0] addr, input [7:0] value);
        @(negedge hclk);
        address = addr; ram = 1; access = 1; write = 1; din = value;
        @(posedge hclk); // one bus-write pulse, then hold while the miss replays
        @(negedge hclk); write = 0;
        @(posedge hclk);
        while (ready !== 1'b1) @(posedge hclk);
        @(negedge hclk); access = 0;
    endtask
    task automatic bus_read(input bit from_ram, input [22:0] addr, input [7:0] expected);
        @(negedge hclk);
        address = addr; ram = from_ram; access = 1;
        @(posedge hclk);
        while (ready !== 1'b1) @(posedge hclk);
        if (dout !== expected) $fatal(1, "cache read %h got %h expected %h", addr, dout, expected);
        @(negedge hclk); access = 0;
    endtask
    initial begin
        for (integer i = 0; i < 4096; i++) backing_sram[i] = 8'h45;
        repeat (8) @(negedge hclk);
        reset = 0; enable = 1;
        wait (initialized);
        bus_read(0, ROM_BASE, rom_byte(ROM_BASE));
        bus_read(0, ROM_BASE+1, rom_byte(ROM_BASE+1));
        if (rom_reads != 1) $fatal(1, "ROM bytes in one fill");
        bus_read(0, ROM_BASE+2048, rom_byte(ROM_BASE+2048));
        bus_read(0, ROM_BASE, rom_byte(ROM_BASE));
        if (rom_reads != 3) $fatal(1, "ROM alias eviction");
        bus_write(SAVE_BASE+1, 8'h79);
        bus_read(1, SAVE_BASE+1, 8'h79);
        bus_read(1, SAVE_BASE+2049, 8'h45);
        if (backing_sram[1] !== 8'h79 || ram_writes != 1) $fatal(1, "dirty eviction");
        bus_write(SAVE_BASE+4, 8'h83);
        bus_write(SAVE_BASE+1022, 8'hf4);
        if (!dirty) $fatal(1, "dirty status missing");
        quiesced = 1; save_toggle = 1;
        wait (save_ready);
        if (save_sequence != 16'h1234 || dirty || ram_writes != 3)
            $fatal(1, "save block did not flush the whole SRAM cache");
        for (integer i = 0; i < 1024; i++) begin
            @(negedge qclk); qaddress = 10'(i);
            @(posedge qclk); #1;
            if (qdata !== backing_sram[i]) $fatal(1, "save readback %0d", i);
        end
        if (backing_sram[4] !== 8'h83 || backing_sram[1022] !== 8'hf4)
            $fatal(1, "save bytes lost");
        $display("PASS virtual cartridge cache: ROM fill and aliases, SRAM byte writes, dirty eviction, quiesced flush and all 1024 SRAM bytes");
        $finish;
    end
    initial #1000000 $fatal(1, "cache simulation timeout");
endmodule
