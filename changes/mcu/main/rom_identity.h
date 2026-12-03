#pragma once

#include "esp_err.h"
#include <stdint.h>
#include <stdio.h>

enum { ROM_IDENTITY_BYTES = 32 };

/* Hash the exact ROM contents and rewind for the normal virtual-cart loader. */
esp_err_t RomIdentity_Read(FILE *rom, uint8_t digest[ROM_IDENTITY_BYTES]);
