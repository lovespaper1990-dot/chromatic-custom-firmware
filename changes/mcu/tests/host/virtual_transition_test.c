#include <assert.h>
#include <stdlib.h>
#ifndef CM_VIRTUAL_CART_SOURCE
#define CM_VIRTUAL_CART_SOURCE "../../main/virtual_cart.c"
#endif
#include CM_VIRTUAL_CART_SOURCE

static uint8_t Ram[8192], Snapshot[8192];
static bool Paused, Requested, Dirty, FailRead;
static unsigned Polls, Resumes, Blocks;
static uint8_t Block;
static uint16_t Sequence;
static uint32_t RtcState, RtcRestored;
static unsigned RtcRestores;
static uint8_t ExpectedSaveByte;
static size_t UploadedSaveBytes;

esp_err_t CartBulk_WritePSRAMBlock(uint32_t address, const uint8_t *data)
{
    assert(address == kSaveBase + UploadedSaveBytes);
    for (unsigned i = 0; i < kCartBulkBlockSize; ++i)
        assert(data[i] == ExpectedSaveByte);
    UploadedSaveBytes += kCartBulkBlockSize;
    return ESP_OK;
}

void RomBrowserUI_SetProgress(uint32_t value, uint32_t total)
{
    assert(value <= total && value == UploadedSaveBytes);
}

static void GameTick(void) { if (!Paused) { ++Ram[0]; Dirty = true; } }
void vTaskDelay(TickType_t ticks) { (void)ticks; GameTick(); }
TickType_t xTaskGetTickCount(void) { return 0; }
esp_err_t CartLink_VirtualCommand(uint8_t command, uint16_t config,
                                 uint8_t high, CartLinkResponse_t *response)
{
    if (command == kVirtualCommandQuiesce) { Requested = true; Polls = 0; }
    if (command == kVirtualCommandResume) { Requested = Paused = false; ++Resumes; }
    if (command == kVirtualCommandStatus && Requested && ++Polls == 3) Paused = true;
    GameTick();
    memset(response, 0, sizeof(*response)); response->Count = 4;
    response->Data[0] = kVirtualStatusEnabled | (Dirty ? kVirtualStatusSavePending : 0);
    response->Data[1] = Paused ? kVirtualStatusQuiesced >> 8 : 0;
    if (command == kVirtualCommandSaveBlock) {
        Block = high; Sequence = config; ++Blocks;
        if (Block == 0) { memcpy(Snapshot, Ram, sizeof(Ram)); Dirty = false; }
    }
    if (command == kVirtualCommandRtcSnapshot) {
        assert(Paused);
        for (unsigned i = 0; i < 4; ++i)
            response->Data[i] = (uint8_t)(RtcState >> (8 * i));
    }
    if (command == kVirtualCommandRtcRestoreLow) {
        assert(RtcRestores++ == 0);
        RtcRestored = config;
    }
    if (command == kVirtualCommandRtcRestoreHigh) {
        assert(RtcRestores++ == 1);
        RtcRestored |= (uint32_t)config << 16;
    }
    return ESP_OK;
}
esp_err_t CartBulk_ReadVirtualBlock(uint16_t sequence, uint8_t *data)
{
    assert(sequence == Sequence && Block < 8);
    GameTick();
    if (FailRead) return ESP_ERR_TIMEOUT;
    memcpy(data, Snapshot + 1024 * Block, 1024);
    return ESP_OK;
}
static void TestSramTransition(const char *directory)
{
    Active = true; ActiveInfo.RamSize = sizeof(Ram);
    ActiveInfo.Mapper.Kind = kCartMapper_Mbc5; ActiveInfo.Mapper.HasBattery = true;
    snprintf(ActiveSavePath, sizeof(ActiveSavePath), "%s/game.gb.sav", directory);
    for (unsigned i = 0; i < sizeof(Ram); ++i) Ram[i] = i * 7 + 3;
    Dirty = true;
    assert(VirtualCart_PrepareBatterySnapshotRestore() == SNAP_OK);
    assert(Paused && Blocks == 8 && Resumes == 0);
    FILE *file = fopen(ActiveSavePath, "rb"); assert(file);
    uint8_t published[8192]; assert(fread(published, sizeof(published), 1, file) == 1);
    assert(fgetc(file) == EOF); fclose(file);
    assert(!memcmp(published, Ram, sizeof(Ram)));
    memset(Ram, 0x38, sizeof Ram); // Simulated incoming snapshot SRAM.
    assert(VirtualCart_ResumeAfterSnapshotRestore() == SNAP_OK);
    assert(!Paused && Resumes == 1);
    GameTick(); FailRead = true;
    assert(VirtualCart_PrepareBatterySnapshotRestore() == SNAP_IO);
    assert(!Paused && Resumes == 2 && Active);
    file = fopen(ActiveSavePath, "rb"); assert(file);
    uint8_t retained[8192]; assert(fread(retained, sizeof(retained), 1, file) == 1); fclose(file);
    assert(!memcmp(retained, published, sizeof(retained)));
    assert(unlink(ActiveSavePath) == 0);
    puts("PASS: SRAM export quiesces the game, and a failed read preserves the published save");
}

static void TestRtcTransition(const char *directory)
{
    char rom[kPathSize], old[kPathSize], selected[kPathSize];
    assert(snprintf(rom, sizeof(rom), "%s/game.gb", directory) > 0);
    assert(MakeSidecarPath(rom, ".rtc", ActiveRtcPath) == ESP_OK);
    assert(MakeSidecarPath(ActiveRtcPath, ".old", old) == ESP_OK);
    ActiveInfo = (VirtualCartInfo_t){0};
    ActiveInfo.Mapper.Kind = kCartMapper_Mbc3;
    ActiveInfo.Mapper.HasRtc = true;
    ActiveRtcSupported = true;
    const uint8_t registers[] = {59, 58, 23, 0xff, 0xc1};
    RtcState = CartRtc_FromRegisters(registers);
    assert(CartRtc_IsStateValid(RtcState));
    assert(PersistActiveDataForTransition() == ESP_OK);
    assert(Paused);

    // Simulate a reset between renaming the previous generation and publishing
    // the replacement. The previous clock must survive and be restored.
    assert(rename(ActiveRtcPath, old) == 0);
    uint32_t loaded = 0;
    bool present = false;
    assert(LoadRtcState(rom, &ActiveInfo, selected, &loaded, &present) == ESP_OK);
    assert(present && loaded == RtcState);
    assert(!strcmp(selected, ActiveRtcPath));
    assert(access(old, F_OK) != 0 && errno == ENOENT);
    assert(RestoreRtcState(&ActiveInfo, loaded, true) == ESP_OK);
    assert(RtcRestores == 2 && RtcRestored == RtcState);
    assert(RestoreRtcState(&ActiveInfo, 60, true) == ESP_ERR_INVALID_ARG);
    assert(unlink(ActiveRtcPath) == 0);
    puts("PASS: RTC state is saved, recovered after interrupted publication, and restored");
}

static void WriteSave(const char *path, uint8_t value, size_t size)
{
    FILE *file = fopen(path, "wb");
    assert(file);
    uint8_t bytes[sizeof(Ram)];
    assert(size <= sizeof(bytes));
    memset(bytes, value, size);
    assert(fwrite(bytes, size, 1, file) == 1 && fclose(file) == 0);
}

static void TestSaveNames(const char *directory)
{
    char gb[kPathSize], gbc[kPathSize], gbSave[kPathSize], gbcSave[kPathSize];
    char old[kPathSize], temp[kPathSize], legacy[kPathSize], legacyOld[kPathSize];
    char selected[kPathSize];
    assert(snprintf(gb, sizeof(gb), "%s/game.gb", directory) > 0);
    assert(snprintf(gbc, sizeof(gbc), "%s/game.gbc", directory) > 0);
    assert(MakeSidecarPath(gb, ".sav", gbSave) == ESP_OK);
    assert(MakeSidecarPath(gbc, ".sav", gbcSave) == ESP_OK);
    assert(MakeSidecarPath(gbSave, ".old", old) == ESP_OK);
    assert(MakeSidecarPath(gbSave, ".tmp", temp) == ESP_OK);
    assert(snprintf(legacy, sizeof(legacy), "%s/game.sav", directory) > 0);
    assert(MakeSidecarPath(legacy, ".old", legacyOld) == ESP_OK);
    WriteSave(old, 0x37, sizeof(Ram));
    WriteSave(gbcSave, 0xa1, sizeof(Ram));
    WriteSave(temp, 0x93, sizeof(Ram));
    WriteSave(legacy, 0x55, sizeof(Ram));
    WriteSave(legacyOld, 0x66, sizeof(Ram));

    const VirtualCartInfo_t info = {
        .Mapper = {.Kind = kCartMapper_Mbc5, .HasBattery = true},
        .RamSize = sizeof(Ram),
    };
    ExpectedSaveByte = 0x37;
    UploadedSaveBytes = 0;
    assert(UploadSave(gb, &info, selected) == ESP_OK);
    assert(!strcmp(selected, gbSave) && UploadedSaveBytes == sizeof(Ram));
    assert(access(old, F_OK) != 0 && errno == ENOENT);

    ExpectedSaveByte = 0xa1;
    UploadedSaveBytes = 0;
    assert(UploadSave(gbc, &info, selected) == ESP_OK);
    assert(!strcmp(selected, gbcSave) && UploadedSaveBytes == sizeof(Ram));

    assert(unlink(gbSave) == 0);
    ExpectedSaveByte = 0xff;
    UploadedSaveBytes = 0;
    assert(UploadSave(gb, &info, selected) == ESP_OK);
    assert(!strcmp(selected, gbSave) && UploadedSaveBytes == sizeof(Ram));

    WriteSave(gbSave, 0xc7, 1);
    UploadedSaveBytes = 0;
    assert(UploadSave(gb, &info, selected) == ESP_ERR_INVALID_SIZE);
    assert(UploadedSaveBytes == 0);
    assert(unlink(gbSave) == 0 && unlink(gbcSave) == 0);
    assert(unlink(temp) == 0 && unlink(legacy) == 0 && unlink(legacyOld) == 0);
    puts("PASS: GB and GBC files have independent saves and ignore legacy and temporary files");
}

int main(void)
{
    char directory[] = "/tmp/chromatic-transition-XXXXXX";
    assert(mkdtemp(directory));
    TestSramTransition(directory);
    TestRtcTransition(directory);
    TestSaveNames(directory);
    assert(rmdir(directory) == 0);
    return 0;
}
