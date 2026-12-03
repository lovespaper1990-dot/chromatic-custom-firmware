#pragma once

#include "esp_err.h"
#include <stddef.h>
#include <stdint.h>

typedef struct {
    uint8_t Tag;
    uint8_t Status;
    uint8_t Count;
    uint8_t Data[4];
} CartLinkResponse_t;

esp_err_t CartLink_Init(void);
esp_err_t CartLink_VirtualCommand(uint8_t command, uint16_t config,
                                  uint8_t high, CartLinkResponse_t *response);
void CartLink_OnResponse(const uint8_t *payload, size_t length);
