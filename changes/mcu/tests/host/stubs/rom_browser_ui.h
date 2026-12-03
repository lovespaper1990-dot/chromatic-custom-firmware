#pragma once

#include "esp_err.h"
#include <stdbool.h>
#include <stdint.h>

void RomBrowserUI_SetProgress(uint32_t Completed, uint32_t Total);
bool RomBrowserUI_SetComplete(void);
void RomBrowserUI_SetError(esp_err_t Error);
