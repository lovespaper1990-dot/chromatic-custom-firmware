// QSPI_Slave.v

module QSPI_Slave(
    input               QSPI_CLK,
    input               QSPI_CS,
    inout               QSPI_MOSI,
    inout               QSPI_MISO,
    inout               QSPI_WP,
    inout               QSPI_HD,

    
    output              qMenuInit,
    output              qDataValid,
    output      [15:0]  qData,
    output  reg [31:0]  qAddress = 'd0,
    output  reg [9:0]   qLength = 'd0,
    output  reg         qCommand = 'd0,
    output  reg         qMemoryWrite = 0,
    input               upload_permitted,
    input               upload_busy,
    input        [7:0]  upload_completed,
    input               virtual_block_ready,
    input       [15:0]  virtual_block_sequence,
    output reg   [9:0]  virtual_read_address = 0,
    input        [7:0]  virtual_read_data,
    input               snapshot_miso,
    input               snapshot_drive
);

    reg qAddReady = 'd0;
    reg qLenReady = 'd0;

    reg [3:0] qPins_r1 = 'd0;
    reg [7:0] qDataByte = 'd0;
    reg qCyclePhase = 'd0;

    reg qValid = 'd0;
    wire [3:0] qPins = {
                    QSPI_HD,
                    QSPI_WP,
                    QSPI_MISO,
                    QSPI_MOSI};

    reg [7:0] qCycleCount = 'd0;

    // Cart commands carry a nonzero sequence and may write only while a
    // virtual load is prepared, and only inside its ROM/RAM allocation.
    (* ASYNC_REG = "TRUE" *) reg [1:0] upload_allowed_sync = 0;
    (* ASYNC_REG = "TRUE" *) reg [1:0] upload_busy_sync = 0;
    (* ASYNC_REG = "TRUE" *) reg [1:0] virtual_ready_sync = 0;
    always @(posedge QSPI_CLK) begin
        upload_allowed_sync <= {upload_allowed_sync[0], upload_permitted};
        upload_busy_sync <= {upload_busy_sync[0], upload_busy};
        virtual_ready_sync <= {virtual_ready_sync[0], virtual_block_ready};
    end
    wire upload_header = qCommand && qLength == 10'd1023 &&
        upload_allowed_sync[1] && !qAddress[31] && !qAddress[23] &&
        qAddress[30:24] != 0 && qAddress[9:0] == 0 &&
        qAddress[22:0] >= 23'h080000 && qAddress[22:0] < 23'h4a0000;
    // Hold the command class through CS deassertion for the PSRAM writer.
    // A bit error in a snapshot command must not classify it as an OSD write.
    wire osd_header = qCommand && qLength == 10'd1023 &&
                      qAddress[31:10] < 22'd45 && qAddress[9:0] == 0;
    always @(posedge QSPI_CLK)
        if (!QSPI_CS) begin
            if (qCycleCount == 0) qMemoryWrite <= 0;
            else if (qCycleCount == 43) qMemoryWrite <= osd_header || upload_header;
        end

    reg qMenuInit1 = 1'd0;
    reg qMenuInit2 = 1'd0;
    assign qMenuInit = qMenuInit2;

    // ChroMagic virtual SRAM block and uploader status. The payload starts
    // after a 12-byte header. Preserve the upstream dummy-clock alignment.
    wire upload_status_read = !qCommand && qLength == 10'h155 && qAddress == 32'h43420800;
    wire virtual_block_read = !qCommand && qLength == 10'h155 && qAddress == 32'h43421000;
    reg [11:0] response_nibble_index = 0;
    reg [3:0] response_nibble = 0;
    reg response_drive = 0;
    reg response_ready = 0;
    reg [15:0] response_sequence = 0;
    reg [7:0] response_byte;
    always @* begin
        case (response_nibble_index[11:1])
            0: response_byte = "C";
            1: response_byte = "B";
            2: response_byte = 8'd1;
            3: response_byte = {7'd0, response_ready};
            4: response_byte = response_sequence[7:0];
            5: response_byte = response_sequence[15:8];
            6: response_byte = 8'd0;
            7: response_byte = 8'd4;
            8, 9, 10, 11: response_byte = 8'd0;
            default: response_byte = virtual_read_data;
        endcase
    end
    always @(negedge QSPI_CLK or posedge QSPI_CS) begin
        if (QSPI_CS) begin
            response_nibble_index <= 0;
            response_nibble <= 0;
            response_drive <= 0;
            response_ready <= 0;
            response_sequence <= 0;
            virtual_read_address <= 0;
        end else if (qCycleCount >= 46 &&
                     ((upload_status_read && response_nibble_index < 16) ||
                      (virtual_block_read && response_nibble_index < 2072))) begin
            response_drive <= 1;
            if (response_nibble_index == 0) begin
                response_ready <= virtual_block_read ? virtual_ready_sync[1] : !upload_busy_sync[1];
                response_sequence <= virtual_block_read ? virtual_block_sequence : {8'd0, upload_completed};
            end
            response_nibble <= response_nibble_index[0] ? response_byte[3:0] : response_byte[7:4];
            if (response_nibble_index[0] && response_nibble_index >= 25)
                virtual_read_address <= virtual_read_address + 1'b1;
            response_nibble_index <= response_nibble_index + 1'b1;
        end else response_drive <= 0;
    end
    assign QSPI_HD = !QSPI_CS && response_drive ? response_nibble[3] : 1'bz;
    assign QSPI_WP = !QSPI_CS && response_drive ? response_nibble[2] : 1'bz;
    assign QSPI_MOSI = !QSPI_CS && response_drive ? response_nibble[0] : 1'bz;
    assign QSPI_MISO = !QSPI_CS && response_drive ? response_nibble[1] :
                       snapshot_drive ? snapshot_miso : 1'bz;

    always@(posedge QSPI_CLK or posedge QSPI_CS)
    begin
        if(QSPI_CS)
        begin
            qCyclePhase <= 1'd0;
            qValid      <= 1'd0;
            qCycleCount <= 1'd0;
            qCommand    <= 1'd0;
            qAddReady   <= 1'd0;
            qLenReady   <= 1'd0;
        end
        else
        begin
            if(qCycleCount <= 50)
                qCycleCount   <= qCycleCount + 1'd1;
            
            // Command
            if(qCycleCount == 0)
                qCommand <= QSPI_MOSI;

            if((qCycleCount >= 1) && (qCycleCount <= 10))
                qLength <= {qLength[8:0], QSPI_MOSI};
                
            if((qCycleCount >= 11) && (qCycleCount <= 42))
                qAddress <= {qAddress[30:0], QSPI_MOSI};
                
            if(qCycleCount == 11)
                qLenReady <= 1'd1;
            else
                qLenReady <= 1'd0;

            if(qCycleCount == 43)
            begin
                qAddReady <= 1'd1;
                if(osd_header && qAddress == 0) // first display row
                begin
                    qMenuInit1  <=  1'd1;
                    if(qMenuInit1)
                        qMenuInit2 <= 1'd1;
                end
            end
            else
                qAddReady <= 1'd0;
                
            // QSPI data
            if(qMemoryWrite && qCycleCount >= 46)
            begin
                qCyclePhase      <= ~qCyclePhase;
                if(qCyclePhase)
                begin
                    qDataByte   <= {qPins_r1,qPins};
                    qValid      <= 1'd1;
                end
                else
                begin
                    qPins_r1    <= qPins;
                    qValid      <= 1'd0;
                end
            end

        end
    end

    reg [7:0] qDataByte_r1 = 'd0;
    reg QSPI_VALID_phase = 'd0;
    always@(posedge QSPI_CLK or posedge QSPI_CS)
        if(QSPI_CS)
            QSPI_VALID_phase <= 'd0;
        else
            if(qValid)
            begin
                qDataByte_r1 <= qDataByte;
                QSPI_VALID_phase <= ~QSPI_VALID_phase;
            end

    assign qDataValid = qValid&QSPI_VALID_phase;
    assign qData = {qDataByte,qDataByte_r1};

endmodule
