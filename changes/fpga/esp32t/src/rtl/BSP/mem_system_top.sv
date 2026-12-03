// mem_system_top.v

module mem_system_top #(parameter ISSIMU=0)
(
    input snap_request, input [13:0] snap_index, input snap_read,
    input [63:0] snap_out, output [63:0] snap_in, output snap_ack,
    input snap_spi_miso, input snap_spi_drive,
    input               xClk,
    input               fClk,
    input               hClk,
    input               reset,
    
    input               QSPI_CLK,
    inout               QSPI_MOSI,
    inout               QSPI_MISO,
    input               QSPI_CS,
    inout               QSPI_WP,
    inout               QSPI_HD,
    input               virtual_upload_permitted,
    input               virtual_block_ready,
    input        [15:0] virtual_block_sequence,
    output        [9:0] virtual_read_address,
    input         [7:0] virtual_read_data,
    input               virtual_xrequest, virtual_xread,
    input        [22:0] virtual_xaddress,
    input        [15:0] virtual_xwritedata,
    input        [10:0] virtual_xlength,
    output              virtual_xwrite_next, virtual_xdone, virtual_xread_valid,
    output       [15:0] virtual_xreaddata,

    output              PS_CE_N,
    output              PS_CLK,
    inout   [7:0]       PS_DQ,
    inout               PS_DQS,
    
    input               hGBNewLine,
    input   [22:0]      hGBAddress,
    input               hGBWrite,
    input   [15:0]      hGBData,
    
    input               hValid,
    input               hHsync,
    input               hVsync,
    output              qMenuInit,
    output  [15:0]      hWrBurstQ,
    output  [15:0]      hWrBurstQ2,
    
    output              BIST_failed,
    output              BIST_finished
);
    
    localparam RAMPORTCOUNT = 6;
    localparam RAMPORT_BIST = 0;
    localparam RAMPORT_QSPI = 1;
    localparam RAMPORT_FBRD = 2;
    localparam RAMPORT_FBWR = 3;
    localparam RAMPORT_FBRDOSD = 4;
    
    typedef logic tRAMIn_request     [RAMPORTCOUNT];
    typedef logic tRAMIn_RnW         [RAMPORTCOUNT];
    typedef logic [22:0] tRAMIn_addr        [RAMPORTCOUNT];
    typedef logic [15:0] tRAMIn_din         [RAMPORTCOUNT];
    typedef logic [10:0] tRAMIn_burst_length[RAMPORTCOUNT];
                  
    typedef logic tRAMOut_writeNext   [RAMPORTCOUNT];
    typedef logic tRAMOut_done        [RAMPORTCOUNT];
    typedef logic tRAMOut_dout_valid  [RAMPORTCOUNT];

    tRAMIn_request      RAMIn_request;     
    tRAMIn_RnW          RAMIn_RnW;     
    tRAMIn_addr         RAMIn_addr;     
    tRAMIn_din          RAMIn_din;     
    tRAMIn_burst_length RAMIn_burst_length; 
                            
    tRAMOut_writeNext   RAMOut_writeNext; 
    tRAMOut_done        RAMOut_done; 
    tRAMOut_dout_valid  RAMOut_dout_valid; 
   
    wire [15:0] RAM_dout;
    wire BIST_req_read;
    wire BIST_req_write;
    wire [22:0] BIST_addr;
    wire [15:0] BIST_din;
    wire [10:0] BIST_length;
    wire virtual_port_ready = BIST_finished && !BIST_failed;
    assign RAMIn_request[RAMPORT_BIST] = BIST_finished
        ? virtual_port_ready && virtual_xrequest : BIST_req_read | BIST_req_write;
    assign RAMIn_RnW[RAMPORT_BIST] = BIST_finished ? virtual_xread : BIST_req_read;
    assign RAMIn_addr[RAMPORT_BIST] = BIST_finished ? virtual_xaddress : BIST_addr;
    assign RAMIn_din[RAMPORT_BIST] = BIST_finished ? virtual_xwritedata : BIST_din;
    assign RAMIn_burst_length[RAMPORT_BIST] = BIST_finished ? virtual_xlength : BIST_length;
    assign virtual_xwrite_next = virtual_port_ready && RAMOut_writeNext[RAMPORT_BIST];
    assign virtual_xdone = virtual_port_ready && RAMOut_done[RAMPORT_BIST];
    assign virtual_xread_valid = virtual_port_ready && RAMOut_dout_valid[RAMPORT_BIST];
    assign virtual_xreaddata = RAM_dout;
    
    assign RAMIn_RnW[RAMPORT_QSPI]          = 1'b0;
    assign RAMIn_burst_length[RAMPORT_QSPI] = 11'd1024;
    
    assign RAMIn_RnW[RAMPORT_FBRD]          = 1'b1;
    assign RAMIn_burst_length[RAMPORT_FBRD] = 11'd320;
    assign RAMIn_din[RAMPORT_FBRD] = 16'd0;   

    assign RAMIn_RnW[RAMPORT_FBRDOSD]          = 1'b1;
    assign RAMIn_burst_length[RAMPORT_FBRDOSD] = 11'd320;
    assign RAMIn_din[RAMPORT_FBRDOSD] = 16'd0;   

    assign RAMIn_RnW[RAMPORT_FBWR]          = 1'b0;
    assign RAMIn_burst_length[RAMPORT_FBWR] = 11'd320;

    wire RAM_ready;
    localparam RAMPORT_SNAPSHOT = 5;
    assign RAMIn_burst_length[RAMPORT_SNAPSHOT] = 11'd8;
    snapshot_psram u_snapshot_psram (
        .xclk(xClk), .reset(reset), .initialized(BIST_finished && !BIST_failed),
        .request_toggle(snap_request), .index(snap_index), .read_word(snap_read),
        .write_data(snap_out), .read_data(snap_in), .ack_toggle(snap_ack),
        .ram_req(RAMIn_request[RAMPORT_SNAPSHOT]), .ram_read(RAMIn_RnW[RAMPORT_SNAPSHOT]),
        .ram_addr(RAMIn_addr[RAMPORT_SNAPSHOT]), .ram_din(RAMIn_din[RAMPORT_SNAPSHOT]),
        .ram_dout(RAM_dout), .ram_write_next(RAMOut_writeNext[RAMPORT_SNAPSHOT]),
        .ram_valid(RAMOut_dout_valid[RAMPORT_SNAPSHOT]), .ram_done(RAMOut_done[RAMPORT_SNAPSHOT])
    );
    
    MultiPortRamCtrl #(ISSIMU)
    iMultiPortRamCtrl
    (
       .clk_sys            (xClk),      
       .clk_fsys           (fClk),
       .rst                (reset),      
       
       .RAMIn_request      (RAMIn_request),  
       .RAMIn_RnW          (RAMIn_RnW),         
       .RAMIn_addr         (RAMIn_addr),        
       .RAMIn_din          (RAMIn_din),         
       .RAMIn_burst_length (RAMIn_burst_length),
            
       .RAMOut_writeNext   (RAMOut_writeNext),   
       .RAMOut_done        (RAMOut_done),        
       .RAMOut_dout_valid  (RAMOut_dout_valid),  
 
       .ram_ready          (RAM_ready), 
       .ram_dout           (RAM_dout),  
            
       .psram_clk          (PS_CLK), 
       .psram_cs_n         (PS_CE_N),
       .psram_rwds         (PS_DQS),
       .psram_dq           (PS_DQ)
    );
    
    PSRAMBIST_Burst #(
        .BIST_BURSTLENGTH(512), 
        .SHORTTEST(1)
        )
    iPSRAMBIST_Burst
    (
       .clk                  (xClk),  
       .rst                  (reset),
                                    
       .test_finished        (BIST_finished),   
       .test_failed          (BIST_failed),
                                    
       .ram_req_read         (BIST_req_read),
       .ram_req_write        (BIST_req_write),
       .ram_addr             (BIST_addr),    
       .ram_din              (BIST_din),
       .burst_length         (BIST_length),
       .ram_ready            (RAM_ready),
       .ram_writeNext        (RAMOut_writeNext[RAMPORT_BIST]),
       .ram_done             (RAMOut_done[RAMPORT_BIST]),
       .ram_dout             (RAM_dout),
       .ram_dout_valid       (RAMOut_dout_valid[RAMPORT_BIST])
    );  

    wire [15:0] qData;
    wire [31:0] qAddress;
    wire qDataValid;
    wire qMemoryWrite;
    wire upload_busy;
    wire [7:0] upload_completed;

    QSPI_Slave u_QSPI_Slave(
        .QSPI_CLK(QSPI_CLK),
        .QSPI_CS(QSPI_CS),
        .QSPI_MOSI(QSPI_MOSI),
        .QSPI_MISO(QSPI_MISO),
        .QSPI_WP(QSPI_WP),
        .QSPI_HD(QSPI_HD),
        
        .qMenuInit(qMenuInit),
        .qDataValid(qDataValid),
        .qData(qData),
        .qAddress(qAddress),
        .qMemoryWrite(qMemoryWrite),
        .upload_permitted(virtual_upload_permitted),
        .upload_busy(upload_busy), .upload_completed(upload_completed),
        .virtual_block_ready(virtual_block_ready), .virtual_block_sequence(virtual_block_sequence),
        .virtual_read_address(virtual_read_address), .virtual_read_data(virtual_read_data),
        .snapshot_miso(snap_spi_miso),
        .snapshot_drive(snap_spi_drive)
    );

    mm_burst_write u_mm_burst_write(
        .QSPI_CLK(QSPI_CLK),
        .QSPI_CS(QSPI_CS),
        .reset(reset),
        .qAddress(qAddress),
        .qDataValid(qDataValid),
        .qMemoryWrite(qMemoryWrite),
        .qData(qData),

        .xClk(xClk),
        // Standard FIFO uses xRegWrite here (not FWFT FIFO)
        .xRdEn(RAMOut_writeNext[RAMPORT_QSPI]),
        .xDone(RAMOut_done[RAMPORT_QSPI]),
        .xRamReady(BIST_finished),
        .xMcuReqWrite(RAMIn_request[RAMPORT_QSPI]),
        .xDout(RAMIn_din[RAMPORT_QSPI]),
        .xAddress(RAMIn_addr[RAMPORT_QSPI]),
        .xUploadBusy(upload_busy), .xUploadCompletionSequence(upload_completed)
    );
    
    mm_burst_read_to_stream #(
        .base_pointer(23'h10000)
    )   u_mm_burst_read_to_stream(
        .hClk(hClk),
        .hVsync(hVsync),
        .hHsync(hHsync),
        .hValid(hValid),
        .xClk(xClk),
        
        .xRamReady(BIST_finished),
        .xStreamValid(RAMOut_dout_valid[RAMPORT_FBRD]),
        .xStreamData(RAM_dout),
        .xWrBurstDone(RAMOut_done[RAMPORT_FBRD]),
        .xGbReqRead(RAMIn_request[RAMPORT_FBRD]),
        
        .hWrBurstQ(hWrBurstQ),
        .xGbAddress(RAMIn_addr[RAMPORT_FBRD])
    );

    reg hVsync_r1;
    reg hHsync_r1;
    reg hValid_r1;
    always@(posedge hClk)
        begin
        hVsync_r1 <= hVsync;
        hHsync_r1 <= hHsync;
        hValid_r1 <= hValid;
    end

    mm_burst_read_to_stream #(
        .base_pointer(23'h0)
    ) u_mm_burst_read_to_stream_osd(
        .hClk(hClk),
        .hVsync(hVsync_r1),
        .hHsync(hHsync_r1),
        .hValid(hValid_r1),
        .xClk(xClk),
                
        .xRamReady(BIST_finished),
        .xStreamValid(RAMOut_dout_valid[RAMPORT_FBRDOSD]),
        .xStreamData(RAM_dout),
        .xWrBurstDone(RAMOut_done[RAMPORT_FBRDOSD]),
        .xGbReqRead(RAMIn_request[RAMPORT_FBRDOSD]),
        
        .hWrBurstQ(hWrBurstQ2),
        .xGbAddress(RAMIn_addr[RAMPORT_FBRDOSD])
    );

    
    gb_burst_write u_gb_burst_write(
        .hClk(hClk),
        .hVsync(hVsync),
        .hNewLine(hGBNewLine),
        .hAddress(hGBAddress),
        .hWrite(hGBWrite),
        .hData(hGBData),

        .xClk(xClk),
        .xRdEn(RAMOut_writeNext[RAMPORT_FBWR]),
        .xRamReady(BIST_finished),
        .xMcuReqWrite(RAMIn_request[RAMPORT_FBWR]),
        .xDout(RAMIn_din[RAMPORT_FBWR]),
        .xAddress(RAMIn_addr[RAMPORT_FBWR])
    );
    
endmodule
