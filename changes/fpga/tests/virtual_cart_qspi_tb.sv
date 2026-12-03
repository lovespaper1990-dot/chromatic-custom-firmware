`timescale 1ns/1ps
module virtual_cart_qspi_tb;
    reg xclk = 0, sclk = 0, cs = 1, reset = 1;
    always #7 xclk = ~xclk;
    reg drive = 1, quad = 0;
    reg [3:0] host = 0;
    tri [3:0] pins;
    assign pins[0] = drive ? host[0] : 1'bz;
    assign pins[3:1] = drive && quad ? host[3:1] : 3'bz;
    reg upload_allowed = 0, advance = 0, done = 0, ram_ready = 1;
    wire upload_busy, request, memory_write, data_valid;
    wire [7:0] upload_completed;
    wire [31:0] address;
    wire [22:0] destination;
    wire [15:0] word_in, word_out;
    wire [9:0] read_address;
    reg [7:0] read_data;
    function automatic [7:0] test_byte(input [9:0] pos);
        return pos[7:0] ^ {6'd0, pos[9:8]} ^ 8'h95;
    endfunction
    always @(posedge sclk) read_data <= test_byte(read_address);
    QSPI_Slave spi (
        .QSPI_CLK(sclk), .QSPI_CS(cs), .QSPI_MOSI(pins[0]), .QSPI_MISO(pins[1]),
        .QSPI_WP(pins[2]), .QSPI_HD(pins[3]),
        .qMemoryWrite(memory_write), .qAddress(address), .qDataValid(data_valid), .qData(word_in),
        .upload_permitted(upload_allowed), .upload_busy(upload_busy), .upload_completed(upload_completed),
        .virtual_block_ready(1'b1), .virtual_block_sequence(16'h2983),
        .virtual_read_address(read_address), .virtual_read_data(read_data),
        .snapshot_miso(1'b0), .snapshot_drive(1'b0)
    );
    mm_burst_write writer (
        .QSPI_CLK(sclk), .QSPI_CS(cs), .reset(reset), .qAddress(address),
        .qDataValid(data_valid), .qMemoryWrite(memory_write), .qData(word_in),
        .xClk(xclk), .xRdEn(advance), .xRamReady(ram_ready), .xDone(done),
        .xMcuReqWrite(request), .xDout(word_out), .xAddress(destination),
        .xUploadBusy(upload_busy), .xUploadCompletionSequence(upload_completed)
    );
    integer writes = 0;
    always @(posedge request) begin
        if (destination != (writes == 0 ? 23'h080000 : 23'h000400))
            $fatal(1, "upload wrote wrong destination %h", destination);
        writes++;
        repeat (6) @(negedge xclk);
        for (integer w = 0; w < 512; w++) begin
            if (word_out !== {test_byte(10'(w*2+1)),test_byte(10'(w*2))})
                $fatal(1, "PSRAM burst byte order word %0d got %h", w, word_out);
            advance = 1;
            @(negedge xclk);
            advance = 0;
            @(negedge xclk);
        end
        done = 1;
        @(negedge xclk);
        done = 0;
    end

    task automatic tick(input [3:0] value, output logic [3:0] result);
        host = value;
        #12;
        result = pins;
        sclk = 1;
        #13 sclk = 0;
    endtask
    task automatic header(input [10:0] cmd, input [31:0] arg, input bit read);
        logic [3:0] ignored;
        cs = 0; quad = 0; drive = 1;
        for (integer b = 10; b >= 0; b--) tick({3'd0,cmd[b]}, ignored);
        for (integer b = 31; b >= 0; b--) tick({3'd0,arg[b]}, ignored);
        if (read) drive = 0;
        repeat (3) tick(0, ignored);
    endtask
    task automatic close;
        drive = 0; #10 cs = 1; #30;
        if (pins !== 4'bzzzz) $fatal(1, "quad lanes not released");
    endtask
    task automatic rxbyte(output logic [7:0] actual);
        logic [3:0] hi, lo;
        tick(0, hi); tick(0, lo);
        actual = {hi, lo};
    endtask
    task automatic status(input [7:0] ready, input [7:0] seq);
        logic [7:0] byte_value;
        logic [63:0] data;
        header(11'h155, 32'h43420800, 1);
        data = 0;
        for (integer b = 0; b < 8; b++) begin
            rxbyte(byte_value);
            data = {data[55:0], byte_value};
        end
        if (data !== {"CB", 8'd1, ready, seq, 8'd0, 8'd0, 8'd4})
            $fatal(1, "upload status got %h", data);
        close();
    endtask
    task automatic write_block(input [31:0] arg, input integer count);
        logic [3:0] ignored;
        logic [7:0] value;
        header(11'h7ff, arg, 0);
        quad = 1;
        for (integer b = 0; b < count; b++) begin
            value = test_byte(10'(b));
            tick(value[7:4], ignored);
            tick(value[3:0], ignored);
        end
        close();
    endtask
    task automatic retired_command(input [10:0] command);
        logic [3:0] value;
        header(command, 32'd0, 1);
        repeat (64) begin
            tick(0, value);
            if (value !== 4'bzzzz) $fatal(1, "retired QSPI command %h drove the bus", command);
        end
        close();
    endtask
    initial begin
        logic [7:0] data;
        logic [95:0] prefix;
        repeat (8) @(negedge xclk);
        reset = 0;
        repeat (8) @(negedge xclk);
        retired_command(11'h015);
        retired_command(11'h016);
        status(1, 0);
        write_block(32'h3f080000, 1024); // requires PREPARE
        upload_allowed = 1;
        write_block(32'h3f040000, 1024); // reserved by physical CSS2
        write_block(32'h3f4a0000, 1024); // outside ROM and SRAM
        write_block(32'h3f080001, 1024); // unaligned
        write_block(32'h3f080000, 44);   // incomplete
        if (writes) $fatal(1, "invalid upload posted");
        ram_ready = 0;
        write_block(32'h3f080000, 1024);
        status(0, 0);
        ram_ready = 1;
        wait (upload_completed == 8'h3f);
        status(1, 8'h3f);
        write_block(32'h00000400, 1024); // independent display queue
        wait (upload_busy);
        wait (!upload_busy);
        status(1, 8'h3f);
        if (writes != 2) $fatal(1, "unexpected upload count %0d", writes);
        header(11'h155, 32'h43421000, 1);
        prefix = 0;
        for (integer i = 0; i < 12; i++) begin
            rxbyte(data);
            prefix = {prefix[87:0], data};
        end
        if (prefix !== {"CB", 8'd1, 8'd1, 8'h83, 8'h29, 8'd0, 8'd4, 32'd0})
            $fatal(1, "save block header %h", prefix);
        for (integer i = 0; i < 1024; i++) begin
            rxbyte(data);
            if (data !== test_byte(10'(i))) $fatal(1, "save block %0d got %h", i, data);
        end
        close();
        $display("PASS virtual cartridge QSPI: idle ready, valid and rejected uploads, post-PSRAM ACK, OSD isolation, exact 1024-byte quad read, retired commands release bus");
        $finish;
    end
    initial #1000000 $fatal(1, "QSPI simulation timeout");
endmodule
