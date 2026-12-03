`timescale 1ns/1ps
// Compare the separated read path with the legacy video byte from the same
// OAM RAM and exercise the real GB mux's range and priority decisions.
module oam_cpu_read_tb;
    reg clk=0, reset=1, lcd_mode3=0, evaluating=0, dma_active=0;
    reg irq=0, boot=0;
    reg [15:0] cpu_addr=0;
    reg [19:0] state_addr=0;
    reg [4:0] state_wren=0;
    reg [7:0] state_data=0;
    always #5 clk=~clk;
    gb dut(.reset(reset), .clk_sys(clk), .ce(1'b1), .ce_2x(1'b1),
        .isGBC(1'b1), .real_cgb_boot(1'b0), .megaduck(1'b0),
        .cart_wait(1'b0), .virtual_cart_mode(1'b0), .virtual_quiesce(1'b0),
        .cart_do(8'h71), .cart_oe(1'b1), .gbc_color_temp(3'd0),
        .paletteBGIn(64'd0), .paletteOBJ0In(64'd0), .paletteOBJ1In(64'd0),
        .customPaletteEna(1'b0), .paletteOff(1'b0));

    task automatic set_addr(input [15:0] address);
        @(negedge clk);
        cpu_addr=address;
        @(negedge clk);
        #1;
    endtask
    function automatic [7:0] byte_pattern(input [7:0] index);
        return 8'hb6 ^ index;
    endfunction

    initial begin
        logic [7:0] expected;
        force dut.reset_ss=reset;
        force dut.SaveStateBus_rst=reset;
        force dut.SaveStateBus_wren=1'b0;
        force dut.SaveStateBus_Adr=10'd0;
        force dut.SaveStateBus_Din=64'd0;
        force dut.Savestate_RAMAddr=state_addr;
        force dut.Savestate_RAMRWrEn=state_wren;
        force dut.Savestate_RAMWriteData=state_data;
        force dut.cpu_addr=cpu_addr;
        force dut.cpu_wr_n=1'b1;
        force dut.cpu_rd_n=1'b0;
        force dut.cpu_wr_n_edge=1'b1;
        force dut.boot_rom_enabled=boot;
        force dut.boot_do=8'h24;
        force dut.irq_ack=irq;
        force dut.irq_vec=8'h89;
        force dut.ff4c_key0=2'b01;
        force dut.vram_bank=1'b1;
        force dut.vram_do=8'h37;
        force dut.vram1_do=8'h52;
        force dut.cpu_speed=1'b1;
        force dut.prepare_switch=1'b0;
        force dut.hdma_rd=1'b0;
        force dut.video.mode3=lcd_mode3;
        force dut.video.oam_eval=evaluating;
        force dut.video.sprites.oam_spr_addr=8'hd4;
        force dut.video.sprites.oam_fetch_addr=8'hcd;
        force dut.video.dma_active=dma_active;
        force dut.video.lcdc=8'hc3;
        repeat(6) @(negedge clk);
        reset=0;
        for (integer i=0; i<160; i++) begin
            state_addr=20'(i); state_data=byte_pattern(8'(i)); state_wren=5'b00100;
            @(negedge clk);
        end
        state_wren=0;

        for (integer conditions=0; conditions<16; conditions++) begin
            {irq, dma_active, lcd_mode3, evaluating}=4'(conditions);
            for (integer i=0; i<256; i++) begin
                set_addr(16'hfe00 + 16'(i));
                expected = dma_active ? 8'hff : (i<160 ? byte_pattern(8'(i)) : 8'h00);
                if (irq) expected=8'h89;
                else if (lcd_mode3 || evaluating) expected=8'hff;
                if (dut.cpu_di !== expected)
                    $fatal(1,"OAM %h IRQ/mode/DMA=%b got %h expected %h", cpu_addr,
                        4'(conditions), dut.cpu_di, expected);
                if (!irq && !lcd_mode3 && !evaluating && dut.cpu_di !== dut.video.cpu_do)
                    $fatal(1,"permitted OAM read differs from legacy path at %h", cpu_addr);
            end
        end

        dma_active=0; irq=0; lcd_mode3=0; evaluating=0;
        for (integer i=8'h40; i<=8'h6c; i++) begin
            set_addr(16'hff00 + 16'(i));
            if (dut.cpu_reads_video_reg && dut.cpu_di !== dut.video.cpu_do)
                $fatal(1,"video register differs from legacy path at %h",cpu_addr);
        end
        set_addr(16'hff40);
        if (dut.cpu_di !== 8'hc3) $fatal(1,"LCDC read lost");
        boot=1; set_addr(16'hff4c);
        if (dut.cpu_di !== 8'hf6) $fatal(1,"KEY0 did not override video registers");
        set_addr(16'hff4d);
        if (dut.cpu_di !== 8'hfe) $fatal(1,"KEY1 did not override video registers");
        set_addr(16'hff4f);
        if (dut.cpu_di !== 8'hff) $fatal(1,"VBK did not override video registers");
        irq=1; #1;
        if (dut.cpu_di !== 8'h89) $fatal(1,"IRQ did not override VBK");
        irq=0; set_addr(16'h0000);
        if (dut.cpu_di !== 8'h24) $fatal(1,"boot ROM did not override cartridge");
        boot=0; #1;
        if (dut.cpu_di !== 8'h71) $fatal(1,"normal cartridge data changed");
        set_addr(16'h8000);
        if (dut.cpu_di !== 8'h52) $fatal(1,"VRAM bank read changed");
        lcd_mode3=1; #1;
        if (dut.cpu_di !== 8'hff) $fatal(1,"blocked VRAM read changed");
        $display("PASS separation of CPU OAM/PPU reads: 4096 OAM cases plus register, IRQ, boot, cart and VRAM priorities");
        $finish;
    end
    initial #150000 $fatal(1,"OAM CPU read test timeout");
endmodule
