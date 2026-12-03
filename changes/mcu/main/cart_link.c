// Virtual cartridge command framing is compatible with ChroMagic (GPL-3.0).
#include "cart_link.h"
#include "crc8_sae_j1850.h"
#include "driver/uart.h"
#include "freertos/FreeRTOS.h"
#include "freertos/queue.h"
#include "freertos/semphr.h"
#include <string.h>

static StaticSemaphore_t gate_storage;
static SemaphoreHandle_t gate;
static StaticQueue_t response_storage;
static uint8_t response_bytes[sizeof(CartLinkResponse_t)];
static QueueHandle_t responses;
static uint8_t next_tag = 1;

esp_err_t CartLink_Init(void)
{
    gate = xSemaphoreCreateMutexStatic(&gate_storage);
    responses = xQueueCreateStatic(1, sizeof(CartLinkResponse_t), response_bytes, &response_storage);
    return gate && responses ? ESP_OK : ESP_ERR_NO_MEM;
}

void CartLink_OnResponse(const uint8_t *payload, size_t length)
{
    if (!responses || length < 4 || length > 8 || (payload[0] & 7) != 7 ||
        payload[3] != length - 4)
        return;
    CartLinkResponse_t response = {
        .Tag = payload[1], .Status = payload[2] & 15, .Count = payload[3],
    };
    memcpy(response.Data, payload + 4, response.Count);
    xQueueOverwrite(responses, &response);
}

esp_err_t CartLink_VirtualCommand(uint8_t command, uint16_t config,
                                  uint8_t high, CartLinkResponse_t *response)
{
    if (!gate || !response) return ESP_ERR_INVALID_STATE;
    const TickType_t timeout = pdMS_TO_TICKS(200);
    if (xSemaphoreTake(gate, timeout) != pdTRUE) return ESP_ERR_TIMEOUT;
    uint8_t tag = next_tag++;
    uint8_t frame[12] = {0x8f, 0x0e, 8, 7, tag, 0x56, 0x43,
                         command, config >> 8, config, high, 0};
    const size_t bytes = crc8_sae_j1850_encode(frame, sizeof frame - 1, frame);
    xQueueReset(responses);
    esp_err_t result = ESP_FAIL;
    if (uart_write_bytes(UART_NUM_1, frame, bytes) == (int)bytes) {
        result = ESP_ERR_TIMEOUT;
        const TickType_t start = xTaskGetTickCount();
        for (;;) {
            const TickType_t elapsed = xTaskGetTickCount() - start;
            if (elapsed >= timeout ||
                xQueueReceive(responses, response, timeout - elapsed) != pdTRUE) break;
            if (response->Tag == tag) {
                result = ESP_OK;
                break;
            }
        }
    }
    xSemaphoreGive(gate);
    return result;
}
