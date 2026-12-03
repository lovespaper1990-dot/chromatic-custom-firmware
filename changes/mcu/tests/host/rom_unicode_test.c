#include "diskio.h"
#include <assert.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "glyphs_under_test.h"

typedef struct { bool is_placeholder; } lv_font_glyph_dsc_t;
static const int osd_cjk;

static bool lv_font_get_glyph_dsc(const int *font, lv_font_glyph_dsc_t *glyph,
                                uint32_t codepoint, uint32_t next)
{
    assert(font == &osd_cjk && next == 0);
    glyph->is_placeholder = true;
    for (size_t i = 0; i < sizeof(glyphs) / sizeof(*glyphs); ++i)
    {
        if (glyphs[i] == codepoint)
        {
            glyph->is_placeholder = false;
            break;
        }
    }
    return true;
}

#include "display_name_under_test.h"

enum { SectorSize = 512, SectorCount = 131072 };
static BYTE *disk;
const PARTITION VolToPart[] = {{0, 0}};

DSTATUS disk_initialize(BYTE drive) { assert(drive == 0); return 0; }
DSTATUS disk_status(BYTE drive) { return disk_initialize(drive); }
DRESULT disk_read(BYTE drive, BYTE *buffer, LBA_t sector, UINT count)
{
    assert(drive == 0 && sector + count <= SectorCount);
    memcpy(buffer, disk + sector * SectorSize, count * SectorSize);
    return RES_OK;
}
DRESULT disk_write(BYTE drive, const BYTE *buffer, LBA_t sector, UINT count)
{
    assert(drive == 0 && sector + count <= SectorCount);
    memcpy(disk + sector * SectorSize, buffer, count * SectorSize);
    return RES_OK;
}
DRESULT disk_ioctl(BYTE drive, BYTE command, void *value)
{
    assert(drive == 0);
    switch (command)
    {
        case GET_SECTOR_COUNT: *(LBA_t *)value = SectorCount; return RES_OK;
        case GET_SECTOR_SIZE: *(WORD *)value = SectorSize; return RES_OK;
        case GET_BLOCK_SIZE: *(DWORD *)value = 1; return RES_OK;
        case CTRL_SYNC: return RES_OK;
        default: return RES_PARERR;
    }
}

void *ff_memalloc(UINT bytes) { return malloc(bytes); }
void ff_memfree(void *memory) { free(memory); }
int ff_mutex_create(int volume) { (void)volume; return 1; }
void ff_mutex_delete(int volume) { (void)volume; }
int ff_mutex_take(int volume) { (void)volume; return 1; }
void ff_mutex_give(int volume) { (void)volume; }
DWORD get_fattime(void) { return 0; }

static void WriteByte(const char *name, BYTE data)
{
    FIL file;
    UINT count = 0;
    assert(f_open(&file, name, FA_CREATE_NEW | FA_WRITE) == FR_OK);
    assert(f_write(&file, &data, 1, &count) == FR_OK && count == 1);
    assert(f_close(&file) == FR_OK);
}

static void ReadByte(const char *name, BYTE expected)
{
    FIL file;
    BYTE data = 0;
    UINT count = 0;
    assert(f_open(&file, name, FA_READ) == FR_OK);
    assert(f_read(&file, &data, 1, &count) == FR_OK);
    assert(count == 1 && data == expected);
    assert(f_close(&file) == FR_OK);
}

static void TestFatFs(void)
{
    FATFS fs;
    BYTE work[4096];
    disk = calloc(SectorCount, SectorSize);
    assert(disk != NULL && FF_LFN_UNICODE == 2);
    const MKFS_PARM options = {.fmt = FM_FAT32 | FM_SFD, .au_size = SectorSize};
    assert(f_mkfs("0:", &options, work, sizeof(work)) == FR_OK);
    assert(f_mount(&fs, "0:", 1) == FR_OK && fs.fs_type == FS_FAT32);
    assert(f_mkdir("0:/ROMS") == FR_OK);
    assert(f_mkdir("0:/ROMS/中文合集") == FR_OK);
    WriteByte("0:/ROMS/中文合集/塞尔达_DX.gBc", 3);
    WriteByte("0:/ROMS/中文合集/塞尔达_DX.gBc.sav", 4);
    WriteByte("0:/ROMS/中文合集/塞尔达_DX.gb.sav", 5);
    WriteByte("0:/ROMS/中文合集/星之海洋-GB.ROM", 6);
    char longName[79 * 3 + sizeof(".gbc")];
    for (size_t i = 0; i < 79; ++i) memcpy(longName + i * 3, "海", 3);
    memcpy(longName + 79 * 3, ".gbc", sizeof(".gbc"));
    char longPath[320];
    assert(snprintf(longPath, sizeof(longPath), "0:/ROMS/中文合集/%s", longName) > 0);
    WriteByte(longPath, 7);
    ReadByte("0:/roms/中文合集/塞尔达_dx.GBC", 3);
    ReadByte("0:/ROMS/中文合集/塞尔达_DX.gbc.SAV", 4);
    ReadByte("0:/ROMS/中文合集/塞尔达_DX.gb.sav", 5);
    ReadByte(longPath, 7);

    FF_DIR folder;
    FILINFO info;
    bool found = false;
    bool foundLongName = false;
    assert(f_opendir(&folder, "0:/ROMS/中文合集") == FR_OK);
    for (;;)
    {
        assert(f_readdir(&folder, &info) == FR_OK);
        if (!info.fname[0]) break;
        if (strcmp(info.fname, "塞尔达_DX.gBc") == 0) found = true;
        if (strcmp(info.fname, longName) == 0) foundLongName = true;
    }
    assert(found && foundLongName);
    assert(f_closedir(&folder) == FR_OK);
    assert(f_mount(NULL, "0:", 0) == FR_OK);
    free(disk);
}

static void TestDisplay(void)
{
    char display[64];
    MakeDisplayName("塞尔达_dx.gBc", false, display);
    assert(strcmp(display, "塞尔达 DX") == 0);
    MakeDisplayName("宝可梦：水晶 🚀", true, display);
    assert(strcmp(display, "[宝可梦：水晶 ?]") == 0);
    MakeDisplayName("A\xe4\xb8" "B.gb", false, display);
    assert(strcmp(display, "A??B") == 0);
    MakeDisplayName("星之海洋星之海洋星之海洋星之海洋星之海洋星之海洋星之海洋.GB",
                    false, display);
    assert(strcmp(display, "星之海洋星之海洋星之海洋星之海洋星之海洋...") == 0);
    MakeDisplayName("星之海洋星之海洋星之海洋星之海洋星之海洋星之海洋星之海洋",
                    true, display);
    assert(strcmp(display, "[星之海洋星之海洋星之海洋星之海洋星之海...]") == 0);
}

int main(void)
{
    TestFatFs();
    TestDisplay();
    puts("PASS: UTF-8 FAT32 directory listing, case-insensitive ROM/sidecar reads and safe CJK truncation");
    return 0;
}
