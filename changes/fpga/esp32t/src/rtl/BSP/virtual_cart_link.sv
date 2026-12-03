// Virtual cartridge protocol based on ChroMagic e611a1e (GPLv3).
module virtual_cart_link (
    input gClk, hClk, lock_o,
    input physical_snapshot_busy_h, bist_ready_x,
    input cart_request_valid, output cart_request_ready,
    input [63:0] request,
    output reg virtual_response_valid,
    output reg [2:0] virtual_response_operation,
    output reg [7:0] virtual_response_tag,
    output reg [3:0] virtual_response_status,
    output reg [2:0] virtual_response_count,
    output reg [31:0] virtual_response_data,
    input cart_response_ready,
    output session_g, output upload_permitted_g,
    output virtual_enable_h, virtual_attempt_reset_h, virtual_quiesce_h,
    input virtual_quiesced_h, virtual_core_reset_h,
    input boot_rom_enabled, core_frame_valid_h,
    output reg [2:0] virtual_mapper_select_h,
    output reg virtual_mbc1m_h, virtual_mbc30_h,
    output reg [7:0] virtual_cart_type_h,
    output reg virtual_has_ram_h,
    output reg [3:0] virtual_ram_mask_h,
    output reg [8:0] virtual_rom_mask_h,
    output reg virtual_rtc_timestamp_toggle_h,
    output virtual_rtc_restore_write_h,
    output [2:0] virtual_rtc_restore_address_h,
    output [15:0] virtual_rtc_restore_data_h,
    input [28:0] virtual_rtc_state_h,
    input virtual_initialized_h, virtual_save_dirty_h,
    output reg virtual_snapshot_request_toggle_g,
    output reg [6:0] virtual_snapshot_block_g,
    output reg [15:0] virtual_snapshot_sequence_g
);
    wire [2:0] cart_request_operation = request[58:56];
    wire [7:0] cart_request_tag = request[55:48];
    wire [15:0] cart_request_address = request[47:32];
    wire [7:0] cart_request_value = request[31:24];
    wire [15:0] cart_request_aux_address = request[23:8];
    wire [7:0] cart_request_aux_value = request[7:0];
    wire virtual_enable_g, virtual_start_pending_g, virtual_prepared_g, virtual_quiesced_g;
    localparam [15:0] VIRTUAL_CART_MAGIC = 16'h5643;
    localparam [7:0]  VIRTUAL_CART_STOP = 8'd0;
    localparam [7:0]  VIRTUAL_CART_START = 8'd1;
    localparam [7:0]  VIRTUAL_CART_STATUS = 8'd2;
    localparam [7:0]  VIRTUAL_CART_PREPARE = 8'd3;
    localparam [7:0]  VIRTUAL_CART_SAVE_BLOCK = 8'd4;
    localparam [7:0]  VIRTUAL_CART_RTC_RESTORE_LOW = 8'd5;
    localparam [7:0]  VIRTUAL_CART_RTC_RESTORE_HIGH = 8'd6;
    localparam [7:0]  VIRTUAL_CART_RTC_SNAPSHOT = 8'd7;
    localparam [7:0]  VIRTUAL_CART_QUIESCE = 8'd8;
    localparam [7:0]  VIRTUAL_CART_RESUME = 8'd9;
    wire virtual_request_selected = cart_request_operation == 3'h7 &&
                                    cart_request_address == VIRTUAL_CART_MAGIC;

    wire virtual_rtc_busy_g;
    wire virtual_rtc_done_g;
    assign cart_request_ready = !virtual_response_valid &&
                                !virtual_rtc_busy_g && !virtual_rtc_done_g;
    wire virtual_request_accepted = cart_request_valid &&
                                    virtual_request_selected &&
                                    cart_request_ready;

    wire [5:0] virtual_lifecycle_g;
    reg [2:0] virtual_mapper_select_g;
    reg virtual_mbc1m_g;
    reg virtual_mbc30_g;
    reg [7:0] virtual_cart_type_g;
    reg virtual_has_ram_g;
    reg [3:0] virtual_ram_mask_g;
    reg [8:0] virtual_rom_mask_g;
    reg virtual_rtc_timestamp_toggle_g;
    wire [28:0] virtual_rtc_snapshot_g;
    reg virtual_rtc_readback_pending_g;

    reg [2:0] virtual_mapper_select_h_meta;
    reg virtual_mbc1m_h_meta;
    reg virtual_mbc30_h_meta;
    reg [7:0] virtual_cart_type_h_meta;
    reg virtual_has_ram_h_meta;
    reg [3:0] virtual_ram_mask_h_meta;
    reg [8:0] virtual_rom_mask_h_meta;
    reg virtual_rtc_timestamp_toggle_h_meta;
    reg virtual_initialized_g_meta;
    reg virtual_initialized_g;
    reg virtual_save_dirty_g_meta;
    reg virtual_save_dirty_g;
    wire virtual_stop_request_g = virtual_request_accepted &&
        cart_request_value[6:0] == VIRTUAL_CART_STOP;
    (* ASYNC_REG = "TRUE" *) reg [1:0] physical_busy_sync, bist_ready_sync;
    always @(posedge gClk or negedge lock_o) begin
        if (!lock_o) begin
            physical_busy_sync <= 0;
            bist_ready_sync <= 0;
        end else begin
            physical_busy_sync <= {physical_busy_sync[0], physical_snapshot_busy_h};
            bist_ready_sync <= {bist_ready_sync[0], bist_ready_x};
        end
    end
    wire physical_snapshot_busy_g = physical_busy_sync[1];
    wire bist_ready_g = bist_ready_sync[1];

    wire header_geometry_ok = cart_request_aux_address[2:0] <= 3'd5 &&
                              !cart_request_aux_value[3]; // at most 256 16KiB banks
    wire virtual_prepare_request_g = virtual_request_accepted &&
        cart_request_value[6:0] == VIRTUAL_CART_PREPARE && header_geometry_ok &&
        !physical_snapshot_busy_g && bist_ready_g && !virtual_start_pending_g &&
        !virtual_prepared_g;
    wire virtual_start_request_g = virtual_request_accepted &&
        cart_request_value[6:0] == VIRTUAL_CART_START &&
        !physical_snapshot_busy_g && bist_ready_g && !virtual_start_pending_g &&
        virtual_prepared_g;

    wire virtual_pause_allowed_g = virtual_enable_g &&
        !virtual_start_pending_g && !virtual_prepared_g;
    wire virtual_quiesce_request_g = virtual_request_accepted &&
        cart_request_value[6:0] == VIRTUAL_CART_QUIESCE && virtual_pause_allowed_g;
    wire virtual_resume_request_g = virtual_request_accepted &&
        cart_request_value[6:0] == VIRTUAL_CART_RESUME && virtual_pause_allowed_g;

    virtual_cart_session_cdc u_virtual_cart_session_cdc (
        .gclk(gClk),
        .hclk(hClk),
        .reset_g(~lock_o),
        .reset_h(~lock_o),
        .prepare_g(virtual_prepare_request_g),
        .start_g(virtual_start_request_g),
        .stop_g(virtual_stop_request_g),
        .quiesce_g(virtual_quiesce_request_g),
        .resume_g(virtual_resume_request_g),
        .core_quiesced_h(virtual_quiesced_h),
        .quiesce_h(virtual_quiesce_h),
        .quiesced_g(virtual_quiesced_g),
        .core_reset_h(virtual_core_reset_h),
        .boot_rom_enabled_h(boot_rom_enabled),
        .core_frame_valid_h(core_frame_valid_h),
        .enable_g(virtual_enable_g),
        .enable_h(virtual_enable_h),
        .attempt_reset_h(virtual_attempt_reset_h),
        .start_pending_g(virtual_start_pending_g),
        .prepared_g(virtual_prepared_g),
        .lifecycle_g(virtual_lifecycle_g)
    );

    function automatic CartTypeHasRam;
        input [7:0] cart_type;
        begin
            case (cart_type)
                8'h02, 8'h03, 8'h05, 8'h06, 8'h08, 8'h09,
                8'h10, 8'h12, 8'h13,
                8'h1a, 8'h1b, 8'h1d, 8'h1e, 8'hff:
                    CartTypeHasRam = 1'b1;
                default:
                    CartTypeHasRam = 1'b0;
            endcase
        end
    endfunction

    wire virtual_rtc_restore_allowed = virtual_prepared_g;
    wire virtual_rtc_snapshot_allowed = virtual_enable_g;
    wire virtual_rtc_restore_low_request = virtual_request_accepted &&
        cart_request_value[6:0] == VIRTUAL_CART_RTC_RESTORE_LOW &&
        virtual_rtc_restore_allowed;
    wire virtual_rtc_restore_high_request = virtual_request_accepted &&
        cart_request_value[6:0] == VIRTUAL_CART_RTC_RESTORE_HIGH &&
        virtual_rtc_restore_allowed;
    wire virtual_rtc_snapshot_request = virtual_request_accepted &&
        cart_request_value[6:0] == VIRTUAL_CART_RTC_SNAPSHOT &&
        virtual_rtc_snapshot_allowed;
    wire virtual_rtc_request_g = virtual_rtc_restore_low_request ||
        virtual_rtc_restore_high_request || virtual_rtc_snapshot_request;
    wire [1:0] virtual_rtc_operation_g = virtual_rtc_snapshot_request
        ? 2'd2 : virtual_rtc_restore_high_request ? 2'd1 : 2'd0;

    virtual_cart_rtc_cdc u_virtual_cart_rtc_cdc (
        .gclk(gClk),
        .hclk(hClk),
        .reset_g(~lock_o),
        .reset_h(~lock_o),
        .request_g(virtual_rtc_request_g),
        .operation_g(virtual_rtc_operation_g),
        .write_data_g(virtual_response_data[15:0]),
        .busy_g(virtual_rtc_busy_g),
        .done_g(virtual_rtc_done_g),
        .snapshot_g(virtual_rtc_snapshot_g),
        .rtc_state_h(virtual_rtc_state_h),
        .bk_rtc_wr_h(virtual_rtc_restore_write_h),
        .bk_addr_h(virtual_rtc_restore_address_h),
        .bk_data_h(virtual_rtc_restore_data_h));

    wire [31:0] virtual_status_data_g = {
        8'd0, virtual_cart_type_g,
        1'b1, 5'd0, virtual_quiesced_g,
        virtual_lifecycle_g[5:0], virtual_save_dirty_g,
        virtual_initialized_g, virtual_enable_g};

    always @(posedge gClk or negedge lock_o) begin
        if (!lock_o) begin
            virtual_rtc_readback_pending_g <= 1'b0;
            virtual_response_valid <= 1'b0;
            virtual_response_operation <= 3'd0;
            virtual_response_tag <= 8'd0;
            virtual_response_status <= 4'd0;
            virtual_response_count <= 3'd0;
            virtual_response_data <= 32'd0;
            virtual_mapper_select_g <= 3'd0;
            virtual_mbc1m_g <= 1'b0;
            virtual_mbc30_g <= 1'b0;
            virtual_cart_type_g <= 8'd0;
            virtual_has_ram_g <= 1'b0;
            virtual_ram_mask_g <= 4'd0;
            virtual_rom_mask_g <= 9'd0;
            virtual_rtc_timestamp_toggle_g <= 1'b0;
            virtual_snapshot_request_toggle_g <= 1'b0;
            virtual_snapshot_block_g <= 7'd0;
            virtual_snapshot_sequence_g <= 16'd0;
        end else begin
            if (virtual_response_valid && cart_response_ready)
                virtual_response_valid <= 1'b0;

            if (virtual_rtc_done_g) begin
                virtual_response_valid <= 1'b1;
                virtual_response_status <= 4'd0;
                virtual_response_count <= 3'd4;
                if (virtual_rtc_readback_pending_g)
                    virtual_response_data <= {3'd0, virtual_rtc_snapshot_g};
            end

            if (virtual_request_accepted) begin
                virtual_response_valid <= 1'b1;
                virtual_response_operation <= cart_request_operation;
                virtual_response_tag <= cart_request_tag;
                virtual_response_status <= 4'd0;
                virtual_response_count <= 3'd4;
                virtual_response_data <= virtual_status_data_g;
                case (cart_request_value[6:0])
                    VIRTUAL_CART_STOP: ;
                    VIRTUAL_CART_PREPARE: begin
                        if (!virtual_prepare_request_g) begin
                            virtual_response_status <= 4'h3;
                        end else begin
                            virtual_mapper_select_g <=
                                cart_request_aux_address[2:0];
                            virtual_cart_type_g <=
                                cart_request_aux_address[10:3];
                            virtual_rom_mask_g <= {
                                cart_request_aux_value[3:0],
                                cart_request_aux_address[15:11]};
                            virtual_ram_mask_g <=
                                cart_request_aux_value[7:4];
                            virtual_has_ram_g <= CartTypeHasRam(
                                cart_request_aux_address[10:3]);
                            virtual_mbc1m_g <= cart_request_value[7];
                            virtual_mbc30_g <=
                                cart_request_aux_address[2:0] == 3'd3 &&
                                (cart_request_aux_value[2] ||
                                 cart_request_aux_value[7:4] == 4'd7);
                        end
                    end
                    VIRTUAL_CART_START: begin
                        if (!virtual_start_request_g) begin
                            virtual_response_status <= 4'h3;
                        end
                    end
                    VIRTUAL_CART_STATUS: ;
                    VIRTUAL_CART_QUIESCE, VIRTUAL_CART_RESUME: begin
                        if (!virtual_pause_allowed_g)
                            virtual_response_status <= 4'h3;
                    end
                    VIRTUAL_CART_SAVE_BLOCK: begin
                        if (!virtual_enable_g ||
                            cart_request_aux_value[7] != 0) begin
                            virtual_response_status <= 4'h3;
                        end else begin
                            virtual_snapshot_block_g <=
                                cart_request_aux_value[6:0];
                            virtual_snapshot_sequence_g <=
                                cart_request_aux_address;
                            virtual_snapshot_request_toggle_g <=
                                !virtual_snapshot_request_toggle_g;
                        end
                    end
                    VIRTUAL_CART_RTC_RESTORE_LOW,
                    VIRTUAL_CART_RTC_RESTORE_HIGH,
                    VIRTUAL_CART_RTC_SNAPSHOT: begin
                        if (!virtual_rtc_request_g) begin
                            virtual_response_status <= 4'h3;
                        end else begin
                            virtual_rtc_readback_pending_g <= virtual_rtc_snapshot_request;
                            virtual_response_data <=
                                {16'd0, cart_request_aux_address};
                            if (cart_request_value[6:0] ==
                                VIRTUAL_CART_RTC_RESTORE_LOW) begin
                                virtual_rtc_timestamp_toggle_g <=
                                    !virtual_rtc_timestamp_toggle_g;
                            end
                            virtual_response_valid <= 1'b0;
                        end
                    end
                    default: virtual_response_status <= 4'h1;
                endcase
            end
        end
    end

    always @(posedge hClk or negedge lock_o) begin
        if (!lock_o) begin
            virtual_mapper_select_h_meta <= 3'd0;
            virtual_mapper_select_h <= 3'd0;
            virtual_mbc1m_h_meta <= 1'b0;
            virtual_mbc1m_h <= 1'b0;
            virtual_mbc30_h_meta <= 1'b0;
            virtual_mbc30_h <= 1'b0;
            virtual_cart_type_h_meta <= 8'd0;
            virtual_cart_type_h <= 8'd0;
            virtual_has_ram_h_meta <= 1'b0;
            virtual_has_ram_h <= 1'b0;
            virtual_ram_mask_h_meta <= 4'd0;
            virtual_ram_mask_h <= 4'd0;
            virtual_rom_mask_h_meta <= 9'd0;
            virtual_rom_mask_h <= 9'd0;
            virtual_rtc_timestamp_toggle_h_meta <= 1'b0;
            virtual_rtc_timestamp_toggle_h <= 1'b0;
        end else begin
            virtual_mapper_select_h_meta <= virtual_mapper_select_g;
            virtual_mapper_select_h <= virtual_mapper_select_h_meta;
            virtual_mbc1m_h_meta <= virtual_mbc1m_g;
            virtual_mbc1m_h <= virtual_mbc1m_h_meta;
            virtual_mbc30_h_meta <= virtual_mbc30_g;
            virtual_mbc30_h <= virtual_mbc30_h_meta;
            virtual_cart_type_h_meta <= virtual_cart_type_g;
            virtual_cart_type_h <= virtual_cart_type_h_meta;
            virtual_has_ram_h_meta <= virtual_has_ram_g;
            virtual_has_ram_h <= virtual_has_ram_h_meta;
            virtual_ram_mask_h_meta <= virtual_ram_mask_g;
            virtual_ram_mask_h <= virtual_ram_mask_h_meta;
            virtual_rom_mask_h_meta <= virtual_rom_mask_g;
            virtual_rom_mask_h <= virtual_rom_mask_h_meta;
            virtual_rtc_timestamp_toggle_h_meta <=
                virtual_rtc_timestamp_toggle_g;
            virtual_rtc_timestamp_toggle_h <=
                virtual_rtc_timestamp_toggle_h_meta;
        end
    end

    always @(posedge gClk or negedge lock_o) begin
        if (!lock_o) begin
            virtual_initialized_g_meta <= 1'b0;
            virtual_initialized_g <= 1'b0;
            virtual_save_dirty_g_meta <= 1'b0;
            virtual_save_dirty_g <= 1'b0;
        end else begin
            virtual_initialized_g_meta <= virtual_initialized_h;
            virtual_initialized_g <= virtual_initialized_g_meta;
            virtual_save_dirty_g_meta <= virtual_save_dirty_h;
            virtual_save_dirty_g <= virtual_save_dirty_g_meta;
        end
    end

    assign session_g = virtual_enable_g || virtual_start_pending_g || virtual_prepared_g;
    assign upload_permitted_g = virtual_prepared_g;
endmodule
