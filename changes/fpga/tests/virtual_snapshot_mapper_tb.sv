`timescale 1ns/1ps
module virtual_snapshot_mapper_tb #(parameter MBC1 = 0);
    localparam [25:0] CORE_BASE = 26'h3800000;
    localparam [22:0] SAVE_BASE = 23'h480000;
    localparam integer LAST_WORD = 10340;
    reg clk = 0, xclk = 0;
    always #30 clk = ~clk;
    always #7 xclk = ~xclk;
    reg reset = 1, enable = 0, active = 0;
    reg [15:0] game_address = 0;
    reg [7:0] game_data = 0;
    reg game_rd = 0, game_wr = 0, game_cs_n = 1;
    reg restore_mapper = 0, restart_mapper = 0;
    reg [15:0] restore_state = 0;
    wire [15:0] saved_state;
    wire [7:0] game_input;
    wire game_wait, initialized, dirty;
    wire virtual_access, virtual_write, virtual_ready;
    wire [14:0] virtual_address;
    wire [7:0] virtual_in, virtual_out;
    wire request, read;
    wire [22:0] destination;
    wire [15:0] memory_output;
    wire [10:0] length;
    reg next_word = 0, done = 0, valid = 0;
    reg [15:0] memory_input = 0;

    virtual_cart_runtime runtime (
        .hclk(clk), .xclk(xclk), .hreset(reset), .xreset(reset), .enable(enable),
        .quiesced(active), .mapper_select(MBC1 ? 3'd1 : 3'd4),
        .mbc1m(1'b0), .mbc30(1'b0), .cart_mbc_type(MBC1 ? 8'h03 : 8'h1b),
        .has_ram(1'b1), .ram_mask(4'd3), .rom_mask(9'h0ff),
        .rtc_time(33'd0), .rtc_restore_write(1'b0), .rtc_restore_address(3'd0),
        .rtc_restore_data(16'd0), .ce_cpu(1'b1),
        .cart_addr(game_address[14:0]), .cart_a15(game_address[15]),
        .cart_rd(game_rd), .cart_wr_cycle(game_wr), .cart_wr_pulse(game_wr),
        .cart_di(game_data), .nCS(game_cs_n), .cart_do(game_input),
        .cart_wait(game_wait), .initialized(initialized), .save_dirty(dirty),
        .state_load(restore_mapper), .state_restart(restart_mapper),
        .state_data(restore_state), .state_out(saved_state),
        .sram_access(virtual_access), .sram_write(virtual_write),
        .sram_address(virtual_address), .sram_data(virtual_out),
        .sram_read_data(virtual_in), .sram_ready(virtual_ready),
        .xrequest(request), .xread(read), .xaddress(destination), .xwritedata(memory_output),
        .xlength(length), .xwrite_next(next_word), .xdone(done), .xread_valid(valid),
        .xreaddata(memory_input), .xsnapshot_request_toggle(1'b0), .xsnapshot_block(7'd0),
        .xsnapshot_sequence(16'd0), .qclk(xclk), .qsnapshot_address(10'd0)
    );

    reg core_req = 0, core_read = 0;
    reg [25:0] core_addr = 0;
    wire core_done, mem_req, mem_read, take_bus;
    wire [63:0] core_in, mem_out;
    reg mem_done = 0;
    reg [63:0] mem_in = 0, saved_word = 0;

    snapshot_mbc5 bridge (
        .clk(clk), .reset(reset), .enabled(1'b0), .mbc1(MBC1 != 0),
        .ram_code(8'd3), .active(active), .abort(1'b0), .restart_core(1'b0),
        .core_req(core_req), .core_read(core_read), .core_addr(core_addr),
        .core_out(64'd0), .core_done(core_done), .core_in(core_in),
        .mem_req(mem_req), .mem_read(mem_read), .mem_out(mem_out),
        .mem_done(mem_done), .mem_in(mem_in),
        .game_addr(16'd0), .game_out(8'd0), .game_write_n(1'b1), .cart_in(8'd0),
        .take_bus(take_bus), .virtual_ram(1'b1),
        .virtual_access(virtual_access), .virtual_write(virtual_write),
        .virtual_address(virtual_address), .virtual_out(virtual_out),
        .virtual_in(virtual_in), .virtual_ready(virtual_ready)
    );

    reg [7:0] backing [0:32767];
    always @(posedge request) begin : model_psram
        integer offset;
        offset = int'(destination)-int'(SAVE_BASE);
        if (offset < 0 || offset >= 32768 || offset[5:0] != 0 || length != 64)
            $fatal(1, "unexpected cache request %h", destination);
        repeat (4) @(negedge xclk);
        for (integer i = 0; i < 32; i++) begin
            if (read) begin
                memory_input = {backing[offset+1], backing[offset]};
                valid = 1;
            end else begin
                {backing[offset+1], backing[offset]} = memory_output;
                next_word = 1;
            end
            done = (i == 31);
            offset += 2;
            @(negedge xclk);
        end
        valid = 0;
        next_word = 0;
        done = 0;
    end

    always @(posedge clk) begin
        mem_done <= mem_req;
        if (mem_req && !mem_read) saved_word <= mem_out;
        if (take_bus) $fatal(1, "virtual request took over connector");
    end

    task mapper_write(input [15:0] addr, input [7:0] val);
        @(negedge clk);
        game_address = addr;
        game_data = val;
        game_wr = 1;
        @(negedge clk);
        game_wr = 0;
    endtask

    task ram_write(input [15:0] addr, input [7:0] val);
        @(negedge clk);
        game_address = addr;
        game_data = val;
        game_cs_n = 0;
        game_wr = 1;
        wait (game_wait);
        wait (!game_wait);
        @(negedge clk);
        game_wr = 0;
        game_cs_n = 1;
    endtask

    task ram_read(input [15:0] addr, input [7:0] expected);
        @(negedge clk);
        game_address = addr;
        game_cs_n = 0;
        game_rd = 1;
        #1;
        wait (!game_wait);
        @(negedge clk);
        if (game_input !== expected)
            $fatal(1, "RAM read %h returned %h expected %h", addr, game_input, expected);
        game_rd = 0;
        game_cs_n = 1;
    endtask

    task transfer_word(input bit load, input integer index, input [63:0] data);
        @(negedge clk);
        active = 1;
        core_read = load;
        core_addr = CORE_BASE + 2*index;
        mem_in = data;
        core_req = 1;
        @(negedge clk);
        core_req = 0;
        wait (core_done);
        @(negedge clk);
        active = 0;
    endtask

    localparam [15:0] REGISTERS = MBC1 ? 16'ha606 : 16'h8737;
    reg [63:0] captured;
    initial begin
        for (integer i = 0; i < 32768; i++) backing[i] = i[7:0] ^ 8'h7e;
        repeat (3) @(negedge clk);
        reset = 0;
        enable = 1;
        wait (initialized);
        mapper_write(16'h0000, 8'h0a);
        mapper_write(16'h2000, MBC1 ? 8'h06 : 8'h37);
        mapper_write(16'h3000, MBC1 ? 8'h06 : 8'h01);
        mapper_write(16'h4000, 8'h03);
        if (MBC1) mapper_write(16'h6000, 8'h01);
        if (saved_state !== REGISTERS) $fatal(1, "raw mapper state %h", saved_state);

        // The highest SRAM byte only exists in the dirty write-back line.
        ram_write(16'hbfff, 8'h54);
        if (!dirty || backing[32767] == 8'h54) $fatal(1, "did not create a dirty line");
        transfer_word(0, LAST_WORD, 64'd0);
        captured = saved_word;
        if (captured !== 64'h5480838285848786)
            $fatal(1, "snapshot did not sample dirty cache at bank 3 tail: %h", captured);

        // Change paging registers and apply two words in different RAM banks;
        // replay must reach the cache without driving the external connector.
        mapper_write(16'h4000, 8'd0);
        if (saved_state === REGISTERS) $fatal(1, "test failed to change paging");
        transfer_word(1, 6245, 64'hc7c6c5c4c3c2c1c0);
        transfer_word(1, LAST_WORD, 64'hf7f6f5f4f3f2f1f0);
        @(negedge clk);
        restore_state = REGISTERS;
        restore_mapper = 1;
        @(negedge clk);
        restore_mapper = 0;
        if (saved_state !== REGISTERS || dirty) $fatal(1, "mapper or dirty state not restored");
        ram_read(16'hbff8, 8'hf0);
        ram_read(16'hbfff, 8'hf7);
        mapper_write(16'h4000, 8'd0);
        ram_read(16'ha000, 8'hc0);
        if (dirty) $fatal(1, "snapshot replay triggered battery save");
        ram_write(16'ha040, 8'h31);
        if (!dirty) $fatal(1, "normal game write did not mark battery save");
        @(negedge clk);
        restart_mapper = 1;
        @(negedge clk);
        restart_mapper = 0;
        #1;
        if (saved_state !== 16'd1 || !dirty)
            $fatal(1, "failed-load restart did not reset mapper or lost ordinary dirty flag");
        $display("PASS virtual MBC%0d high-bank save/load and cache coherency", MBC1 ? 1 : 5);
        $finish;
    end

    initial begin #2000000; $fatal(1, "virtual snapshot test timed out"); end
endmodule
