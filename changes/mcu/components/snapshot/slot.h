#pragma once
#include <stdint.h>
#include <stdbool.h>

enum {
    SNAP_CORE_WORDS = 6245, SNAP_WORDS = SNAP_CORE_WORDS + 64,
    SNAP_WORD_BYTES = 8, SNAP_ID_BYTES = 8, SNAP_SLOT_COUNT = 3,
    SNAP_MAPPER_WORD = 64
};
enum { SNAP_VIRTUAL_DIGEST_BYTES = 32 };
typedef struct {
    uint8_t digest[SNAP_VIRTUAL_DIGEST_BYTES];
    uint8_t cart_type;
    uint8_t ram_code;
} snap_virtual_spec_t;
static inline uint16_t snap_virtual_word_count(uint8_t cart_type, uint8_t ram_code)
{
    switch (cart_type) {
    case 0: case 1: case 0x19:
        return ram_code == 0 ? SNAP_WORDS : 0;
    case 2: case 3: case 0x1a: case 0x1b:
        if (ram_code == 2) return SNAP_CORE_WORDS + 8192 / SNAP_WORD_BYTES;
        if (ram_code == 3) return SNAP_CORE_WORDS + 32768 / SNAP_WORD_BYTES;
    }
    return 0;
}
typedef enum { SNAP_OK, SNAP_EMPTY, SNAP_INVALID, SNAP_IO, SNAP_LINK, SNAP_UNSUPPORTED, SNAP_WRONG, SNAP_BUSY, SNAP_HW } snap_result_t;
typedef snap_result_t (*snap_word_fn)(uint16_t index, uint8_t word[SNAP_WORD_BYTES]);
/* NULL spec selects the physical cartridge timing format. */
bool snap_stream_word_valid(const snap_virtual_spec_t *spec, uint16_t index,
                            const uint8_t word[SNAP_WORD_BYTES]);
uint16_t snap_word_count(const uint8_t id[SNAP_ID_BYTES]);
bool snap_is_virtual_identity(const uint8_t id[SNAP_ID_BYTES]);
bool snap_virtual_identity_matches(const uint8_t id[SNAP_ID_BYTES], const snap_virtual_spec_t *spec);
/* Explicit maintenance copy for a known cartridge after identity normalization.
 * Source files stay intact and any existing target causes its whole slot to skip. */
snap_result_t snap_import_slots(const char *directory, const uint8_t old_id[SNAP_ID_BYTES],
                                const uint8_t new_id[SNAP_ID_BYTES]);
/* Capture has already finished, or restore will be issued only after this returns OK. */
snap_result_t snap_slot_for_number(const char *directory, const uint8_t id[SNAP_ID_BYTES],
                                   unsigned slot_number, bool loading, snap_word_fn transfer);
snap_result_t snap_virtual_slot_for_number(const char *directory,
                                           const snap_virtual_spec_t *spec,
                                           unsigned slot_number, bool loading, snap_word_fn transfer);
/* The original API and on-card paths refer to slot 1. */
snap_result_t snap_slot(const char *directory, const uint8_t id[SNAP_ID_BYTES],
                        bool loading, snap_word_fn transfer);
