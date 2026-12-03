#if defined(__APPLE__)
#define _DARWIN_C_SOURCE
#endif

#include "rom_import_core.h"

#include <assert.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static bool valid_name(const char *name)
{
    return RomImportCore_Name((const uint8_t *)name, strlen(name));
}

static bool present(const char *path)
{
    struct stat st;
    return stat(path, &st) == 0;
}

static void create_file(const char *path, const char *data)
{
    const size_t length = strlen(data);
    int fd = open(path, O_WRONLY | O_CREAT | O_EXCL, 0600);
    assert(fd >= 0);
    assert(write(fd, data, length) == (ssize_t)length);
    assert(close(fd) == 0);
}

static void expect_contents(const char *path, const char *data)
{
    char bytes[64];
    int fd = open(path, O_RDONLY);
    assert(fd >= 0);
    assert(read(fd, bytes, sizeof(bytes)) == (ssize_t)strlen(data));
    assert(memcmp(bytes, data, strlen(data)) == 0);
    assert(close(fd) == 0);
}

// POSIX rename can replace a target. FatFs rechecks the destination itself
// and returns EEXIST. Preserve that contract in this portable test.
static int publish(const char *from, const char *to)
{
    if (link(from, to) != 0) return -1;
    return unlink(from);
}

static int fail_publish(const char *from, const char *to)
{
    (void)from;
    (void)to;
    errno = EIO;
    return -1;
}

int main(void)
{
    uint32_t integer;
    uint8_t bytes[ROM_IMPORT_CHUNK];
    size_t length;
    assert(RomImportCore_Uint("4294967295", &integer) && integer == UINT32_MAX);
    assert(!RomImportCore_Uint("4294967296", &integer));
    assert(!RomImportCore_Uint("-1", &integer) && !RomImportCore_Uint("", &integer));
    assert(RomImportCore_Hex("aB019f", bytes, sizeof(bytes), &length));
    assert(length == 3 && bytes[0] == 0xab && bytes[1] == 0x01 && bytes[2] == 0x9f);
    assert(!RomImportCore_Hex("abc", bytes, sizeof(bytes), &length));
    assert(!RomImportCore_Hex("abcdef", bytes, 2, &length));
    assert(strcmp(RomImportCore_Result(ROMIO_SD), "NO_SD") == 0);

    const char *name = "塞尔达 星之海洋🕹.GBC";
    assert(valid_name(name));
    assert(!valid_name("../逃逸.gb") && !valid_name("目录/星.gbc") && !valid_name("a\\b.gb"));
    assert(!valid_name("c:逃逸.gb") && !valid_name("test.gb ") && !valid_name(" test.gb"));
    assert(!valid_name("test.gb.sav") && !valid_name(".gb") && !valid_name(".hidden.gb"));
    assert(!valid_name("bad\xc0\xaf.gb") && !valid_name("bad\xed\xa0\x80.gb"));
    assert(!valid_name("bad\xf0\x9f.gb") && !valid_name("bad\xc2\x85.gb"));
    const uint8_t embedded_nul[] = {'x', 0, '.', 'g', 'b'};
    assert(!RomImportCore_Name(embedded_nul, sizeof(embedded_nul)));
    char maximum[ROM_IMPORT_MAX_NAME + 2];
    memset(maximum, 'x', sizeof(maximum));
    memcpy(maximum + ROM_IMPORT_MAX_NAME - 4, ".gbc", 5);
    assert(valid_name(maximum));
    memcpy(maximum + ROM_IMPORT_MAX_NAME - 3, ".gbc", 5);
    assert(!valid_name(maximum));

    char root[] = "/tmp/chromatic-romio-test-XXXXXX";
    assert(mkdtemp(root) != NULL);
    char final[ROM_IMPORT_PATH], sidecar[ROM_IMPORT_PATH];
    assert(snprintf(final, sizeof(final), "%s/%s", root, name) > 0);
    assert(snprintf(sidecar, sizeof(sidecar), "%s/%s.sav.old", root, name) > 0);

    rom_import_t state = {0};
    const uint8_t data[] = "123456789";
    const uint32_t crc = UINT32_C(0xcbf43926);
    assert(RomImportCore_Begin(&state, root, "../bad.gb", 9, crc, 1) == ROMIO_NAME);
    assert(RomImportCore_Begin(&state, root, name, 0, crc, 1) == ROMIO_LENGTH);
    assert(RomImportCore_Begin(&state, root, name, ROM_IMPORT_MAX_SIZE + 1, crc, 1) == ROMIO_LENGTH);
    assert(RomImportCore_Begin(&state, root, name, 9, crc, 1) == ROMIO_OK);
    assert(RomImportCore_Write(&state, 1, data, 3) == ROMIO_OFFSET);
    assert(RomImportCore_Write(&state, 0, data, 10) == ROMIO_LENGTH);
    assert(RomImportCore_Write(&state, 0, data, 3) == ROMIO_OK);
    assert(RomImportCore_End(&state, publish, NULL) == ROMIO_LENGTH);
    assert(!present(state.temp_path) && !present(final));

    assert(RomImportCore_Begin(&state, root, name, 9, crc, 2) == ROMIO_OK);
    assert(RomImportCore_Write(&state, 0, data, 9) == ROMIO_OK);
    assert(RomImportCore_Abort(&state) == ROMIO_OK);
    assert(!present(state.temp_path) && !present(final));
    assert(RomImportCore_Write(&state, 9, data, 1) == ROMIO_STATE);
    assert(RomImportCore_Begin(&state, root, name, 9, crc ^ 1, 3) == ROMIO_OK);
    assert(RomImportCore_Write(&state, 0, data, 9) == ROMIO_OK);
    assert(RomImportCore_End(&state, publish, NULL) == ROMIO_CRC);
    assert(!present(state.temp_path) && !present(final));

    assert(RomImportCore_Begin(&state, root, name, 9, crc, 4) == ROMIO_OK);
    assert(RomImportCore_Write(&state, 0, data, 9) == ROMIO_OK);
    int fd = open(state.temp_path, O_WRONLY);
    assert(fd >= 0 && write(fd, "!", 1) == 1 && close(fd) == 0);
    assert(RomImportCore_End(&state, publish, NULL) == ROMIO_CRC);
    assert(!present(state.temp_path) && !present(final));

    create_file(sidecar, "old save");
    assert(RomImportCore_Begin(&state, root, name, 9, crc, 5) == ROMIO_SAVE_EXISTS);
    expect_contents(sidecar, "old save");
    assert(unlink(sidecar) == 0);
    assert(RomImportCore_Begin(&state, root, name, 9, crc, 6) == ROMIO_OK);
    assert(RomImportCore_Write(&state, 0, data, 9) == ROMIO_OK);
    create_file(final, "existing");
    assert(RomImportCore_End(&state, publish, NULL) == ROMIO_EXISTS);
    assert(RomImportCore_Begin(&state, root, name, 9, crc, 7) == ROMIO_EXISTS);
    expect_contents(final, "existing");
    assert(unlink(final) == 0);

    assert(RomImportCore_Begin(&state, root, name, 9, crc, 8) == ROMIO_OK);
    assert(RomImportCore_Write(&state, 0, data, 9) == ROMIO_OK);
    assert(RomImportCore_End(&state, fail_publish, NULL) == ROMIO_IO);
    assert(present(state.temp_path) && !present(final));
    assert(RomImportCore_Begin(&state, root, name, 9, crc, 8) == ROMIO_BUSY);
    assert(unlink(state.temp_path) == 0);

    assert(RomImportCore_Begin(&state, root, name, 9, crc, 9) == ROMIO_OK);
    assert(RomImportCore_Write(&state, 0, data, 2) == ROMIO_OK);
    assert(RomImportCore_Write(&state, 2, data + 2, 7) == ROMIO_OK);
    assert(RomImportCore_End(&state, publish, NULL) == ROMIO_OK);
    assert(!present(state.temp_path));
    expect_contents(final, "123456789");
    assert(unlink(final) == 0);
    assert(rmdir(root) == 0);
    printf("PASS ROMIO: Unicode, paths, limits, owned cleanup, CRC/readback, conflict and checked publish\n");
    return 0;
}
