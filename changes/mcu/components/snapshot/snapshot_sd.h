#pragma once
#include <stdbool.h>
#include "esp_err.h"
#include "sdmmc_cmd.h"

#define SDCARD_MOUNT_POINT "/sd"
void SDCard_Init(void);
// The operation may outlive its caller and be completed by a worker task.
bool SDCard_TryReserveOperation(void);
void SDCard_ReleaseOperation(void);
esp_err_t SDCard_Mount(sdmmc_card_t **card);
esp_err_t SDCard_Unmount(sdmmc_card_t *card);
