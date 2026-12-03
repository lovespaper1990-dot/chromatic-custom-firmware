#include "rom_import_core.h"

#include <errno.h>
#include <fcntl.h>
#include <inttypes.h>
#include <stdio.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>
#include <unistd.h>

const char *RomImportCore_Result(romio_result_t result)
{
    const char *const names[] = {
        "OK", "ARG", "NAME", "BUSY", "STATE", "OFFSET",
        "LENGTH", "CRC", "EXISTS", "SAVE_EXISTS", "IO", "NO_SD"
    };
    return names[result];
}

bool RomImportCore_Uint(const char *text, uint32_t *output)
{
    uint32_t value = 0;
    if (!*text) return false;
    while (*text)
    {
        if (*text < '0' || *text > '9') return false;
        const unsigned digit = (unsigned)(*text++ - '0');
        if (value > (UINT32_MAX - digit) / 10) return false;
        value = value * 10 + digit;
    }
    *output = value;
    return true;
}

static int nibble(char c)
{
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

bool RomImportCore_Hex(const char *text, uint8_t *output, size_t capacity, size_t *length)
{
    size_t count = 0;
    while (*text)
    {
        if (count == capacity) return false;
        int high = nibble(*text++);
        int low = nibble(*text);
        if (high < 0 || low < 0) return false;
        ++text;
        output[count++] = (uint8_t)((high << 4) | low);
    }
    *length = count;
    return count != 0;
}

static bool utf8_next(const uint8_t *name, size_t length, size_t *index, uint32_t *output)
{
    const uint8_t lead = name[(*index)++];
    uint32_t value = lead;
    unsigned tails = 0;
    uint32_t minimum = 0;
    if (lead >= 0xc2 && lead <= 0xdf) { value &= 0x1f; tails = 1; minimum = 0x80; }
    else if (lead >= 0xe0 && lead <= 0xef) { value &= 0x0f; tails = 2; minimum = 0x800; }
    else if (lead >= 0xf0 && lead <= 0xf4) { value &= 0x07; tails = 3; minimum = 0x10000; }
    else if (lead >= 0x80) return false;
    if (length - *index < tails) return false;
    for (unsigned i = 0; i < tails; ++i)
    {
        const uint8_t tail = name[(*index)++];
        if ((tail & 0xc0) != 0x80) return false;
        value = (value << 6) | (tail & 0x3f);
    }
    if (value < minimum || value > 0x10ffff || (value >= 0xd800 && value <= 0xdfff))
        return false;
    *output = value;
    return true;
}

static bool has_extension(const uint8_t *name, size_t length, const char *extension)
{
    const size_t suffix_length = strlen(extension);
    return length > suffix_length &&
           strncasecmp((const char *)name + length - suffix_length, extension, suffix_length) == 0;
}

bool RomImportCore_Name(const uint8_t *name, size_t length)
{
    if (length == 0 || length > ROM_IMPORT_MAX_NAME || name[0] == ' ' || name[0] == '.' ||
        name[length - 1] == ' ' || name[length - 1] == '.' ||
        (!has_extension(name, length, ".gb") && !has_extension(name, length, ".gbc")))
        return false;
    for (size_t i = 0; i < length;)
    {
        uint32_t code;
        if (!utf8_next(name, length, &i, &code) ||
            code < 0x20 || (code >= 0x7f && code <= 0x9f) ||
            (code < 0x80 && strchr("\"*/:<>?\\|", (int)code)))
            return false;
    }
    return true;
}

static uint32_t crc_update(uint32_t crc, const uint8_t *bytes, size_t length)
{
    for (size_t i = 0; i < length; ++i)
    {
        crc ^= bytes[i];
        for (unsigned bit = 0; bit < 8; ++bit)
            crc = (crc >> 1) ^ ((crc & 1) ? UINT32_C(0xedb88320) : 0);
    }
    return crc;
}

static romio_result_t destination_free(const char *path)
{
    struct stat st;
    if (stat(path, &st) == 0) return ROMIO_EXISTS;
    if (errno != ENOENT) return ROMIO_IO;
    const char *const suffixes[] = {
        ".sav", ".sav.old", ".sav.tmp", ".rtc", ".rtc.old", ".rtc.tmp",
    };
    for (size_t i = 0; i < sizeof(suffixes) / sizeof(suffixes[0]); ++i)
    {
        char sidecar[ROM_IMPORT_PATH];
        const int size = snprintf(sidecar, sizeof(sidecar), "%s%s", path, suffixes[i]);
        if (size < 0 || size >= (int)sizeof(sidecar)) return ROMIO_NAME;
        if (stat(sidecar, &st) == 0) return ROMIO_SAVE_EXISTS;
        if (errno != ENOENT) return ROMIO_IO;
    }
    return ROMIO_OK;
}

romio_result_t RomImportCore_Begin(rom_import_t *state, const char *root, const char *name,
                                   uint32_t length, uint32_t crc, uint32_t nonce)
{
    if (state->owns_temp) return ROMIO_BUSY;
    if (length == 0 || length > ROM_IMPORT_MAX_SIZE) return ROMIO_LENGTH;
    if (!RomImportCore_Name((const uint8_t *)name, strlen(name))) return ROMIO_NAME;
    const int final_size = snprintf(state->final_path, sizeof(state->final_path), "%s/%s", root, name);
    const int temp_size = snprintf(state->temp_path, sizeof(state->temp_path),
                                   "%s/.chromatic-romio-%08" PRIx32 ".part", root, nonce);
    if (final_size < 0 || final_size >= (int)sizeof(state->final_path) ||
        temp_size < 0 || temp_size >= (int)sizeof(state->temp_path))
        return ROMIO_NAME;

    if (mkdir(root, 0777) != 0 && errno != EEXIST) return ROMIO_IO;
    struct stat st;
    if (stat(root, &st) != 0 || !S_ISDIR(st.st_mode)) return ROMIO_IO;
    const romio_result_t availability = destination_free(state->final_path);
    if (availability != ROMIO_OK) return availability;
    state->fd = open(state->temp_path, O_WRONLY | O_CREAT | O_EXCL, 0666);
    if (state->fd < 0) return errno == EEXIST ? ROMIO_BUSY : ROMIO_IO;
    state->open = true;
    state->owns_temp = true;
    state->length = length;
    state->expected_crc = crc;
    state->offset = 0;
    state->crc = UINT32_MAX;
    return ROMIO_OK;
}

romio_result_t RomImportCore_Write(rom_import_t *state, uint32_t offset,
                                   const uint8_t *bytes, size_t length)
{
    if (!state->open) return ROMIO_STATE;
    if (offset != state->offset) return ROMIO_OFFSET;
    if (length == 0 || length > ROM_IMPORT_CHUNK || length > state->length - offset)
        return ROMIO_LENGTH;
    if (write(state->fd, bytes, length) != (ssize_t)length) return ROMIO_IO;
    state->crc = crc_update(state->crc, bytes, length);
    state->offset += length;
    return ROMIO_OK;
}

romio_result_t RomImportCore_Abort(rom_import_t *state)
{
    romio_result_t result = ROMIO_OK;
    if (state->open && close(state->fd) != 0) result = ROMIO_IO;
    state->open = false;
    if (state->owns_temp && unlink(state->temp_path) != 0 && errno != ENOENT) result = ROMIO_IO;
    state->owns_temp = false;
    return result;
}

static romio_result_t verify_file(const rom_import_t *state, void (*yield_readback)(void))
{
    int fd = open(state->temp_path, O_RDONLY);
    if (fd < 0) return ROMIO_IO;
    uint8_t bytes[2048];
    uint32_t count = 0;
    uint32_t crc = UINT32_MAX;
    romio_result_t result = ROMIO_OK;
    for (;;)
    {
        const ssize_t got = read(fd, bytes, sizeof(bytes));
        if (got <= 0)
        {
            if (got < 0) result = ROMIO_IO;
            break;
        }
        if ((uint32_t)got > state->length - count)
        {
            result = ROMIO_LENGTH;
            break;
        }
        count += (uint32_t)got;
        crc = crc_update(crc, bytes, (size_t)got);
        if (yield_readback && (count % 16384) == 0) yield_readback();
    }
    if (close(fd) != 0 && result == ROMIO_OK) result = ROMIO_IO;
    if (result == ROMIO_OK && count != state->length) result = ROMIO_LENGTH;
    if (result == ROMIO_OK && ~crc != state->expected_crc) result = ROMIO_CRC;
    return result;
}

romio_result_t RomImportCore_End(rom_import_t *state,
                                 int (*publish)(const char *, const char *),
                                 void (*yield_readback)(void))
{
    if (!state->open) return ROMIO_STATE;
    romio_result_t result = ROMIO_OK;
    if (state->offset != state->length) result = ROMIO_LENGTH;
    else if (~state->crc != state->expected_crc) result = ROMIO_CRC;
    else if (fsync(state->fd) != 0) result = ROMIO_IO;
    if (close(state->fd) != 0 && result == ROMIO_OK) result = ROMIO_IO;
    state->open = false;

    if (result == ROMIO_OK) result = verify_file(state, yield_readback);
    if (result == ROMIO_OK) result = destination_free(state->final_path);
    if (result == ROMIO_OK)
    {
        if (publish(state->temp_path, state->final_path) == 0)
            state->owns_temp = false;
        else if (errno == EEXIST)
            result = ROMIO_EXISTS;
        else
        {
            // An I/O failure may interrupt FatFs after adding the new entry.
            // Keep the staging file in that ambiguous state.
            state->owns_temp = false;
            result = ROMIO_IO;
        }
    }
    if (RomImportCore_Abort(state) != ROMIO_OK && result == ROMIO_OK) result = ROMIO_IO;
    return result;
}
