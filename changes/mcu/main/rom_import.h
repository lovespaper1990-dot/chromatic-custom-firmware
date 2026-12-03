#pragma once

#include <stdbool.h>
#include "esp_err.h"

esp_err_t RomImport_Register(void);
bool RomImport_KeepAwake(void);
