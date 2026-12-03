`timescale 1ns/1ps
// Inject CPU register writes into the actual gb.v bus. The two DMA engines,
// external-bus arbitration, wait logic and VRAM/OAM writes all run normally.
module virtual_cart_dma_tb;
    reg clk=0, reset=1, miss=0, cpu_write=0;
    always #5 clk=~clk;
    reg [15:0] cpu_address=16'h8000;
    reg [7:0] cpu_data=0;
    wire [14:0] source;
    wire cart_read, dma_owner;
    wire injected_write_n = !cpu_write;
    wire [7:0] cart_data = miss ? 8'hxx : source[7:0] ^ 8'hb2;
    gb dut (.reset(reset), .clk_sys(clk), .ce(1'b1), .ce_2x(1'b1),
        .isGBC(1'b1), .real_cgb_boot(1'b0), .megaduck(1'b0), .joy_din(4'd0),
        .cart_wait(miss), .virtual_cart_mode(1'b1), .virtual_quiesce(1'b0),
        .cart_do(cart_data), .cart_oe(1'b1), .ext_bus_addr(source), .cart_rd(cart_read),
        .DMA_on(dma_owner), .customPaletteEna(1'b0), .gbc_color_temp(3'd0),
        .paletteBGIn(64'd0), .paletteOBJ0In(64'd0), .paletteOBJ1In(64'd0), .paletteOff(1'b0));

    reg [159:0] oam_written = 0;
    reg [15:0] vram_written = 0;
    always @(posedge clk) begin
        if (!reset && dut.video.dma_active && dut.video.oam_wr) begin
            if (miss || dut.video.oam_di !== (dut.video.oam_addr ^ 8'hb2) ||
                oam_written[dut.video.oam_addr])
                $fatal(1,"invalid or duplicate OAM write at %h",dut.video.oam_addr);
            oam_written[dut.video.oam_addr] <= 1;
        end
        if (!reset && dut.hdma_rd && dut.vram_wren) begin
            if (miss || dut.vram_di !== (8'(dut.vram_addr) ^ 8'hb2))
                $fatal(1,"invalid VRAM write at %h",dut.vram_addr);
            vram_written[dut.vram_addr[3:0]] <= 1;
        end
    end

    task automatic write_reg(input [15:0] addr, input [7:0] data);
        @(negedge clk);
        cpu_address=addr; cpu_data=data; cpu_write=1;
        @(negedge clk);
        cpu_address=16'hc000; cpu_write=0;
    endtask
    task automatic wait_one_byte(input bit hdma);
        logic [14:0] pending_addr;
        logic [15:0] pending_target;
        pending_addr=source; pending_target=dut.hdma_target_addr;
        miss=1;
        repeat(19) begin
            @(negedge clk);
            if (!dma_owner || !cart_read || source !== pending_addr ||
                (hdma && (dut.vram_wren || dut.hdma_target_addr !== pending_target)) ||
                (!hdma && dut.video.oam_wr))
                $fatal(1,"DMA advanced or wrote while waiting for source %h",pending_addr);
        end
        miss=0;
    endtask
    initial begin
        force dut.cpu_addr=cpu_address;
        force dut.cpu_do=cpu_data;
        force dut.cpu_wr_n_edge=injected_write_n;
        force dut.cpu_rd_n=1'b1;
        force dut.cpu_wr_n=1'b1;
        force dut.cpu_speed=1'b1;
        force dut.isGBC_mode=1'b1;
        force dut.boot_rom_enabled=1'b0;
        force dut.reset_ss=reset;
        force dut.SaveStateBus_rst=reset;
        force dut.SaveStateBus_wren=1'b0;
        force dut.SaveStateBus_Adr=10'd0;
        force dut.SaveStateBus_Din=64'd0;
        force dut.sleep_savestate=1'b0;
        force dut.vram_bank=1'b0;
        force dut.video_rd=1'b0;
        force dut.lcd_mode_int=2'd0;
        repeat(6) @(negedge clk); reset=0;
        write_reg(16'hff46,8'h40);
        do @(negedge clk); while (!cart_read || source != 15'h4011 || dut.video.dma_cnt[1:0] != 2);
        wait_one_byte(0);
        wait(!cart_read);
        if (!(&oam_written)) $fatal(1,"OAM DMA skipped bytes");
        write_reg(16'hff51,8'h40); write_reg(16'hff52,0);
        write_reg(16'hff53,0); write_reg(16'hff54,0);
        write_reg(16'hff55,8'h80); // one external HBlank block
        do @(negedge clk); while (!cart_read || source != 15'h4003);
        wait_one_byte(1);
        wait(!cart_read);
        if (!(&vram_written)) $fatal(1,"HDMA skipped bytes");
        $display("PASS virtual DMA: external OAM and HBlank DMA hold source and destination on misses, then transfer all valid bytes");
        $finish;
    end
    initial #250000 $fatal(1,"DMA simulation timeout");
endmodule
