#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include "slot.h"

/* One synchronous standard-SPI transaction; the owner arbitrates the shared bus. */
typedef bool (*SnapshotSPITransfer)(bool read, uint8_t *packet, size_t bytes);
void Snapshot_AttachSPI(SnapshotSPITransfer transfer);
/* Register at startup. The callback reports the content identity of an eligible
 * running SD ROM. It is sampled while the shared operation reservation is held. */
void Snapshot_AttachVirtualMode(bool (*get_identity)(snap_virtual_spec_t *spec),
                                snap_result_t (*prepare_battery_restore)(void),
                                snap_result_t (*resume_after_restore)(void));
void Snapshot_Init(void);
void Snapshot_Start(bool load);
bool Snapshot_StartSlot(bool load, unsigned slot_number);
bool Snapshot_ListFiles(void);
bool Snapshot_ListVirtualFiles(void);
bool Snapshot_Import(const uint8_t source_id[SNAP_ID_BYTES]);
unsigned Snapshot_OperationSlot(void);
const char *Snapshot_StatusForSlot(unsigned slot_number);
bool Snapshot_Busy(void);
unsigned Snapshot_Percent(void);
uint32_t Snapshot_ElapsedMs(void);
uint32_t Snapshot_PhaseElapsedMs(void);
const char *Snapshot_Status(void);
void Snapshot_OnReply(const uint8_t payload[10]);
void Snapshot_PrintDiagnostics(void);
