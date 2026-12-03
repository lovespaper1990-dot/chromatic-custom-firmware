#include "slot.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static unsigned pattern;
static unsigned words;
static bool physical_marker;
static uint16_t stop_capture_at = UINT16_MAX;
static const snap_virtual_spec_t *capture_spec;

static void expected_word(uint16_t index, uint8_t word[SNAP_WORD_BYTES])
{
    for (unsigned byte = 0; byte < SNAP_WORD_BYTES; ++byte)
        word[byte] = (uint8_t)(pattern + index * 13u + byte);
    if (index == 0) {
        const uint8_t magic[] = {0, 0, 0xb0, 0xca};
        memcpy(word, magic, sizeof magic);
    } else if (index == 64) {
        word[0] = 0xc5;
        word[1] = physical_marker ? 7 : capture_spec && capture_spec->cart_type ? 9 : 8;
        if (word[1] == 9) {
            word[2] = capture_spec->cart_type;
            word[3] = capture_spec->ram_code;
            word[4] = word[5] = 0;
        }
    }
}

static snap_result_t capture(uint16_t index, uint8_t word[SNAP_WORD_BYTES])
{
    if (index == stop_capture_at) return SNAP_LINK;
    expected_word(index, word);
    return SNAP_OK;
}

static snap_result_t restore(uint16_t index, uint8_t word[SNAP_WORD_BYTES])
{
    uint8_t expected[SNAP_WORD_BYTES];
    expected_word(index, expected);
    assert(index == words++ && memcmp(expected, word, sizeof expected) == 0);
    return SNAP_OK;
}

static void verify_slot(const char *root, const snap_virtual_spec_t *spec,
                        unsigned slot, unsigned expected_pattern)
{
    pattern = expected_pattern;
    words = 0;
    capture_spec = spec;
    assert(snap_virtual_slot_for_number(root, spec, slot, true, restore) == SNAP_OK);
    assert(words == snap_virtual_word_count(spec->cart_type, spec->ram_code));
}

static void copy_file(const char *source, const char *destination)
{
    FILE *from = fopen(source, "rb");
    FILE *to = fopen(destination, "wb");
    assert(from && to);
    uint8_t bytes[512];
    for (;;) {
        size_t size = fread(bytes, 1, sizeof bytes, from);
        assert(fwrite(bytes, 1, size, to) == size);
        if (size != sizeof bytes) break;
    }
    assert(!ferror(from) && fclose(from) == 0 && fclose(to) == 0);
}

int main(void)
{
    const snap_virtual_spec_t rom_only = {.digest = {[31] = 1}};
    const snap_virtual_spec_t other = {.digest = {[31] = 2}};
    const snap_virtual_spec_t mbc1 = {.digest = {[31] = 3}, .cart_type = 3, .ram_code = 3};
    const snap_virtual_spec_t mbc5 = {.digest = {[31] = 4}, .cart_type = 0x1b, .ram_code = 3};
    const snap_virtual_spec_t mbc1_small_ram = {.digest = {[31] = 5}, .cart_type = 2, .ram_code = 2};
    const snap_virtual_spec_t mbc5_no_ram = {.digest = {[31] = 6}, .cart_type = 0x19};
    const uint8_t sentinel[SNAP_ID_BYTES] = {0, 0, 0, 'S', 'D', 'V', 'S', 1};
    const uint8_t physical_id[SNAP_ID_BYTES] = {0, 0, 0, 0, 0xde, 0xad, 0xbe, 0xef};
    const uint8_t mbc5_id[SNAP_ID_BYTES] = {0xff, 0x1b, 0, 3, 'D', 'V', 'S', 2};
    assert(snap_is_virtual_identity(sentinel) && snap_word_count(sentinel) == 0);
    assert(snap_virtual_identity_matches(sentinel, &rom_only));
    assert(snap_is_virtual_identity(mbc5_id) && snap_word_count(mbc5_id) == 0);
    assert(snap_virtual_identity_matches(mbc5_id, &mbc5));
    assert(!snap_virtual_identity_matches(mbc5_id, &mbc1));
    assert(!snap_virtual_identity_matches(sentinel, &mbc1));
    assert(!snap_virtual_word_count(0x1e, 3) && !snap_virtual_word_count(0x1b, 4));
    assert(!snap_is_virtual_identity(physical_id) && snap_word_count(physical_id) == SNAP_WORDS);

    char directory[] = "/tmp/chromatic-vsnap-XXXXXX";
    assert(mkdtemp(directory));
    char root[64], rom[110], other_dir[110], old[124], next[124], foreign[124], physical[64];
    snprintf(root, sizeof root, "%s/SNAPV", directory);
    snprintf(rom, sizeof rom, "%s/%064x", root, 1);
    snprintf(other_dir, sizeof other_dir, "%s/%064x", root, 2);
    snprintf(old, sizeof old, "%s/SLOT1.S0", rom);
    snprintf(next, sizeof next, "%s/SLOT1.S1", rom);
    snprintf(foreign, sizeof foreign, "%s/SLOT1.S0", other_dir);
    snprintf(physical, sizeof physical, "%s/DEADBEEF.S0", directory);

    assert(snap_virtual_slot_for_number(root, &rom_only, 1, true, restore) == SNAP_EMPTY);
    assert(access(root, F_OK) != 0);
    for (unsigned slot = 1; slot <= SNAP_SLOT_COUNT; ++slot) {
        pattern = slot * 10;
        assert(snap_virtual_slot_for_number(root, &rom_only, slot, false, capture) == SNAP_OK);
    }
    for (unsigned slot = 1; slot <= SNAP_SLOT_COUNT; ++slot)
        verify_slot(root, &rom_only, slot, slot * 10);

    pattern = 11;
    assert(snap_virtual_slot_for_number(root, &rom_only, 1, false, capture) == SNAP_OK);
    verify_slot(root, &rom_only, 1, 11);
    assert(truncate(next, 100) == 0);
    verify_slot(root, &rom_only, 1, 10);
    stop_capture_at = 128;
    assert(snap_virtual_slot_for_number(root, &rom_only, 1, false, capture) == SNAP_LINK);
    stop_capture_at = UINT16_MAX;
    verify_slot(root, &rom_only, 1, 10);

    // A different SHA-256 with an identical prefix cannot read this ROM's data.
    assert(snap_virtual_slot_for_number(root, &other, 1, true, restore) == SNAP_EMPTY);
    assert(mkdir(other_dir, 0777) == 0);
    copy_file(old, foreign);
    words = 0;
    assert(snap_virtual_slot_for_number(root, &other, 1, true, restore) == SNAP_WRONG);
    assert(words == 0);
    assert(snap_virtual_slot_for_number(root, &other, 1, false, capture) == SNAP_WRONG);

    physical_marker = true;
    assert(snap_virtual_slot_for_number(root, &rom_only, 1, false, capture) == SNAP_HW);
    assert(snap_slot_for_number(directory, sentinel, 1, false, capture) == SNAP_UNSUPPORTED);
    assert(snap_slot_for_number(directory, physical_id, 1, false, capture) == SNAP_OK);
    FILE *file = fopen(physical, "rb");
    uint8_t header[4];
    assert(file && fread(header, 1, sizeof header, file) == sizeof header);
    assert(memcmp(header, "CSS\2", sizeof header) == 0 && fclose(file) == 0);
    assert(unlink(foreign) == 0);
    copy_file(physical, foreign);
    assert(snap_virtual_slot_for_number(root, &other, 1, true, restore) == SNAP_WRONG);
    assert(snap_virtual_slot_for_number(root, &other, 1, false, capture) == SNAP_WRONG);
    assert(unlink(physical) == 0);
    copy_file(old, physical);
    assert(snap_slot_for_number(directory, physical_id, 1, true, restore) == SNAP_INVALID);
    physical_marker = false;
    verify_slot(root, &rom_only, 1, 10);

    const snap_virtual_spec_t *const mapped[] = {&mbc1, &mbc5, &mbc1_small_ram, &mbc5_no_ram};
    for (size_t i = 0; i < sizeof mapped / sizeof mapped[0]; ++i) {
        const snap_virtual_spec_t *spec = mapped[i];
        char game[110], mapped_path[124];
        snprintf(game, sizeof game, "%s/%064x", root, spec->digest[31]);
        snprintf(mapped_path, sizeof mapped_path, "%s/SLOT1.S0", game);
        capture_spec = spec;
        assert(snap_virtual_slot_for_number(root, spec, 1, false, capture) == SNAP_OK);
        verify_slot(root, spec, 1, 10);

        uint8_t mapped_header[44];
        FILE *mapped_file = fopen(mapped_path, "rb");
        assert(mapped_file && fread(mapped_header, 1, sizeof mapped_header, mapped_file) == sizeof mapped_header);
        assert(!memcmp(mapped_header, "CSS\4", 4) && !memcmp(mapped_header + 4, spec->digest, 32));
        assert(mapped_header[39] == 1 && mapped_header[40] == spec->cart_type &&
               mapped_header[41] == spec->ram_code && mapped_header[42] == 0 && mapped_header[43] == 0);
        assert(fseek(mapped_file, 0, SEEK_END) == 0);
        assert(ftell(mapped_file) == (long)(48 + SNAP_WORD_BYTES * snap_virtual_word_count(spec->cart_type, spec->ram_code)));
        assert(fclose(mapped_file) == 0);

        snap_virtual_spec_t foreign_spec = *spec;
        foreign_spec.cart_type = spec->cart_type == 3 ? 0x1b : 3;
        foreign_spec.ram_code = 3;
        words = 0;
        assert(snap_virtual_slot_for_number(root, &foreign_spec, 1, false, capture) == SNAP_WRONG);
        assert(snap_virtual_slot_for_number(root, &foreign_spec, 1, true, restore) == SNAP_WRONG);
        assert(words == 0);
        verify_slot(root, spec, 1, 10);
        if (spec == &mbc5) {
            pattern = 11;
            stop_capture_at = SNAP_CORE_WORDS + 128;
            assert(snap_virtual_slot_for_number(root, spec, 1, false, capture) == SNAP_LINK);
            stop_capture_at = UINT16_MAX;
            verify_slot(root, spec, 1, 10);
            snprintf(mapped_path, sizeof mapped_path, "%s/SLOT1.S1", game);
            assert(unlink(mapped_path) == 0);
            snprintf(mapped_path, sizeof mapped_path, "%s/SLOT1.S0", game);
        }
        assert(unlink(mapped_path) == 0 && rmdir(game) == 0);
    }

    assert(unlink(physical) == 0 && unlink(foreign) == 0 && rmdir(other_dir) == 0);
    assert(unlink(next) == 0);
    for (unsigned slot = 1; slot <= SNAP_SLOT_COUNT; ++slot) {
        snprintf(old, sizeof old, "%s/SLOT%u.S0", rom, slot);
        assert(unlink(old) == 0);
    }
    assert(rmdir(rom) == 0 && rmdir(root) == 0 && rmdir(directory) == 0);
    puts("PASS CSS3/CSS4 isolation, MBC1/MBC5 lengths and headers, full identity, independent slots and interrupted generation fallback");
    return 0;
}
