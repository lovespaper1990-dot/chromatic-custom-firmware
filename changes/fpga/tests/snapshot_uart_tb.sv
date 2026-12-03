`timescale 1ns/1ps
// Exercise the stock CRC-8 framing, reply arbitration under continuous telemetry,
// payload length validation, and byte order at the MCU/FPGA mailbox boundary.
module snapshot_uart_tb;
    reg clk=0,reset=1,menu_button=1,rx_valid=0,reply_toggle=0,tx_busy=0;
    reg [7:0] rx_byte;
    reg tick=0;
    reg [6:0] wheel=0;
    reg [79:0] response;
    wire [7:0] tx_byte;
    wire tx_valid, cmd_toggle, menu_closed;
    wire [6:0] cmd;
    wire [79:0] received;
    always #5 clk=~clk;
    reg hclk=0, physical_busy=0, bist_ready=0;
    always #3.07 hclk=~hclk;
    wire cart_request_valid, cart_request_ready, done, response_valid;
    wire [63:0] cart_request;
    wire [2:0] reply_op, reply_count, mapper_select;
    wire [7:0] reply_tag;
    wire [3:0] reply_status;
    wire [31:0] reply_data;
    wire session, upload_allowed, virtual_enable, attempt_reset, quiesce;
    wire [8:0] rom_mask;
    wire [2:0] color_temp;
    wire rtc_write;
    wire [2:0] rtc_address;
    wire [15:0] rtc_write_data;
    reg boot_rom=1, frame=0, initialized=0;
    reg [28:0] rtc_state=29'h0123456;
    reg [28:0] sampled_rtc;
    reg [15:0] rtc_write_words [0:4];
    always @(posedge hclk) begin
        rtc_state <= rtc_state + 293;
        if (virtual_link.u_virtual_cart_rtc_cdc.snapshot_write_h)
            sampled_rtc <= rtc_state;
        if (rtc_write) rtc_write_words[rtc_address] <= rtc_write_data;
    end

    virtual_cart_link virtual_link (
        .gClk(clk), .hClk(hclk), .lock_o(!reset),
        .physical_snapshot_busy_h(physical_busy), .bist_ready_x(bist_ready),
        .cart_request_valid(cart_request_valid), .cart_request_ready(cart_request_ready),
        .request(cart_request), .cart_response_ready(done),
        .virtual_response_valid(response_valid), .virtual_response_operation(reply_op),
        .virtual_response_tag(reply_tag), .virtual_response_status(reply_status),
        .virtual_response_count(reply_count), .virtual_response_data(reply_data),
        .session_g(session), .upload_permitted_g(upload_allowed),
        .virtual_enable_h(virtual_enable), .virtual_attempt_reset_h(attempt_reset),
        .virtual_quiesce_h(quiesce), .virtual_quiesced_h(quiesce),
        .virtual_core_reset_h(attempt_reset || !initialized),
        .boot_rom_enabled(boot_rom), .core_frame_valid_h(frame),
        .virtual_mapper_select_h(mapper_select), .virtual_rom_mask_h(rom_mask),
        .virtual_initialized_h(initialized), .virtual_save_dirty_h(1'b0),
        .virtual_rtc_restore_write_h(rtc_write), .virtual_rtc_restore_address_h(rtc_address),
        .virtual_rtc_restore_data_h(rtc_write_data), .virtual_rtc_state_h(rtc_state)
    );

    system_monitor dut(.clk(clk),.reset(reset),.appear_off(1'b0),
        .menu_ready(1'b1),.standby_tick(tick),.hVolume(wheel),.hHeadphones(1'b0),
        .BTN_MENU(menu_button),.BTN_A(1'b0),.BTN_B(1'b0),.BTN_SEL(1'b0),
        .BTN_START(1'b0),.BTN_DPAD_DOWN(1'b0),.BTN_DPAD_UP(1'b0),
        .BTN_DPAD_LEFT(1'b0),.BTN_DPAD_RIGHT(1'b0),.menuDisabled(menu_closed),
        .uart_rx_data(rx_byte),.uart_rx_val(rx_valid),.uart_tx_busy(tx_busy),
        .uart_tx_data(tx_byte),.uart_tx_val(tx_valid),
        .snap_cmd(cmd),.snap_cmd_toggle(cmd_toggle),.snap_cmd_data(received),
        .snap_reply_toggle(reply_toggle),.snap_reply(response),
        .cart_request_valid(cart_request_valid), .cart_request_ready(cart_request_ready),
        .cart_request(cart_request), .cart_response_ready(done),
        .virtual_response_valid(response_valid), .virtual_response_operation(reply_op),
        .virtual_response_tag(reply_tag), .virtual_response_status(reply_status),
        .virtual_response_count(reply_count), .virtual_response_data(reply_data),
        .gbc_color_temp(color_temp));

    function automatic [7:0] crc_byte(input [7:0] prior,input [7:0] value);
        reg [7:0] crc;
        integer i;
        begin
            crc=prior^value;
            for (i=0;i<8;i=i+1) crc=(crc<<1) ^ (crc[7] ? 8'h1d : 0);
            crc_byte=crc;
        end
    endfunction
    task send_byte(input [7:0] value);
        begin
            @(negedge clk); rx_valid=1; rx_byte=value;
            @(negedge clk); rx_valid=0;
            repeat(20) @(negedge clk);
        end
    endtask
    task send_frame(input [6:0] a,input integer len,input [79:0] data,input bit corrupt);
        reg [7:0] crc,b;
        integer i;
        begin
            send_byte('h8f); send_byte(a); send_byte(len);
            crc=crc_byte(crc_byte(crc_byte(8'hff,8'h8f),a),len);
            for(i=len-1;i>=0;i=i-1) begin
                b=data[i*8 +: 8]; send_byte(b); crc=crc_byte(crc,b);
            end
            send_byte(crc^corrupt);
        end
    endtask
    integer count=0,len=0,packets=0,tx_wait=0;
    integer wheel_packets=0, virtual_packets=0;
    reg [63:0] virtual_reply;
    reg [6:0] reported_wheel;
    reg [7:0] addr,crc;
    reg [79:0] collected;
    always @(negedge clk) begin
        if (tx_wait>0) tx_wait=tx_wait-1;
        tx_busy = tx_wait>0;
        if (tx_valid) begin
            tx_wait=24; tx_busy=1;
            if (count==0) begin
                if (tx_byte==8'h8f) begin count=1; crc=crc_byte('hff,tx_byte); end
            end else if (count==1) begin
                addr=tx_byte; count=2; crc=crc_byte(crc,tx_byte);
            end else if (count==2) begin
                len=tx_byte; collected=0; count=3; crc=crc_byte(crc,tx_byte);
            end else if (count==len+3) begin
                if (addr==10 && len==8) begin
                    if (tx_byte !== crc || collected[63:56] !== 8'd7 || collected[39:32] !== 8'd4)
                        $fatal(1, "bad virtual wire response %h", collected);
                    virtual_reply=collected[63:0];
                    virtual_packets++;
                end else if (addr==10) begin
                    if (tx_byte !== crc || len!=10 || collected!==response)
                        $fatal(1,"bad wire response %h crc=%h expected %h",collected,tx_byte,crc);
                    packets=packets+1;
                end
                if (addr==3) begin
                    if (len!=2 || tx_byte!==crc) $fatal(1,"bad audio/brightness frame");
                    wheel_packets=wheel_packets+1;
                    reported_wheel=collected[6:0];
                end
                count=0;
            end else begin
                collected={collected[71:0],tx_byte}; crc=crc_byte(crc,tx_byte);
                count=count+1;
            end
        end
    end
    localparam [79:0] WORD=80'h023480a55a8f0000107fff;
    task pulse_tick;
        @(negedge clk); tick=1;
        @(negedge clk); tick=0;
    endtask
    task automatic virtual_command(input [7:0] op, input [15:0] config_lo,
                                   input [7:0] config_hi, input [7:0] status);
        logic [7:0] tag;
        integer prior;
        prior=virtual_packets;
        tag=8'(prior+1);
        send_frame('h0e,8,{8'h07,tag,16'h5643,op,config_lo,config_hi},0);
        wait(virtual_packets==prior+1);
        if (virtual_reply[55:40] !== {tag,status})
            $fatal(1, "command %0d got reply %h expected tag=%h status=%h",op,virtual_reply,tag,status);
    endtask
    initial begin
        repeat(10) @(negedge clk); reset=0;
        pulse_tick();
        repeat(600) @(negedge clk);
        if (wheel_packets!=0 || menu_closed!==1'b1) $fatal(1,"idle wheel woke MCU");
        send_frame('h4,2,16'h8000,0);
        wheel=7'h65; pulse_tick();
        repeat(600) @(negedge clk);
        if (wheel_packets) $fatal(1,"legacy bit 15 woke AudioBrightness telemetry in game");
        repeat(24) @(negedge clk); menu_button=0;
        repeat(24) @(negedge clk); menu_button=1; wait(!menu_closed);
        wait(wheel_packets > 0);
        if (reported_wheel !== wheel) $fatal(1,"ordinary AudioBrightness telemetry lost wheel field");
        send_frame('h22,10,WORD,1);
        send_frame('h22,9,WORD,0);
        if (cmd_toggle!==0) $fatal(1,"invalid length/CRC was accepted");
        send_frame('h22,10,WORD,0);
        if (cmd_toggle!==1 || cmd!='h22 || received!==WORD) $fatal(1,"bad write packet");
        response=WORD; reply_toggle=1; wait(packets==1);
        send_frame('h20,1,8'h03,0);
        if (cmd_toggle!==0 || cmd!='h20 || received[7:0]!=3) $fatal(1,"bad control packet");
        response=80'hfff10000007ddd608109; reply_toggle=0; wait(packets==2);
        send_frame('h23,3,32'h01008000,0);
        send_frame('h24,4,32'h01008000,1);
        if (cmd_toggle!==0) $fatal(1,"bulk request without exact length and CRC accepted");
        send_frame('h23,4,32'h01008000,0);
        if (cmd_toggle!==1 || cmd!='h23 || received[31:0]!==32'h01008000) $fatal(1,"bad bulk prepare");
        send_frame('h24,4,32'h01008000,0);
        if (cmd_toggle!==0 || cmd!='h24 || received[31:0]!==32'h01008000) $fatal(1,"bad bulk commit");
        send_frame('h0e,2,16'h0500,0);
        if (color_temp !== 5) $fatal(1, "legacy color command lost");
        send_frame('h0e,8,64'h076a564302000000,1);
        send_frame('h0e,8,64'h076a564402000000,0);
        if (virtual_packets || color_temp !== 5) $fatal(1, "invalid virtual command or legacy collision");
        virtual_command(3, 16'hf883, 8'h07, 3); // BIST not ready
        bist_ready=1; physical_busy=1;
        virtual_command(3, 16'hf883, 8'h07, 3); // physical snapshot in progress
        physical_busy=0;
        virtual_command(3, 16'hf883, 8'h08, 3); // exceeds ROM allocation
        virtual_command(3, 16'hf883, 8'h07, 0); // MBC3, 256 ROM banks
        wait(session && upload_allowed && attempt_reset);
        if (virtual_enable || mapper_select!=3 || rom_mask!=255 || color_temp!=5)
            $fatal(1, "PREPARE did not hold reset, latch geometry, or preserve settings");
        virtual_command(5, 16'h3210, 0, 0);
        virtual_command(6, 16'h0789, 0, 0);
        if (rtc_write_words[0]!==0 || rtc_write_words[1]!==0 || rtc_write_words[2]!==16'h3210 ||
            rtc_write_words[3]!==16'h0789 || rtc_write_words[4]!==0)
            $fatal(1, "RTC restore bus sequence");
        virtual_command(1, 16'hf883, 8'h07, 0);
        wait(virtual_enable && !upload_allowed && !attempt_reset);
        initialized=1;
        repeat(6) @(negedge hclk);
        boot_rom=0;
        repeat(4) @(negedge hclk);
        frame=1;
        virtual_command(2, 0, 0, 0);
        if ({virtual_reply[17:16],virtual_reply[31:24]} != {2'b01,8'hfb})
            $fatal(1, "incomplete lifecycle flags %h",virtual_reply);
        virtual_command(7, 0, 0, 0);
        if ({virtual_reply[7:0],virtual_reply[15:8],virtual_reply[23:16],virtual_reply[31:24]} !== {3'd0,sampled_rtc})
            $fatal(1, "RTC snapshot incoherent %h", virtual_reply);
        virtual_command(8, 0, 0, 0); wait(quiesce);
        virtual_command(9, 0, 0, 0); wait(!quiesce);
        virtual_command(0, 0, 0, 0);
        wait(!session && !virtual_enable && !attempt_reset && !upload_allowed);
        $display("PASS UART: physical snapshot, AudioBrightness, color, virtual reset/config/start/stop, and coherent RTC snapshot");
        $finish;
    end
    initial begin #1000000; $fatal(1,"UART timeout"); end
endmodule
