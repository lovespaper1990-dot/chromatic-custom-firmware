#include "rom_identity.h"

#include "mbedtls/sha256.h"

esp_err_t RomIdentity_Read(FILE *rom, uint8_t digest[ROM_IDENTITY_BYTES])
{
    uint8_t buffer[512];
    if (fseek(rom, 0, SEEK_SET) != 0) return ESP_FAIL;

    mbedtls_sha256_context sha256;
    mbedtls_sha256_init(&sha256);
    int result = mbedtls_sha256_starts(&sha256, 0);
    for (size_t count; result == 0 && (count = fread(buffer, 1, sizeof buffer, rom));)
        result = mbedtls_sha256_update(&sha256, buffer, count);
    if (ferror(rom)) result = -1;
    if (result == 0) result = mbedtls_sha256_finish(&sha256, digest);
    mbedtls_sha256_free(&sha256);
    return fseek(rom, 0, SEEK_SET) == 0 && result == 0 ? ESP_OK : ESP_FAIL;
}
