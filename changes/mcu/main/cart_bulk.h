#pragma once
#include "driver/spi_master.h"
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"
#include <stdint.h>

enum {
    kCartBulkBlockSize = 1024,
    kVirtualRomBase = 0x080000,
    kVirtualSaveBase = 0x480000,
    kVirtualRomSize = 4 * 1024 * 1024,
    kVirtualSaveSize = 128 * 1024,
};

void CartBulk_Init(spi_device_handle_t spi, SemaphoreHandle_t shared_gate);
esp_err_t CartBulk_WritePSRAMBlock(uint32_t address, const uint8_t data[kCartBulkBlockSize]);
esp_err_t CartBulk_ReadVirtualBlock(uint16_t sequence, uint8_t data[kCartBulkBlockSize]);
