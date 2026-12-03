`timescale 1ns/1ps
module standby_tb;
    reg g=0, h=1, p=0, usb=0, lock=0, power_off=0, menu_n=1, physical_a=0;
    reg tick=0, menu_ready=1, core_reset=1, snapshot_active=0, read_cycle=0;
    reg snapshot_sleep=0, virtual_read_granted=0;
    reg write_cycle=0, dma_active=0, cart_write_n=1, cart_input_mode=1;
    reg esp_tx=0, host_tx=0;
    wire esp_rx;
    reg [8:0] injected=0;
    always #8 g=~g;
    always #4 h=~h;
    always #2 p=~p;
    always #3 usb=~usb;
    top board(.POWER_ON_FPGA(power_off), .BTN_MENU(menu_n), .BTN_A(physical_a),
              .BTN_B(1'b0), .BTN_DPAD_UP(1'b0), .BTN_DPAD_DOWN(1'b0),
              .BTN_DPAD_LEFT(1'b0), .BTN_DPAD_RIGHT(1'b0), .BTN_SEL(1'b0), .BTN_START(1'b0),
              .ESP32_MCU_D3(esp_tx), .ESP32_MCU_D4(esp_rx));
    // Shorten only the physical debouncer. Exercise the normal 150 tick
    // threshold, actual system monitor, cart sequencer and VHDL clock control.
    defparam board.debouncer_MENU.HIGHBIT=2;
    defparam board.debouncer_A.HIGHBIT=2;
    integer progress=0;
    always @(posedge h)
        if (board.u_emu_system_top.ce) progress<=progress+1;

    task clocks(input integer n);
        repeat(n) @(negedge g);
    endtask
    task timer_ticks(input integer n);
        repeat(n) begin tick=1; clocks(1); tick=0; clocks(1); end
    endtask
    task press_menu; menu_n=0; clocks(32); endtask
    task release_menu; menu_n=1; clocks(32); endtask
    task check_snapshot_keeps_clock(input string reason);
        clocks(12);
        if (board.u_emu_system_top.cart_frozen) $fatal(1,"snapshot froze with %s",reason);
    endtask
    task check_outputs(input bit asleep);
        esp_tx=asleep; host_tx=!asleep;
        clocks(2);
        if (board.LCD_PWM !== !asleep ||
            board.left !== (asleep ? 16'd0 : 16'h3456) ||
            board.right !== (asleep ? 16'd0 : 16'h789a))
            $fatal(1,"standby output mismatch, expected asleep=%b",asleep);
        if (board.u_aud_system_top.left_m !== (asleep ? 16'd0 : -16'h3456) ||
            board.u_aud_system_top.right_m !== (asleep ? 16'd0 : -16'h789a))
            $fatal(1,"analog PCM output mismatch, expected asleep=%b",asleep);
        if (board.u_usb_top.ERST !== 1'b0 || board.u_usb_top.UART_RXD !== esp_tx || esp_rx !== host_tx)
            $fatal(1,"USB CDC reset or UART wiring changed during standby, expected asleep=%b",asleep);
    endtask
    integer saved;
    initial begin
        force board.hClk=h; force board.gClk=g; force board.pClk=p; force board.lock_o=lock;
        force board.u_emu_system_top.gbreset=core_reset;
        force board.cartridge_ready=1; force board.scan_complete=1;
        force board.u_emu_system_top.ss_active=snapshot_active;
        force board.u_emu_system_top.sleep_savestate=0;
        force board.u_emu_system_top.rd=read_cycle; force board.u_emu_system_top.wr=0;
        force board.u_emu_system_top.DMA_on=0; force board.u_emu_system_top.cpu_speed=0;
        force board.u_emu_system_top.cpu_halt=1; force board.u_emu_system_top.cpu_stop=0;
        force board.u_emu_system_top.TSTATEo=3'd2;
        force board.percentEna=tick; force board.menu_ready=menu_ready;
        force board.usbinitcnt=24'd8388607;
        force board.u_usb_top.pClk=usb;
        force board.u_usb_top.usblocked=lock;
        force board.u_usb_top.UART_TXD=host_tx;
        force board.game_left=16'h3456; force board.game_right=16'h789a;
        force board.u_aud_system_top.u_pol_master.volume=8'h27;
        force board.u_aud_system_top.u_pol_master.gpio=8'h02;
        // The retired bit must no longer change the analog path.
        force board.system_control=16'h8000;
        force board.u_system_monitor.MCU_buttons=injected;
        force board.u_system_monitor.LCD_INIT_DONE=1;
        force board.u_system_monitor.LCD_BACKLIGHT_INIT=1;
        force board.u_system_monitor.lcdcount=0;
        force board.BTN_B_filtered=0; force board.BTN_DPAD_UP_filtered=0;
        force board.BTN_DPAD_DOWN_filtered=0; force board.BTN_DPAD_LEFT_filtered=0;
        force board.BTN_DPAD_RIGHT_filtered=0; force board.BTN_SEL_filtered=0;
        force board.BTN_START_filtered=0;
        board.debouncer_MENU.filtered=0; board.debouncer_A.filtered=0;
        clocks(8); core_reset=0; lock=1; clocks(32);
        check_outputs(0);
        if (board.u_aud_system_top.mute !== 1'b0 || board.u_aud_system_top.u_pol_master.mute !== 1'b0)
            $fatal(1,"retired control bit affected analog PCM or codec");
        if (board.u_system_monitor.audio_brightness[7:0] !== {1'b1, 7'h27})
            $fatal(1,"wired headphones and wheel telemetries did not reach system monitor");
        @(posedge board.AUD_WCLK); #1;
        if (board.u_aud_system_top.stereo_sr !== 32'h8766cbaa)
            $fatal(1,"wired stereo samples changed");
        force board.u_aud_system_top.u_pol_master.gpio=8'h00; clocks(1);
        if (board.u_system_monitor.audio_brightness[7:0] !== {1'b0, 7'h27})
            $fatal(1,"speaker output selection or wheel telemetry failed");
        @(posedge board.AUD_WCLK); #1;
        if (board.u_aud_system_top.stereo_sr !== 32'h0000a988)
            $fatal(1,"speaker mono mix changed");
        force board.u_aud_system_top.u_pol_master.volume=8'h77; clocks(1);
        if (board.u_aud_system_top.u_pol_master.mute !== 1'b0 ||
            {board.u_aud_system_top.left_m, board.u_aud_system_top.right_m} !== 32'd0)
            $fatal(1,"minimum wheel volume did not silence PCM while keeping the codec on");
        force board.u_aud_system_top.u_pol_master.volume=8'h27;
        force board.system_control=16'h8001; clocks(1);
        if (board.u_aud_system_top.u_pol_master.mute !== 1'b1 ||
            {board.u_aud_system_top.left_m, board.u_aud_system_top.right_m} !== 32'd0)
            $fatal(1,"analog silent mode lost codec power-down");
        force board.system_control=16'h8000; clocks(1);
        press_menu(); release_menu();
        if(board.menuDisabled !== 0) $fatal(1,"short menu did not open");
        press_menu(); timer_ticks(160);
        if(board.standby !== 0) $fatal(1,"standby during OSD operation");
        release_menu();
        if(board.menuDisabled !== 1) $fatal(1,"menu did not close");

        // An injected chord consumes the long press and its release.
        press_menu(); timer_ticks(100); injected[3]=1; clocks(8);
        injected=0; timer_ticks(100); release_menu();
        if (!board.menuDisabled || board.standby) $fatal(1,"chord entered standby or menu");

        // A running game can sleep before the OSD handshake or a supported
        // snapshot cartridge. An already running snapshot wins arbitration.
        menu_ready=0; snapshot_active=1; read_cycle=1;
        press_menu(); timer_ticks(149);
        if (board.standby) $fatal(1,"early threshold");
        timer_ticks(1); clocks(6);
        if (!board.standby || board.u_emu_system_top.cart_frozen) $fatal(1,"standby request or transfer arbitration");
        check_outputs(1);
        saved=progress; clocks(40);
        if(progress==saved) $fatal(1,"standby blocked active snapshot");
        snapshot_active=0; clocks(12);
        if (board.u_emu_system_top.cart_frozen) $fatal(1,"paused an active ROM read");
        read_cycle=0; wait(board.u_emu_system_top.cart_frozen); clocks(2);
        saved=progress;
        release_menu(); timer_ticks(200);
        if(!board.standby || saved!=progress || !board.menuDisabled) $fatal(1,"entry release woke console");
        physical_a=1; injected[2]=1; clocks(40);
        if(!board.standby || board.u_emu_system_top.BTN_A_filtered || board.u_emu_system_top.BTN_B_filtered)
            $fatal(1,"keys leaked while asleep");
        press_menu(); release_menu();
        if(!board.standby) $fatal(1,"woke with held keys");
        physical_a=0; clocks(40);
        if(!board.standby) $fatal(1,"ignored injected key");
        injected=0; clocks(40);
        if(board.standby || !board.menuDisabled || progress<=saved) $fatal(1,"failed to resume");
        check_outputs(0);
        if(board.u_emu_system_top.BTN_A_filtered || board.u_emu_system_top.BTN_B_filtered)
            $fatal(1,"wake keys reached game");

        // With the physical slot unavailable, the virtual session provides
        // game power-good and uses the same standby and wake contract.
        force board.cartridge_ready=0;
        force board.virtual_enable_h=1;
        force board.virtual_session_g=1;
        menu_ready=1; clocks(8);
        if (board.u_emu_system_top.POWER_GOOD || !board.u_emu_system_top.game_power_good)
            $fatal(1,"SD session did not provide independent game power-good");
        press_menu(); timer_ticks(150); release_menu();
        wait(board.u_emu_system_top.cart_frozen);
        saved=progress; clocks(24);
        if (!board.standby || progress!=saved || !board.virtual_enable_h)
            $fatal(1,"SD game did not freeze in standby");
        check_outputs(1);
        press_menu(); release_menu(); clocks(20);
        if (board.standby || progress<=saved || !board.virtual_enable_h)
            $fatal(1,"SD game did not resume its existing session");
        check_outputs(0);
        $display("PASS SD-only standby: game clock held with no cartridge, virtual session retained, wake resumes");

        // Battery-save quiesce can leave a serviced SD read asserted while
        // the snapshot engine waits for the clock to stop before restoring.
        force board.u_emu_system_top.sleep_savestate=snapshot_sleep;
        force board.u_emu_system_top.virtual_quiesced_h=virtual_read_granted;
        force board.u_emu_system_top.wr=write_cycle;
        force board.u_emu_system_top.DMA_on=dma_active;
        force board.u_emu_system_top.game_cart_wr=cart_write_n;
        force board.u_emu_system_top.game_cart_input_dir=cart_input_mode;
        read_cycle=1; snapshot_active=1; snapshot_sleep=1;
        check_snapshot_keeps_clock("an ungranted SD read");
        virtual_read_granted=1;
        snapshot_active=0;
        check_snapshot_keeps_clock("a read outside an active snapshot");
        snapshot_active=1;
        force board.virtual_enable_h=0;
        check_snapshot_keeps_clock("a physical read");
        force board.virtual_enable_h=1;
        write_cycle=1;
        check_snapshot_keeps_clock("a core write");
        write_cycle=0; dma_active=1;
        check_snapshot_keeps_clock("active DMA");
        dma_active=0; cart_write_n=0;
        check_snapshot_keeps_clock("an active cartridge write strobe");
        cart_write_n=1; cart_input_mode=0;
        check_snapshot_keeps_clock("cartridge output direction");
        cart_input_mode=1;
        clocks(12);
        if (!board.u_emu_system_top.cart_frozen || board.u_emu_system_top.rd !== 1'b1)
            $fatal(1,"serviced SD read blocked snapshot clock pause");
        saved=progress; clocks(12);
        if (progress!=saved) $fatal(1,"snapshot clock kept advancing while frozen");
        snapshot_sleep=0; snapshot_active=0; virtual_read_granted=0; read_cycle=0;
        clocks(20);
        if (board.u_emu_system_top.cart_frozen || progress<=saved)
            $fatal(1,"snapshot clock failed to resume");
        $display("PASS battery-quiesced SD read permits snapshot pause with DMA and write guards");

        // A real power switch/reset always clears the volatile session.
        press_menu(); timer_ticks(150); release_menu(); power_off=1; clocks(3);
        if(board.standby || !board.menuDisabled) $fatal(1,"power switch kept stale state");
        $display("PASS MENU short/long/chord, sleep at 150 ticks, held-key consumption, snapshot and cartridge arbitration, retained CPU enables, LCD/PCM/USB CDC and switch reset");
        $finish;
    end
    initial begin #1000000; $fatal(1,"standby timeout"); end
endmodule
