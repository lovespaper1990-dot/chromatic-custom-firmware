#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

enum {
    ROM_IMPORT_CHUNK = 480,
    ROM_IMPORT_MAX_NAME = 247,
    ROM_IMPORT_MAX_SIZE = 4 * 1024 * 1024,
    ROM_IMPORT_PATH = 320,
};

typedef enum {
    ROMIO_OK, ROMIO_ARG, ROMIO_NAME, ROMIO_BUSY, ROMIO_STATE, ROMIO_OFFSET,
    ROMIO_LENGTH, ROMIO_CRC, ROMIO_EXISTS, ROMIO_SAVE_EXISTS, ROMIO_IO, ROMIO_SD
} romio_result_t;

typedef struct {
    int fd;
    bool open;
    bool owns_temp;
    uint32_t length;
    uint32_t expected_crc;
    uint32_t offset;
    uint32_t crc;
    char final_path[ROM_IMPORT_PATH];
    char temp_path[ROM_IMPORT_PATH];
} rom_import_t;

const char *RomImportCore_Result(romio_result_t result);
bool RomImportCore_Uint(const char *text, uint32_t *output);
bool RomImportCore_Hex(const char *text, uint8_t *output, size_t capacity, size_t *length);
bool RomImportCore_Name(const uint8_t *name, size_t length);
romio_result_t RomImportCore_Begin(rom_import_t *state, const char *root, const char *name,
                                   uint32_t length, uint32_t crc, uint32_t nonce);
romio_result_t RomImportCore_Write(rom_import_t *state, uint32_t offset,
                                   const uint8_t *bytes, size_t length);
/* publish must fail if its destination exists. It returns the normal C rename result. */
romio_result_t RomImportCore_End(rom_import_t *state,
                                 int (*publish)(const char *, const char *),
                                 void (*yield_readback)(void));
romio_result_t RomImportCore_Abort(rom_import_t *state);
