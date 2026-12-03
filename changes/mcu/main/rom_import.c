#include "rom_import.h"
#include "rom_import_core.h"
#include "fpga_tx.h"
#include "snapshot_sd.h"
#include "virtual_cart.h"

#include "esp_console.h"
#include "esp_random.h"
#include "freertos/FreeRTOS.h"
#include "freertos/queue.h"
#include "freertos/task.h"

#include <inttypes.h>
#include <stdatomic.h>
#include <stdio.h>
#include <string.h>

enum { kIdleTimeoutMs = 30000, kHandshakeWindowMs = 3000 };

typedef enum { kBegin, kData, kEnd, kAbort } RequestType;
typedef struct {
    RequestType type;
    uint32_t value;
    uint32_t crc;
    size_t length;
    uint8_t bytes[ROM_IMPORT_CHUNK];
} Request;
typedef struct {
    romio_result_t result;
    uint32_t value;
} Reply;

static QueueHandle_t CommandQueue;
static QueueHandle_t ReplyQueue;
static atomic_bool TransferActive;
static atomic_uint LastUSBActivity;

bool RomImport_KeepAwake(void)
{
    const TickType_t now = xTaskGetTickCount();
    const TickType_t last = atomic_load(&LastUSBActivity);
    return atomic_load(&TransferActive) || now - last < pdMS_TO_TICKS(kHandshakeWindowMs);
}

static romio_result_t finish_mount(sdmmc_card_t **card, rom_import_t *transfer)
{
    romio_result_t result = RomImportCore_Abort(transfer);
    if (*card)
    {
        if (SDCard_Unmount(*card) != ESP_OK) result = ROMIO_IO;
        *card = NULL;
    }
    SDCard_ReleaseOperation();
    atomic_store(&TransferActive, false);
    return result;
}

static romio_result_t start_mount(sdmmc_card_t **card, rom_import_t *transfer, const Request *request)
{
    if (*card || !SDCard_TryReserveOperation()) return ROMIO_BUSY;
    atomic_store(&TransferActive, true);
    romio_result_t result;
    if (VirtualCart_IsActive()) result = ROMIO_BUSY;
    else if (SDCard_Mount(card) != ESP_OK) result = ROMIO_SD;
    else
        result = RomImportCore_Begin(transfer, SDCARD_MOUNT_POINT "/ROMS",
                                     (const char *)request->bytes, request->value,
                                     request->crc, esp_random());
    if (result != ROMIO_OK) (void)finish_mount(card, transfer);
    return result;
}

static void yield_readback(void)
{
    vTaskDelay(1);
}

static void worker(void *arg)
{
    (void)arg;
    rom_import_t transfer = {0};
    sdmmc_card_t *card = NULL;
    for (;;)
    {
        Request request;
        const TickType_t wait = card ? pdMS_TO_TICKS(kIdleTimeoutMs) : portMAX_DELAY;
        if (xQueueReceive(CommandQueue, &request, wait) != pdTRUE)
        {
            if (card) (void)finish_mount(&card, &transfer);
            continue;
        }

        Reply reply = { .result = ROMIO_OK, .value = 0 };
        switch (request.type)
        {
            case kBegin:
                reply.result = start_mount(&card, &transfer, &request);
                break;
            case kData:
                reply.result = RomImportCore_Write(&transfer, request.value,
                                                   request.bytes, request.length);
                reply.value = transfer.offset;
                if (reply.result == ROMIO_IO && card) (void)finish_mount(&card, &transfer);
                break;
            case kEnd:
                reply.value = transfer.offset;
                // ESP-IDF FAT VFS rename is f_rename, which refuses existing targets.
                reply.result = RomImportCore_End(&transfer, rename, yield_readback);
                if (card)
                {
                    const romio_result_t result = finish_mount(&card, &transfer);
                    if (reply.result == ROMIO_OK) reply.result = result;
                }
                break;
            case kAbort:
                if (card) reply.result = finish_mount(&card, &transfer);
                break;
        }
        (void)xQueueSend(ReplyQueue, &reply, portMAX_DELAY);
    }
}

static romio_result_t parse_begin(Request *request, int argc, char **argv)
{
    uint8_t crc[4];
    size_t crc_length, name_length;
    if (argc != 5 || strlen(argv[3]) != 8 ||
        !RomImportCore_Uint(argv[2], &request->value) ||
        !RomImportCore_Hex(argv[3], crc, sizeof(crc), &crc_length))
        return ROMIO_ARG;
    if (request->value == 0 || request->value > ROM_IMPORT_MAX_SIZE)
        return ROMIO_LENGTH;
    if (!RomImportCore_Hex(argv[4], request->bytes, ROM_IMPORT_MAX_NAME, &name_length) ||
        !RomImportCore_Name(request->bytes, name_length))
        return ROMIO_NAME;
    request->bytes[name_length] = 0;
    request->crc = ((uint32_t)crc[0] << 24) | ((uint32_t)crc[1] << 16) |
                   ((uint32_t)crc[2] << 8) | crc[3];
    return ROMIO_OK;
}

static void send_reply(const char *op, romio_result_t result, bool number, uint32_t value)
{
    if (result != ROMIO_OK)
        printf("\nROMIO ERR %s %s\n", op, RomImportCore_Result(result));
    else if (number)
        printf("\nROMIO OK %s %" PRIu32 "\n", op, value);
    else
        printf("\nROMIO OK %s\n", op);
}

static int console_command(int argc, char **argv)
{
    atomic_store(&LastUSBActivity, xTaskGetTickCount());
    // A console-only wake need not produce the FPGA's brightness message.
    FPGA_Tx_Resume();
    const char *command = argc > 1 ? argv[1] : "";
    if (strcmp(command, "info") == 0)
    {
        if (argc == 2)
            printf("\nROMIO OK INFO 1 %d %d %d\n", ROM_IMPORT_CHUNK,
                   ROM_IMPORT_MAX_NAME, ROM_IMPORT_MAX_SIZE);
        else send_reply("INFO", ROMIO_ARG, false, 0);
        return 0;
    }

    Request request = {0};
    romio_result_t result = ROMIO_OK;
    const char *op;
    if (strcmp(command, "begin") == 0)
    {
        op = "BEGIN";
        request.type = kBegin;
        result = parse_begin(&request, argc, argv);
    }
    else if (strcmp(command, "data") == 0)
    {
        op = "DATA";
        request.type = kData;
        if (argc != 4 || !RomImportCore_Uint(argv[2], &request.value) ||
            !RomImportCore_Hex(argv[3], request.bytes, sizeof(request.bytes), &request.length))
            result = ROMIO_ARG;
    }
    else if (strcmp(command, "end") == 0)
    {
        op = "END";
        request.type = kEnd;
        if (argc != 2) result = ROMIO_ARG;
    }
    else if (strcmp(command, "abort") == 0)
    {
        op = "ABORT";
        request.type = kAbort;
        if (argc != 2) result = ROMIO_ARG;
    }
    else
    {
        send_reply("COMMAND", ROMIO_ARG, false, 0);
        return 0;
    }

    Reply reply = { .result = result, .value = 0 };
    if (result == ROMIO_OK)
    {
        if (xQueueSend(CommandQueue, &request, 0) != pdTRUE) reply.result = ROMIO_BUSY;
        else (void)xQueueReceive(ReplyQueue, &reply, portMAX_DELAY);
    }
    atomic_store(&LastUSBActivity, xTaskGetTickCount());
    send_reply(op, reply.result, request.type != kAbort, reply.value);
    return 0;
}

esp_err_t RomImport_Register(void)
{
    CommandQueue = xQueueCreate(1, sizeof(Request));
    ReplyQueue = xQueueCreate(1, sizeof(Reply));
    if (CommandQueue == NULL || ReplyQueue == NULL) return ESP_ERR_NO_MEM;
    if (xTaskCreate(worker, "rom_import", 6144, NULL, 1, NULL) != pdPASS)
        return ESP_ERR_NO_MEM;
    const esp_console_cmd_t command = {
        .command = "romio",
        .help = "Import a new .gb or .gbc to /ROMS",
        .func = console_command,
    };
    return esp_console_cmd_register(&command);
}
