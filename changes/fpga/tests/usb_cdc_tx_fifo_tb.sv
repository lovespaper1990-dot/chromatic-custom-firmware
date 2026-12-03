`timescale 1ns/1ps
module usb_cdc_tx_fifo_tb;
    localparam integer CAPACITY = 4096;
    reg clk = 0, reset_n = 1;
    reg push = 0, pop = 0, packet = 0, finish = 0;
    reg [7:0] input_byte = 0;
    wire [7:0] got;
    wire [12:0] count;
    wire full, empty;
    bit compare_data = 1;
    always #5 clk = !clk;

    sync_tx_pkt_fifo #(.ASIZE(12)) dut(
        clk, reset_n, push, finish, packet, pop, input_byte, got, count, full, empty);
`ifdef CDC_FIFO_COMPARE_REFERENCE
    wire [7:0] reference_byte;
    wire [12:0] reference_count;
    wire reference_full, reference_empty;
    sync_tx_pkt_fifo_reference #(.ASIZE(12)) reference_fifo(
        clk, reset_n, push, finish, packet, pop, input_byte,
        reference_byte, reference_count, reference_full, reference_empty);
`endif

    function [7:0] patterned_byte(input integer position);
        patterned_byte = position[7:0] ^ position[12:5] ^ position[19:12];
    endfunction

    task step(input bit put, input bit get, input bit active, input bit commit,
              input logic [7:0] value);
        @(negedge clk);
        push = put;
        pop = get;
        packet = active;
        finish = commit;
        input_byte = value;
        @(posedge clk); #1;
`ifdef CDC_FIFO_COMPARE_REFERENCE
        if ({count, full, empty} !== {reference_count, reference_full, reference_empty} ||
            (compare_data && got !== reference_byte))
            $fatal(1, "TX data or flags diverged at %0t, read=%b write=%b active=%b finish=%b",
                   $time, pop, push, packet, finish);
`endif
    endtask

    task reset_fifo;
        @(negedge clk);
        reset_n = 0;
        {push, pop, packet, finish} = 4'b0;
        @(negedge clk);
        reset_n = 1;
        step(0, 0, 0, 0, 0);
        if (!empty || full || count !== 0)
            $fatal(1, "TX FIFO did not reset to empty");
    endtask

    task transfer(input integer base, input integer length, input integer new_base,
                  input bit simultaneous_push, input bit accept_packet);
        step(0, 0, 1, 0, 0);
        for (integer i = 0; i < length; i = i+1) begin
            if (got !== patterned_byte(base+i))
                $fatal(1, "TX expected byte %02x at index %0d, got %02x",
                       patterned_byte(base+i), base+i, got);
            step(simultaneous_push, 1, 1, 0, patterned_byte(new_base+i));
        end
        step(0, 0, 1, accept_packet, 0);
        step(0, 0, 0, 0, 0);
        step(0, 0, 0, 0, 0);
    endtask

    integer next_out = 64, next_in = CAPACITY;
    initial begin
        reset_fifo();
        step(0, 1, 1, 0, 0);
        step(0, 0, 0, 0, 0);
        if (!empty || count !== 0)
            $fatal(1, "reading empty TX FIFO advanced inventory");

        for (integer i = 0; i < CAPACITY; i = i+1) begin
            step(1, 0, 0, 0, patterned_byte(i));
            if (full !== (i == CAPACITY-1))
                $fatal(1, "TX FIFO capacity changed at write index %0d", i);
        end
        step(1, 0, 0, 0, 8'hff);
        if (!full || count !== CAPACITY)
            $fatal(1, "TX FIFO failed to reject push beyond 4 KiB");
        transfer(0, 64, 0, 0, 0);
        if (!full || count !== CAPACITY)
            $fatal(1, "unacknowledged packet released TX space");
        // The old FIFO did not rewind its look-ahead pointer on an aborted
        // packet. Check the actual replay bytes against the original writes.
        compare_data = 0;
        transfer(0, 64, 0, 0, 1);
        compare_data = 1;

        for (integer packet_index = 0; packet_index < 130; packet_index = packet_index+1) begin
            transfer(next_out, 64, next_in, 1, 1);
            next_out = next_out + 64;
            next_in = next_in + 64;
            if (full || empty || count !== CAPACITY-64)
                $fatal(1, "TX inventory diverged on simultaneous push/pop");
        end
        for (integer i = 0; i < (CAPACITY-64)/64; i = i+1)
            transfer(next_out+i*64, 64, 0, 0, 1);
        if (!empty || full || count !== 0)
            $fatal(1, "TX FIFO did not drain to empty after wraparound");

`ifdef CDC_FIFO_COMPARE_REFERENCE
        $display("PASS CDC TX FIFO: data and flag equivalence to prior dual-read logic on acknowledged packets");
`endif
        reset_fifo();
        $display("PASS CDC TX FIFO: full 4 KiB, transfer/commit/replay, concurrent push/pop, pointer wrap and drain");
        $finish;
    end
    initial begin #1000000; $fatal(1, "TX FIFO test timed out"); end
endmodule
