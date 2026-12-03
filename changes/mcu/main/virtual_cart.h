#pragma once

#include "esp_err.h"
#include "slot.h"

#include <stdbool.h>

esp_err_t VirtualCart_Start(const char *pPath);
esp_err_t VirtualCart_Stop(void);
esp_err_t VirtualCart_RequestStop(void);
bool VirtualCart_IsActive(void);
bool VirtualCart_IsBusy(void);
bool VirtualCart_KeepAwake(void);
bool VirtualCart_GetSnapshotIdentity(snap_virtual_spec_t *pSpec);
snap_result_t VirtualCart_PrepareBatterySnapshotRestore(void);
snap_result_t VirtualCart_ResumeAfterSnapshotRestore(void);

esp_err_t VirtualCart_RegisterConsoleCommands(void);
