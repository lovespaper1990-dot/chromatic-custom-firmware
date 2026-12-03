// emu_system_top.v

module emu_system_top
(
    input snapshot_power_reset, input snap_supported, input [63:0] snap_identity,
    input snap_ram_ready,
    output snap_request, output [13:0] snap_index, output snap_read,
    output [63:0] snap_out, input [63:0] snap_in, input snap_ack,
    input snap_cmd_toggle, input [6:0] snap_cmd, input [79:0] snap_cmd_data,
    output snap_reply_toggle, output [79:0] snap_reply,
    input snap_spi_clk, input snap_spi_cs, input snap_spi_mosi,
    output snap_spi_miso, output snap_spi_drive,
    input               hclk,
    input               pclk,
    input               fclk, 
    input               xclk,
    input               reset_n,
    input               POWER_GOOD,
    output              physical_snapshot_busy_h,
    input               virtual_attempt_reset_h,
    input               virtual_quiesce_h,
    input               virtual_xreset,
    output              virtual_quiesced_h,
    output              virtual_core_reset_h,
    input               virtual_enable,
    input   [2:0]       virtual_mapper_select,
    input               virtual_mbc1m,
    input               virtual_mbc30,
    input   [7:0]       virtual_cart_type,
    input               virtual_has_ram,
    input   [3:0]       virtual_ram_mask,
    input   [8:0]       virtual_rom_mask,
    input  [32:0]       virtual_rtc_time,
    input               virtual_rtc_restore_write,
    input   [2:0]       virtual_rtc_restore_address,
    input  [15:0]       virtual_rtc_restore_data,
    output [28:0]       virtual_rtc_state,
    output              virtual_initialized,
    output              virtual_save_dirty,
    output              virtual_xrequest,
    output              virtual_xread,
    output [22:0]       virtual_xaddress,
    output [15:0]       virtual_xwritedata,
    output [10:0]       virtual_xlength,
    input               virtual_xwrite_next,
    input               virtual_xdone,
    input               virtual_xread_valid,
    input  [15:0]       virtual_xreaddata,
    input               virtual_snapshot_request_toggle,
    input   [6:0]       virtual_snapshot_block,
    input   [15:0]      virtual_snapshot_sequence,
    output              virtual_snapshot_ready,
    output  [15:0]      virtual_snapshot_ready_sequence,
    input               virtual_snapshot_qclk,
    input   [9:0]       virtual_snapshot_qaddress,
    output  [7:0]       virtual_snapshot_qdata,
    
    input               customPaletteEna,
    input [63:0]        paletteBGIn,
    input [63:0]        paletteOBJ0In,
    input [63:0]        paletteOBJ1In,
    input [2:0]         gbc_color_temp,
    input               paletteOff,
    output              gbc_mode,
    output [63:0]       gpd,
    
    input               BTN_NODIAGONAL,
    input               BTN_A,
    input               BTN_B,
    input               BTN_DPAD_DOWN,
    input               BTN_DPAD_LEFT,
    input               BTN_DPAD_RIGHT,
    input               BTN_DPAD_UP,
    input               BTN_MENU,
    input               BTN_SEL,
    input               BTN_START,
    input               MENU_CLOSED,
    input               standby, // synchronized to hclk
    output              boot_rom_enabled,
    output  [15:0]      CART_A,
    output              CART_CLK,
    output              CART_CS,
    input   [7:0]       CART_D_IN,
    output  [7:0]       CART_D_OUT,
    output              CART_RD,
    output              CART_WR,
    output              CART_DATA_DIR_E,

    input               IR_RX,
    output              IR_LED,

    inout               LINK_CLK,
    output              LINK_CLK_DIR_LV,
    input               LINK_IN,
    output              LINK_OUT,

    output [15:0]       left,
    output [15:0]       right,

    output lcd_on_int,
    output lcd_off_overwrite,
    
    input               LCD_INIT_DONE,
    output              gb_lcd_clkena,
    output [14:0]       gb_lcd_data,
    output [1:0]        gb_lcd_mode,
    output              gb_lcd_on,
    output              gb_lcd_vsync,

    input               latched_cart_rst_n,
    output  wire        o_emulator_reset    // core reset should be used to paint black screen

);


    parameter SRSIZE = 15;

    reg [SRSIZE-1:0] BTN_DPAD_DOWN_sr;
    reg [SRSIZE-1:0] BTN_DPAD_UP_sr;
    reg [SRSIZE-1:0] BTN_DPAD_LEFT_sr;
    reg [SRSIZE-1:0] BTN_DPAD_RIGHT_sr;

    reg [SRSIZE-1:0] BTN_START_sr;
    reg [SRSIZE-1:0] BTN_SEL_sr;
    reg [SRSIZE-1:0] BTN_B_sr;
    reg [SRSIZE-1:0] BTN_A_sr;

    reg BTN_DPAD_DOWN_filtered;
    reg BTN_DPAD_UP_filtered;
    reg BTN_DPAD_LEFT_filtered;
    reg BTN_DPAD_RIGHT_filtered;
    reg BTN_START_filtered;
    reg BTN_SEL_filtered;
    reg BTN_B_filtered;
    reg BTN_A_filtered;
    
    reg BTN_DPAD_DOWN_filtered_dir;
    reg BTN_DPAD_UP_filtered_dir;
    reg BTN_DPAD_LEFT_filtered_dir;
    reg BTN_DPAD_RIGHT_filtered_dir;

    always@(posedge pclk)
    begin
        BTN_DPAD_DOWN_sr <= {BTN_DPAD_DOWN_sr[SRSIZE-2:0], BTN_DPAD_DOWN&~BTN_MENU&MENU_CLOSED};
        BTN_DPAD_UP_sr <= {BTN_DPAD_UP_sr[SRSIZE-2:0], BTN_DPAD_UP&~BTN_MENU&MENU_CLOSED};
        BTN_DPAD_LEFT_sr <= {BTN_DPAD_LEFT_sr[SRSIZE-2:0], BTN_DPAD_LEFT&~BTN_MENU&MENU_CLOSED};
        BTN_DPAD_RIGHT_sr <= {BTN_DPAD_RIGHT_sr[SRSIZE-2:0], BTN_DPAD_RIGHT&~BTN_MENU&MENU_CLOSED};
        BTN_START_sr <= {BTN_START_sr [SRSIZE-2:0], BTN_START&~BTN_MENU&MENU_CLOSED};
        BTN_SEL_sr <= {BTN_SEL_sr [SRSIZE-2:0], BTN_SEL&~BTN_MENU&MENU_CLOSED};
        BTN_A_sr <= {BTN_A_sr [SRSIZE-2:0], BTN_A&~BTN_MENU&MENU_CLOSED};
        BTN_B_sr <= {BTN_B_sr [SRSIZE-2:0], BTN_B&~BTN_MENU&MENU_CLOSED};

        BTN_DPAD_DOWN_filtered <= &BTN_DPAD_DOWN_sr[SRSIZE-1:1];
        BTN_DPAD_UP_filtered <= &BTN_DPAD_UP_sr[SRSIZE-1:1];
        BTN_DPAD_LEFT_filtered <= &BTN_DPAD_LEFT_sr[SRSIZE-1:1];
        BTN_DPAD_RIGHT_filtered <= &BTN_DPAD_RIGHT_sr[SRSIZE-1:1];
        BTN_START_filtered <= &BTN_START_sr[SRSIZE-1:1];
        BTN_SEL_filtered <= &BTN_SEL_sr[SRSIZE-1:1];
        BTN_A_filtered <= &BTN_A_sr[SRSIZE-1:1];
        BTN_B_filtered <= &BTN_B_sr[SRSIZE-1:1];
        
        if (BTN_NODIAGONAL) begin
            BTN_DPAD_DOWN_filtered_dir  <= BTN_DPAD_DOWN_filtered  & ~BTN_DPAD_UP_filtered & ~BTN_DPAD_LEFT_filtered_dir & ~BTN_DPAD_RIGHT_filtered_dir;
            BTN_DPAD_UP_filtered_dir    <= BTN_DPAD_UP_filtered    & ~BTN_DPAD_DOWN_filtered & ~BTN_DPAD_LEFT_filtered_dir & ~BTN_DPAD_RIGHT_filtered_dir;
            BTN_DPAD_LEFT_filtered_dir  <= BTN_DPAD_LEFT_filtered  & ~BTN_DPAD_RIGHT_filtered & ~BTN_DPAD_UP_filtered_dir & ~BTN_DPAD_DOWN_filtered_dir;
            BTN_DPAD_RIGHT_filtered_dir <= BTN_DPAD_RIGHT_filtered & ~BTN_DPAD_LEFT_filtered & ~BTN_DPAD_UP_filtered_dir & ~BTN_DPAD_DOWN_filtered_dir;
        end else begin
            BTN_DPAD_DOWN_filtered_dir  <= BTN_DPAD_DOWN_filtered  & ~BTN_DPAD_UP_filtered;
            BTN_DPAD_UP_filtered_dir    <= BTN_DPAD_UP_filtered    & ~BTN_DPAD_DOWN_filtered;
            BTN_DPAD_LEFT_filtered_dir  <= BTN_DPAD_LEFT_filtered  & ~BTN_DPAD_RIGHT_filtered;
            BTN_DPAD_RIGHT_filtered_dir <= BTN_DPAD_RIGHT_filtered & ~BTN_DPAD_LEFT_filtered;
        end
        
    end

    wire [3:0] btn_key = {
        BTN_DPAD_DOWN_filtered_dir, 
        BTN_DPAD_UP_filtered_dir,
        BTN_DPAD_LEFT_filtered_dir, 
        BTN_DPAD_RIGHT_filtered_dir
    }; 
     
    wire [3:0] dpad_key = {
        BTN_START_filtered,
        BTN_SEL_filtered,
        BTN_B_filtered,
        BTN_A_filtered
    };

    reg [3:0] joy_din;
    wire [1:0] joy_p54;
    always@(posedge hclk)
    begin
        case(joy_p54)
            2'b00: joy_din <= (~btn_key) & (~dpad_key); 
            2'b01: joy_din <= ~dpad_key;
            2'b10: joy_din <= ~btn_key; 
            2'b11: joy_din <= 4'hF;
        endcase
    end

    wire wr;
    wire rd;
    wire [7:0] CART_DOUT;
    wire nCS;

    wire [7:0]  CART_DIN; 
    assign CART_DIN = CART_D_IN;

    wire cpu_speed;
    wire cpu_halt;
    wire cpu_stop;
    
    wire [7:0] CART_DIN_r1;
    wire [15:0] a;
    wire [2:0] TSTATEo;
    wire sleep_savestate;

    wire ss_save, ss_load, ss_busy, ss_loaded, ss_abort, ss_active, ss_restart;
    assign physical_snapshot_busy_h = ss_active || ss_busy;
    reg gbreset;
    wire DMA_on;
    wire cart_frozen;
    wire mbc1_mapper = snap_identity[63:56] == 8'h01 || snap_identity[63:56] == 8'h02 ||
                       snap_identity[63:56] == 8'h03;
    // The scanner excludes unsupported geometries and ambiguous multicarts.
    // Mapper type alone must never bypass that admission decision.
    wire snapshot_mapper_enabled = POWER_GOOD && !virtual_enable && snap_supported && (mbc1_mapper ||
                         snap_identity[63:56] == 8'h19 || snap_identity[63:56] == 8'h1a ||
                         snap_identity[63:56] == 8'h1b);
    wire snapshot_cart_owner;
    wire [15:0] game_cart_a;
    wire [7:0] game_cart_out;
    wire game_cart_clk, game_cart_cs, game_cart_rd, game_cart_wr, game_cart_input_dir;
    wire [15:0] state_cart_a;
    wire [7:0] state_cart_out;
    wire state_cart_rd, state_cart_wr, state_cart_cs, state_cart_input_dir;
    wire [63:0] cart_state_out, ext_state_data;
    wire [9:0] ext_state_addr;
    wire ext_state_write, ext_state_reset;
    wire game_power_good = POWER_GOOD || virtual_enable;
    reg [63:0] cart_state_staged = 0;
    // Extension register 63 (stream word 64) is unused by the GB core.
    // Stage it with the rest of the core and apply it only after a full load.
    always @(posedge hclk) begin
        if (snapshot_power_reset || !game_power_good || ext_state_reset)
            cart_state_staged <= 0;
        else if (ext_state_write && ext_state_addr == 10'd63)
            cart_state_staged <= ext_state_data;
    end
    assign CART_A = snapshot_cart_owner ? state_cart_a : game_cart_a;
    assign CART_D_OUT = snapshot_cart_owner ? state_cart_out : game_cart_out;
    assign CART_CLK = !snapshot_cart_owner && game_cart_clk;
    assign CART_CS = snapshot_cart_owner ? state_cart_cs : game_cart_cs;
    assign CART_RD = snapshot_cart_owner ? state_cart_rd : game_cart_rd;
    assign CART_WR = snapshot_cart_owner ? state_cart_wr : game_cart_wr;
    assign CART_DATA_DIR_E = snapshot_cart_owner ? state_cart_input_dir : game_cart_input_dir;
    // A core transfer waiting for VBlank must finish before entering standby.
    wire standby_pause = standby && game_power_good && !gbreset && !ss_active;
    wire freeze_cart = standby_pause | sleep_savestate | snapshot_cart_owner;
    // Battery-save quiesce can hold the CPU at T2 with a serviced SD read
    // still asserted. That read cannot clear until the snapshot releases it.
    wire snapshot_read_held = virtual_enable && ss_active && sleep_savestate && virtual_quiesced_h;
    speedcontrol u_speedcontrol
    (
        .clk_sys     (hclk),
        .pause       (freeze_cart),
        .speedup     (1'b0),
        .cart_act    ((rd && !snapshot_read_held) || wr ||
                      (freeze_cart && (DMA_on || !game_cart_wr || !game_cart_input_dir))),
        .DMA_on      (1'b0),
        .ce          (ce),
        .ce_2x       (ce_2x),
        .standby_req (freeze_cart),
        .cart_frozen (cart_frozen),
        .refresh     (),
        .ff_on       ()
    );

    wire sel_cram = a[15:13] == 3'b101;           // 8k cart ram at $a000
    wire cart_oe = (rd & ~a[15]) | (sel_cram & rd);



    // Let the state engine reset its register bank before resuming a partially
    // restored game. Keep the boot reset asserted across multiple CPU enables.
    reg [5:0] restart_count = 0;
    always @(posedge hclk) begin
        if (ss_restart) restart_count <= 6'd63;
        else if (restart_count != 0) restart_count <= restart_count - 1'b1;
    end
    // If a cartridge is removed during an in-flight operation, hold the next
    // cartridge in reset until the old core transfer has finished draining.
    reg drain_on_remove = 0;
    always @(posedge hclk) begin
        if (!game_power_good && ss_busy) drain_on_remove <= 1;
        else if (!ss_busy) drain_on_remove <= 0;
    end
    reg gbreset_ungated;
    reg CART_RST_r1;
    reg CART_RST_r2;
    reg ce_2x_r1;
    always@(posedge hclk)
        ce_2x_r1 <= ce_2x;


    // bring out the manufactured reset, will be used to generate black pixels
    reg virtual_enable_d;
    reg [3:0] virtual_mode_reset_hold;
    always @(posedge hclk or negedge reset_n) begin
        if (!reset_n) begin
            virtual_enable_d <= 1'b0;
            virtual_mode_reset_hold <= 4'd0;
        end else begin
            virtual_enable_d <= virtual_enable;
            if (virtual_enable != virtual_enable_d)
                virtual_mode_reset_hold <= 4'hf;
            else if (virtual_mode_reset_hold != 0)
                virtual_mode_reset_hold <= virtual_mode_reset_hold - 1'b1;
        end
    end
    wire virtual_mode_reset = virtual_mode_reset_hold != 0;
    wire gbreset_effective = gbreset || virtual_attempt_reset_h ||
        virtual_mode_reset || (virtual_enable && !virtual_initialized);
    assign virtual_core_reset_h = gbreset_effective;
    assign o_emulator_reset = gbreset_effective;

    always@(posedge hclk or negedge reset_n)
    begin
        if(~reset_n)
        begin
            gbreset <= 1'd1;
            gbreset_ungated <= 1'd1;
        end
        else
        begin
            // latched_cart_rst_n in "xClk" 75 MHz clock domain and was stretched
            // to 256 clock cycles.  This is sufficient to be detected in ~16MHz hclk
            // domain.  Use synchronization registers to avoid metastability. 
            //
            // CART_RST is pulled high ordinarily, pulled low by cartridge under certain 
            // circumstances. 
            ///
            // => using 3-state synchronizer = > safe to false path
            CART_RST_r1 <= latched_cart_rst_n;  
            CART_RST_r2 <= CART_RST_r1;
            gbreset_ungated <= !LCD_INIT_DONE || (!CART_RST_r2 && !virtual_enable);
            if(~ce_2x_r1 & ce_2x & ce)
                gbreset <= gbreset_ungated;
                
            if (MENU_CLOSED & BTN_MENU & BTN_A & BTN_B & BTN_START & BTN_SEL) gbreset <= 1'd1;
            
            if (!game_power_good || drain_on_remove || restart_count != 0 || ss_restart) gbreset <= 1'b1;
        end
    end




    
    wire hdma_active;
    cart u_cart
    (
       .hclk            (hclk           ),
       .pclk            (pclk           ),
       .cart_frozen     (cart_frozen    ),
       .ce              (ce             ),
       .ce_2x           (ce_2x          ),
       .gbreset         (gbreset_effective || virtual_enable), 
       .cpu_speed       (cpu_speed      ),
       .cpu_halt        (cpu_halt       ),
       .cpu_stop        (cpu_stop       ),
       .wr              (wr             ),
       .rd              (rd             ),
       .a               (a              ),
       .CART_DOUT       (CART_DOUT      ),
       .nCS             (nCS            ),
       .TSTATEo         (TSTATEo        ),
       .DMA_on          (DMA_on         ),
       .hdma_active     (hdma_active    ),
                                        
       .CART_A          (game_cart_a    ),
       .CART_CLK        (game_cart_clk  ),
       .CART_CS         (game_cart_cs   ),
       .CART_D_IN       (CART_D_IN      ),
       .CART_D_OUT      (game_cart_out  ),
       .CART_RD         (game_cart_rd   ),
       .CART_WR         (game_cart_wr   ),
       .CART_DATA_DIR_E (game_cart_input_dir),
       .CART_DIN_r1     (CART_DIN_r1    ),
       .snapshot_load  (ss_loaded && !virtual_enable), .snapshot_in(cart_state_staged),
       .snapshot_out(cart_state_out)
    );

    wire sc_int_clock2;
    wire serial_clk_in;
    wire serial_clk_out;
    wire serial_data_out;
    
    reg LINK_IN_r1;
    reg LINK_CLK_r1;
    reg serial_clk_out_r1;
    reg sc_int_clock2_r1;
    reg serial_data_out_r1;
    always@(posedge hclk)
    begin
        LINK_IN_r1         <= LINK_IN;
        LINK_CLK_r1        <= LINK_CLK;
        serial_clk_out_r1  <= serial_clk_out;
        sc_int_clock2_r1   <= sc_int_clock2;
        serial_data_out_r1 <= serial_data_out;
    end


    // when sc_int_clock2_r1 == 1'b1 , output => A->B
    assign LINK_CLK_DIR_LV = sc_int_clock2_r1; 

    assign LINK_CLK = sc_int_clock2_r1 ? serial_clk_out_r1 : 1'bZ;
    assign serial_clk_in = LINK_CLK_r1;

    wire serial_data_in = LINK_IN_r1;
    assign LINK_OUT = serial_data_out_r1;

    wire [63:0] SAVE_out_Din  ;
    wire [63:0] SAVE_out_Dout ;
    wire [25:0] SAVE_out_Adr  ;
    wire SAVE_out_rnw  ;                    
    wire SAVE_out_ena  ;                                    
    wire SAVE_out_done ; 
    
    wire bridge_req, bridge_read, bridge_done;
    wire [25:0] bridge_addr;
    wire [63:0] bridge_out;
    // Admit only standard virtual MBC1/MBC5 and geometries which fit in the
    // existing stream PSRAM aperture. Do not admit MBC1M, rumble or RTC.
    wire virtual_rom_only = virtual_mapper_select == 0 &&
                            virtual_cart_type == 0 && !virtual_has_ram &&
                            virtual_rom_mask == 9'd1 && virtual_ram_mask == 0;
    wire virtual_mbc1_supported = virtual_mapper_select == 3'd1 &&
                                !virtual_mbc1m && !virtual_rom_mask[8:7] &&
                                (virtual_cart_type == 8'h01 || virtual_cart_type == 8'h02 ||
                                 virtual_cart_type == 8'h03);
    wire virtual_mbc5_supported = virtual_mapper_select == 3'd4 &&
                                !virtual_rom_mask[8] &&
                                (virtual_cart_type == 8'h19 || virtual_cart_type == 8'h1a ||
                                 virtual_cart_type == 8'h1b);
    wire virtual_no_ram_type = virtual_cart_type == 8'h01 || virtual_cart_type == 8'h19;
    wire virtual_snapshot_mapped = (virtual_mbc1_supported || virtual_mbc5_supported) &&
        (virtual_no_ram_type ? !virtual_has_ram && virtual_ram_mask == 0 :
                              virtual_has_ram && (virtual_ram_mask == 0 || virtual_ram_mask == 3));
    wire [1:0] virtual_snapshot_ram_code =
        {virtual_snapshot_mapped && virtual_has_ram, virtual_snapshot_mapped && virtual_ram_mask == 3};
    wire virtual_snapshot_supported = snap_ram_ready && virtual_initialized &&
                                      (virtual_rom_only || virtual_snapshot_mapped) &&
                                      !gbreset_effective &&
                                      !boot_rom_enabled;
    wire [1:0] snapshot_ram_code = virtual_enable ? virtual_snapshot_ram_code : snap_identity[41:40];
    wire [15:0] virtual_mapper_state;
    wire virtual_mapper_load = virtual_enable && virtual_snapshot_mapped && ss_loaded;
    wire virtual_sram_access, virtual_sram_write, virtual_sram_ready;
    wire [14:0] virtual_sram_address;
    wire [7:0] virtual_sram_out, virtual_sram_in;
    wire [63:0] virtual_cart_state = virtual_snapshot_mapped ?
        {16'hc509, virtual_cart_type, 6'd0, virtual_snapshot_ram_code, 16'd0, virtual_mapper_state} :
        64'hc508000000000000;
    snapshot_mbc5 u_snapshot_mbc5 (
        .clk(hclk), .reset(snapshot_power_reset || !game_power_good),
        .enabled(snapshot_mapper_enabled), .mbc1(mbc1_mapper), .ram_code(snap_identity[47:40]),
        .active(ss_active), .abort(ss_abort), .restart_core(ss_restart),
        .core_req(SAVE_out_ena), .core_read(SAVE_out_rnw), .core_addr(SAVE_out_Adr),
        .core_out(SAVE_out_Din), .core_done(SAVE_out_done), .core_in(SAVE_out_Dout),
        .mem_req(bridge_req), .mem_read(bridge_read), .mem_addr(bridge_addr),
        .mem_out(bridge_out), .mem_done(bridge_done), .mem_in(snap_in),
        .game_addr(game_cart_a), .game_out(game_cart_out), .game_write_n(game_cart_wr),
        .cart_in(CART_D_IN), .take_bus(snapshot_cart_owner),
        .cart_addr(state_cart_a), .cart_out(state_cart_out), .cart_read_n(state_cart_rd),
        .cart_write_n(state_cart_wr), .cart_cs_n(state_cart_cs), .cart_input_dir(state_cart_input_dir),
        .virtual_ram(virtual_enable && virtual_snapshot_ram_code[1]),
        .virtual_access(virtual_sram_access), .virtual_write(virtual_sram_write),
        .virtual_address(virtual_sram_address), .virtual_out(virtual_sram_out),
        .virtual_in(virtual_sram_in), .virtual_ready(virtual_sram_ready)
    );

    snapshot_control #(.BULK(1)) u_snapshot_control (
        .clk(hclk), .reset(snapshot_power_reset),
        .supported(virtual_enable ? virtual_snapshot_supported :
                   snap_supported && !virtual_attempt_reset_h && !gbreset && !boot_rom_enabled),
        .identity(snap_identity), .virtual_source(virtual_enable),
        .virtual_type(virtual_cart_type), .virtual_ram_code(virtual_snapshot_ram_code),
        .cmd_toggle(snap_cmd_toggle), .cmd(snap_cmd),
        .cmd_data(snap_cmd_data), .reply_toggle(snap_reply_toggle), .reply(snap_reply),
        .capture(ss_save), .restore(ss_load), .core_busy(ss_busy),
        .core_loaded(ss_loaded), .core_abort(ss_abort), .active(ss_active), .restart_core(ss_restart),
        .core_req(bridge_req), .core_read(bridge_read), .core_addr(bridge_addr),
        .core_out(bridge_out), .core_done(bridge_done), .mem_toggle(snap_request),
        .mem_index(snap_index), .mem_read(snap_read), .mem_out(snap_out),
        .mem_ack(snap_ack), .mem_in(snap_in),
        .debug_flags({ss_save, ss_load, ss_active, ss_busy, SAVE_out_ena,
                      sleep_savestate, cart_frozen, ce, ce_2x, rd, wr, DMA_on,
                      game_cart_wr, game_cart_input_dir, standby, boot_rom_enabled}),
        .spi_clk(snap_spi_clk), .spi_cs(snap_spi_cs), .spi_mosi(snap_spi_mosi),
        .spi_miso(snap_spi_miso), .spi_drive(snap_spi_drive)
    );


    wire [15:0] snd_l;  
    wire [15:0] snd_r;  



    wire [7:0] virtual_cart_do;
    wire virtual_cart_oe;
    wire virtual_cart_wait;
    wire cart_wr_pulse;
    wire [31:0] virtual_rtc_timestamp;
    wire [47:0] virtual_rtc_saved_time;
    wire virtual_rtc_in_use;
    wire core_ce_cpu = cpu_speed ? ce_2x : ce;

    virtual_cart_runtime u_virtual_cart_runtime (
        .hclk(hclk),
        .xclk(xclk),
        .hreset(~reset_n),
        .xreset(virtual_xreset),
        .enable(virtual_enable),
        .quiesced(virtual_quiesced_h),
        .mapper_select(virtual_mapper_select),
        .mbc1m(virtual_mbc1m),
        .mbc30(virtual_mbc30),
        .cart_mbc_type(virtual_cart_type),
        .has_ram(virtual_has_ram),
        .ram_mask(virtual_ram_mask),
        .rom_mask(virtual_rom_mask),
        .rtc_time(virtual_rtc_time),
        .rtc_restore_write(virtual_rtc_restore_write),
        .rtc_restore_address(virtual_rtc_restore_address),
        .rtc_restore_data(virtual_rtc_restore_data),
        .ce_cpu(core_ce_cpu),
        .cart_addr(a[14:0]),
        .cart_a15(a[15]),
        .cart_rd(rd),
        .cart_wr_cycle(wr),
        .cart_wr_pulse(cart_wr_pulse),
        .cart_di(CART_DOUT),
        .nCS(nCS),
        .state_load(virtual_mapper_load),
        .state_restart(ss_restart),
        .state_data(cart_state_staged[15:0]), .state_out(virtual_mapper_state),
        .sram_access(virtual_sram_access), .sram_write(virtual_sram_write),
        .sram_address(virtual_sram_address), .sram_data(virtual_sram_out),
        .sram_read_data(virtual_sram_in), .sram_ready(virtual_sram_ready),
        .cart_do(virtual_cart_do),
        .cart_oe(virtual_cart_oe),
        .cart_wait(virtual_cart_wait),
        .initialized(virtual_initialized),
        .save_dirty(virtual_save_dirty),
        .xrequest(virtual_xrequest),
        .xread(virtual_xread),
        .xaddress(virtual_xaddress),
        .xwritedata(virtual_xwritedata),
        .xlength(virtual_xlength),
        .xwrite_next(virtual_xwrite_next),
        .xdone(virtual_xdone),
        .xread_valid(virtual_xread_valid),
        .xreaddata(virtual_xreaddata),
        .xsnapshot_request_toggle(virtual_snapshot_request_toggle),
        .xsnapshot_block(virtual_snapshot_block),
        .xsnapshot_sequence(virtual_snapshot_sequence),
        .xsnapshot_ready(virtual_snapshot_ready),
        .xsnapshot_ready_sequence(virtual_snapshot_ready_sequence),
        .qclk(virtual_snapshot_qclk),
        .qsnapshot_address(virtual_snapshot_qaddress),
        .qsnapshot_data(virtual_snapshot_qdata),
        .rtc_timestamp(virtual_rtc_timestamp),
        .rtc_saved_time(virtual_rtc_saved_time),
        .rtc_in_use(virtual_rtc_in_use)
    );

    assign virtual_rtc_state = virtual_rtc_saved_time[28:0];

    wire [7:0] selected_cart_do = virtual_enable
        ? virtual_cart_do : CART_DIN_r1;
    wire selected_cart_oe = virtual_enable ? virtual_cart_oe : cart_oe;

    gb u_gb(
        .reset(gbreset_effective),

        .clk_sys(hclk),
        .ce(ce),
        .ce_2x(ce_2x),

        .isGBC(1'd1),
        .real_cgb_boot(1'd0),
        .customPaletteEna(customPaletteEna),
        .paletteBGIn(paletteBGIn),
        .paletteOBJ0In(paletteOBJ0In),
        .paletteOBJ1In(paletteOBJ1In),
        .gbc_color_temp(gbc_color_temp),

        .paletteOff(paletteOff),
        .gbc_mode(gbc_mode),
        .gpd(gpd),

        // cartridge interface
        // can adress up to 1MB ROM
        .ext_bus_addr(a[14:0]),
        .ext_bus_a15(a[15]),
        .cart_rd(rd),
        .cart_wr(wr),
        .cart_do(selected_cart_do),
        .cart_di(CART_DOUT),
        .cart_oe(selected_cart_oe),
        .cart_wr_pulse(cart_wr_pulse),
        .cart_wait(virtual_cart_wait),
        .virtual_cart_mode(virtual_enable),
        .virtual_quiesce(virtual_quiesce_h),
        .virtual_quiesced(virtual_quiesced_h),
        .TSTATEo(TSTATEo),
        .TSTATE1(TSTATE1),
        .TSTATE2(TSTATE2),
        .TSTATE3(TSTATE3),
        .TSTATE4(TSTATE4),
        // WRAM or Cart RAM CS
        .nCS(nCS),

        .cgb_boot_download(1'd0),
        .dmg_boot_download(1'd0),
        .ioctl_wr(1'd0),
        .ioctl_addr(25'd0),
        .ioctl_dout(16'd0),

        // Bootrom features
        .boot_rom_enabled(boot_rom_enabled),

        .boot_gba_en(1'd0),
        .fast_boot_en(1'd0),
        // audio
        .audio_l(snd_l),
        .audio_r(snd_r),

        // Megaduck?
        .megaduck(1'd0),

        .IR_RX(IR_RX),
        .IR_LED(IR_LED),

        // lcd interface
        .lcd_clkena(gb_lcd_clkena),
        .lcd_data(gb_lcd_data),
        //      .lcd_data_gb(),
        .lcd_mode(gb_lcd_mode),
        .lcd_on(gb_lcd_on),
        .lcd_vsync(gb_lcd_vsync),

        .joy_p54(joy_p54),
        .joy_din(joy_din),

        .lcd_on_int(lcd_on_int),
        .lcd_off_overwrite(lcd_off_overwrite),

        .speed(cpu_speed),   //GBC
        .cpu_stop(cpu_stop),
        .cpu_halt(cpu_halt),
        .DMA_on(DMA_on),
        .hdma_active(hdma_active),
        .gg_reset(1'd0),
        .gg_en(1'd0),
        .gg_code(129'd0),
        .gg_available(),

        //serial port
        .sc_int_clock2(sc_int_clock2),
        .serial_clk_in(serial_clk_in),
        .serial_clk_out(serial_clk_out),
        .serial_data_in(serial_data_in),
        .serial_data_out(serial_data_out),

        // savestates
        .increaseSSHeaderCount(1'd0),
        .cart_ram_size({6'd0, snapshot_ram_code}),
        .save_state(ss_save),
        .snapshot_busy(ss_busy), .snapshot_abort(ss_abort), .snapshot_active(ss_active),
        .load_state(ss_load),
        .savestate_number(2'd0),
        .sleep_savestate(sleep_savestate),

        .SaveStateExt_Din(ext_state_data),
        .SaveStateExt_Adr(ext_state_addr),
        .SaveStateExt_wren(ext_state_write),
        .SaveStateExt_rst(ext_state_reset),
        .SaveStateExt_Dout(ext_state_addr != 10'd63 ? 64'd0 :
                          virtual_enable ? virtual_cart_state : cart_state_out),
        .SaveStateExt_load(ss_loaded),

        .Savestate_CRAMAddr(),     
        .Savestate_CRAMRWrEn(),    
        .Savestate_CRAMWriteData(),
        .Savestate_CRAMReadData(8'd0),

        .SAVE_out_Din  (SAVE_out_Din ),    // data read from savestate
        .SAVE_out_Dout (SAVE_out_Dout),  // data written to savestate
        .SAVE_out_Adr  (SAVE_out_Adr ),    // all addresses are DWORD addresses!
        .SAVE_out_rnw  (SAVE_out_rnw ),     // read = 1, write = 0
        .SAVE_out_ena  (SAVE_out_ena ),     // one cycle high for each action
        .SAVE_out_done (SAVE_out_done),    // should be one cycle high when write is done or read value is valid

        .rewind_on(1'd0),
        .rewind_active(1'd0)

    );
    
    audio_filter u_audio_filter
    (
       .reset    (~reset_n),
       .clk      (hclk),

       .core_l   (snd_l),
       .core_r   (snd_r),

       .filter_l (left),
       .filter_r (right)
    );
    
endmodule
