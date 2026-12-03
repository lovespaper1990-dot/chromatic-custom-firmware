`timescale 1ns/1ps
// Run the real CPU and GB WAIT equation with a simple cartridge response.
// The test varies ready independently of the CPU to model initial misses
// and the cache taking its own port during a quiesced SRAM flush.
module virtual_cart_quiesce_tb;
    reg clk=0, reset=1, virtual_mode=1, request=0, miss=0, dma=0;
    always #5 clk=~clk;
    wire [14:0] address;
    wire [2:0] tstate;
    wire cart_a15, cart_read, cart_write, grant, stop_opcode, not_halted;
    reg [7:0] write_address_high = 0;
    reg [7:0] rom_byte;
    always @* begin
        if (write_address_high == 0)
            rom_byte = address == 0 ? 8'h10 : address == 2 ? 8'h76 : 8'h00;
        else case (address)
            0: rom_byte = 8'h3e; // LD A,$5A
            1: rom_byte = 8'h5a;
            2: rom_byte = 8'hea; // LD ($xx00),A
            4: rom_byte = write_address_high;
            default: rom_byte = 8'h00;
        endcase
    end
    gb dut (
        .reset(reset), .clk_sys(clk), .ce(1'b1), .ce_2x(1'b1),
        .isGBC(1'b1), .real_cgb_boot(1'b0), .megaduck(1'b0), .joy_din(4'd0),
        .cart_wait(miss), .virtual_cart_mode(virtual_mode), .virtual_quiesce(request),
        .virtual_quiesced(grant), .cart_do(rom_byte), .cart_oe(1'b1),
        .ext_bus_addr(address), .ext_bus_a15(cart_a15), .cart_rd(cart_read),
        .cart_wr(cart_write), .TSTATEo(tstate),
        .cpu_stop(stop_opcode), .cpu_halt(not_halted), .customPaletteEna(1'b0),
        .gbc_color_temp(3'd0), .paletteBGIn(64'd0), .paletteOBJ0In(64'd0),
        .paletteOBJ1In(64'd0), .paletteOff(1'b0));

    task automatic cycles(input integer count);
        repeat(count) @(negedge clk);
    endtask
    task automatic assert_held(input integer count);
        repeat(count) begin
            cycles(1);
            if (tstate !== 3'd2 || !grant || dut.cpu.WAIT_n)
                $fatal(1,"ownership escaped CPU WAIT: T=%d grant=%b",tstate,grant);
        end
    endtask

    task automatic check_write_quiesce(input [7:0] address_high, input bit cache_miss);
        request=0; reset=1; virtual_mode=1;
        write_address_high=address_high;
        cycles(8); reset=0;
        do cycles(1); while (!(cart_write && tstate == 3'd2));
        if ({cart_a15, address} !== {address_high, 8'h00})
            $fatal(1,"unexpected cartridge write address %h", {cart_a15, address});

        request=1;
        if (cache_miss) begin
            miss=1;
            cycles(3);
            if (grant || !cart_write || tstate !== 3'd2)
                $fatal(1,"quiesce claimed an SRAM write waiting for cache");
            miss=0;
        end
        #1;
        if (!dut.cpu.WAIT_n || grant)
            $fatal(1,"quiesce stopped a cartridge write to %h", {address_high, 8'h00});

        cycles(8);
        assert_held(2);
        if (cart_write || !cart_read || !dut.cpu_wr_n)
            $fatal(1,"quiesce granted before the cartridge write drained");
    endtask
    initial begin
        force dut.reset_ss=reset;
        force dut.SaveStateBus_rst=reset;
        force dut.SaveStateBus_wren=1'b0;
        force dut.SaveStateBus_Adr=10'd0;
        force dut.SaveStateBus_Din=64'd0;
        force dut.boot_rom_enabled=1'b0;
        force dut.cpu_speed=1'b0;
        force dut.hdma_active=1'b0;
        force dut.hdma_rd=1'b0;
        force dut.dma_rd=1'b0;
        force dut.DMA_on=dma;
        force dut.irq_n=1'b1;
        force dut.genie_ovr=1'b0;
        cycles(8); reset=0;

        request=1; miss=1;
        cycles(8);
        if (tstate !== 3'd2 || !cart_read || grant) $fatal(1,"granted before the initial cache miss arrived");
        miss=0; cycles(2);
        assert_held(3);
        miss=1;
        assert_held(4);
        dma=1; #1;
        if (grant) $fatal(1,"live DMA did not revoke grant");
        cycles(2); dma=0; cycles(2);
        if (grant || tstate !== 3'd2) $fatal(1,"held stale grant after DMA while still stalled");
        miss=0; cycles(2); assert_held(2);
        request=0; #1;
        if (grant || !dut.cpu.WAIT_n) $fatal(1,"release left grant or T2 wait asserted");

        // Real STOP is a live opcode decode, and the CPU still reaches the
        // next actual WAIT boundary. It must never acknowledge early.
        do cycles(1); while (!stop_opcode || tstate == 3'd2);
        request=1; #1;
        if (grant) $fatal(1,"raw STOP acknowledged outside WAIT boundary");
        cycles(8); assert_held(2);
        request=0;
        wait(not_halted === 1'b0); cycles(1);
        request=1; cycles(8);
        assert_held(3);
        virtual_mode=0; #1;
        if (grant || !dut.cpu.WAIT_n) $fatal(1,"physical mode accepted stale virtual request");
        check_write_quiesce(8'ha0, 1'b1);
        check_write_quiesce(8'h20, 1'b0);
        $display("PASS virtual quiesce: real CPU T2, STOP and HALT, DMA revocation, cache misses, SRAM and mapper writes, resume and physical isolation");
        $finish;
    end
    initial #20000 $fatal(1,"quiesce simulation timeout");
endmodule
