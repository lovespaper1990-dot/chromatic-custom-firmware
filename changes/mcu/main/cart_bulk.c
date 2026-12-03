// ChroMagic virtual cartridge QSPI protocol (GPL-3.0).
#include "cart_bulk.h"
#include "esp_attr.h"
#include "esp_rom_sys.h"
#include "esp_timer.h"
#include "freertos/task.h"
#include <stdbool.h>
#include <stdio.h>
#include <string.h>

enum {
    kReadCommand = 0x155,
    kWriteCommand = 0x7ff,
    kUploadStatusAddress = 0x43420800,
    kSaveBlockAddress = 0x43421000,
    kMetadataSize = 12,
};
static spi_device_handle_t device;
static SemaphoreHandle_t bus_gate;
static uint8_t upload_sequence;
static DMA_ATTR uint8_t upload[kCartBulkBlockSize];
static DMA_ATTR uint8_t response[kMetadataSize + kCartBulkBlockSize];

void CartBulk_Init(spi_device_handle_t spi, SemaphoreHandle_t shared_gate)
{
    device = spi;
    bus_gate = shared_gate;
}

static esp_err_t read_qspi(uint32_t address, size_t bytes)
{
    spi_transaction_t transaction = {
        .flags = SPI_TRANS_MODE_QIO, .cmd = kReadCommand, .addr = address,
        .rxlength = bytes * 8, .rx_buffer = response,
    };
    return spi_device_transmit(device, &transaction);
}

static bool valid_metadata(unsigned expected_sequence)
{
    return response[0] == 'C' && response[1] == 'B' && response[2] == 1 &&
           response[3] == 1 && response[4] == (uint8_t)expected_sequence &&
           response[5] == (uint8_t)(expected_sequence >> 8) &&
           response[6] == 0 && response[7] == 4;
}

static esp_err_t wait_upload(bool check_sequence, uint8_t seq)
{
    const int64_t deadline = esp_timer_get_time() + 250000;
    unsigned attempts = 0;
    do {
        const esp_err_t result = read_qspi(kUploadStatusAddress, 8);
        if (result != ESP_OK) return result;
        if (valid_metadata(check_sequence ? seq : response[4])) return ESP_OK;
        // Allow BT and filesystem tasks to run under PSRAM contention.
        if (++attempts % 8 == 0) vTaskDelay(1);
    } while (esp_timer_get_time() < deadline);
    printf("VIRTUAL_CART_BULK phase=%s seq=%u meta=%02x%02x%02x%02x%02x%02x%02x%02x\n",
           check_sequence ? "ack" : "ready", seq,
           response[0], response[1], response[2], response[3],
           response[4], response[5], response[6], response[7]);
    return ESP_ERR_TIMEOUT;
}

esp_err_t CartBulk_WritePSRAMBlock(uint32_t address, const uint8_t data[kCartBulkBlockSize])
{
    if (!data || address < kVirtualRomBase ||
        address >= kVirtualSaveBase + kVirtualSaveSize ||
        address % kCartBulkBlockSize) return ESP_ERR_INVALID_ARG;
    if (!bus_gate || xSemaphoreTake(bus_gate, pdMS_TO_TICKS(250)) != pdTRUE) {
        printf("VIRTUAL_CART_BULK phase=bus-lock\n");
        return ESP_ERR_TIMEOUT;
    }
    if (++upload_sequence > 0x7f) upload_sequence = 1;
    memcpy(upload, data, sizeof upload);
    spi_transaction_t transaction = {
        .flags = SPI_TRANS_MODE_QIO, .cmd = kWriteCommand,
        .addr = address | ((uint32_t)upload_sequence << 24),
        .length = sizeof upload * 8, .tx_buffer = upload,
    };
    esp_rom_delay_us(1);
    // A queued OSD frame can still be retiring in FPGA PSRAM after ESP SPI
    // completes. Wait for its last write before starting a counted upload.
    esp_err_t result = wait_upload(false, 0);
    if (result == ESP_OK) result = spi_device_transmit(device, &transaction);
    if (result == ESP_OK) result = wait_upload(true, upload_sequence);
    xSemaphoreGive(bus_gate);
    return result;
}

esp_err_t CartBulk_ReadVirtualBlock(uint16_t sequence, uint8_t data[kCartBulkBlockSize])
{
    if (!data) return ESP_ERR_INVALID_ARG;
    if (!bus_gate || xSemaphoreTake(bus_gate, pdMS_TO_TICKS(250)) != pdTRUE)
        return ESP_ERR_TIMEOUT;
    esp_err_t result = ESP_ERR_TIMEOUT;
    for (unsigned attempt = 0; attempt < 25; ++attempt) {
        result = read_qspi(kSaveBlockAddress, sizeof response);
        if (result != ESP_OK) break;
        if (valid_metadata(sequence)) {
            memcpy(data, response + kMetadataSize, kCartBulkBlockSize);
            result = read_qspi(kSaveBlockAddress, sizeof response);
            if (result != ESP_OK) break;
            if (valid_metadata(sequence) &&
                !memcmp(data, response + kMetadataSize, kCartBulkBlockSize)) break;
        }
        result = ESP_ERR_INVALID_RESPONSE;
        vTaskDelay(1);
    }
    xSemaphoreGive(bus_gate);
    return result;
}
