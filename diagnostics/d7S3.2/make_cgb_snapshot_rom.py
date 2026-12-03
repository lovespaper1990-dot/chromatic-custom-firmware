#!/usr/bin/env python3
"""Build the original, mapper-free CGB snapshot diagnostic without a toolchain."""

import argparse
import hashlib
from pathlib import Path


ROM_SIZE = 32 * 1024
ENTRY = 0x150
# The boot protocol checks these header bytes. No boot code or commercial
# game data are included in the cartridge image.
BOOT_SIGNATURE = bytes.fromhex(
    "ce ed 66 66 cc 0d 00 0b 03 73 00 83 00 0c 00 0d "
    "00 08 11 1f 88 89 00 0e dc cc 6e e6 dd dd d9 99 "
    "bb bb 67 63 6e 0e ec cc dd dc 99 9f bb b9 33 3e"
)
TITLE = b"CGB SNAP"

JOYP, DIV, IF, LCDC, SCY, SCX, LY = 0x00, 0x04, 0x0F, 0x40, 0x42, 0x43, 0x44
KEY1, VBK, BGPI, BGPD, SVBK = 0x4D, 0x4F, 0x68, 0x69, 0x70
PHASE, HELD, LAST_DIV, DIV_STEP = 0xC100, 0xC101, 0xC102, 0xC103
ACTIVE_VBK, ACTIVE_SVBK, PALETTE_INDEX = 0xC104, 0xC105, 0xC106
WITHIN_VRAM, WITHIN_WRAM, PALETTE_LOW, PALETTE_HIGH = 0xC107, 0xC108, 0xC109, 0xC10A
VRAM_MARK = 0x97F0
WRAM_MARK = 0xD000
MAP_BASE = 0x9800

STAGES = (
    # KEY1 bit 7, VBK bit 0, SVBK bits 0–2, background RGB555.
    (0, 0, 1, 0x2CE1),
    (0x80, 1, 2, 0x440D),
    (0, 1, 3, 0x016C),
)
WRAM_MARKS = (0x31, 0x72, 0xB4)
VRAM_MARKS = (0x59, 0xA6)

# Original 5-by-7 bitmap glyphs, one row per hex pair, white on color 0.
GLYPHS = {
    " ": "00000000000000", "0": "0e11131519110e",
    "1": "040c040404040e", "2": "0e11010204081f", "3": "1e01010601111e",
    "4": "02060a121f0202", "5": "1f101e0101110e", "6": "0608101e11110e",
    "7": "1f010204080808", "8": "0e11110e11110e", "9": "0e11110f01020c",
    "A": "0e11111f111111", "B": "1e11111e11111e", "C": "0f10101010100f",
    "D": "1e11111111111e", "E": "1f10101e10101f", "F": "1f10101e101010",
    "G": "0f10101711110f", "H": "1111111f111111", "I": "0e04040404040e",
    "K": "11121418141211", "L": "1010101010101f", "M": "111b1515111111",
    "N": "11191513111111", "O": "0e11111111110e", "P": "1e11111e101010",
    "R": "1e11111e141211", "S": "0f10100e01011e", "T": "1f040404040404",
    "U": "1111111111110e", "V": "11111111110a04", "W": "11111115151b11",
    "Y": "11110a04040404", "-": "0000001f000000",
}
TILE = {character: i for i, character in enumerate(GLYPHS)}
assert list(TILE)[1:17] == list("0123456789ABCDEF")

LABEL_ROWS = {
    1: "   CGB SNAP CHECK",
    3: " PHASE",
    4: " CPU KEY1",
    5: " DIV STEP",
    7: " VRAM BANK",
    8: " VRAM MARK",
    9: " WRAM BANK",
    10: " WRAM MARK",
    12: " BG COLOR",
    14: " ------------------",
    16: " A PHASE   B COUNT",
}


class Code:
    """Emit just the instructions used here and resolve local branch labels."""

    def __init__(self):
        self.body = bytearray()
        self.labels = {}
        self.fixups = []

    def emit(self, *bytes_):
        self.body.extend(bytes_)

    def label(self, label):
        if label in self.labels:
            raise ValueError(f"duplicate label {label}")
        self.labels[label] = len(self.body) + ENTRY

    def word(self, value):
        self.emit(value & 0xFF, value >> 8)

    def address(self, opcode, target):
        self.emit(opcode)
        if isinstance(target, str):
            self.fixups.append((len(self.body), target, False))
            self.word(0)
        else:
            self.word(target)

    def jr(self, opcode, label):
        self.emit(opcode, 0)
        self.fixups.append((len(self.body) - 1, label, True))

    def call(self, label):
        self.address(0xCD, label)

    def imm(self, value):
        self.emit(0x3E, value)  # ld a,value

    def ldh_read(self, offset):
        self.emit(0xF0, offset)

    def ldh_write(self, offset):
        self.emit(0xE0, offset)

    def read(self, address):
        self.address(0xFA, address)

    def write(self, address):
        self.address(0xEA, address)

    def set_io(self, offset, value):
        self.imm(value)
        self.ldh_write(offset)

    def resolve(self):
        for offset, label, relative in self.fixups:
            value = self.labels[label]
            if relative:
                displacement = value - (ENTRY + offset + 1)
                if not -128 <= displacement <= 127:
                    raise ValueError(f"relative branch out of reach: {label}")
                self.body[offset] = displacement & 0xFF
            else:
                self.body[offset:offset + 2] = value.to_bytes(2, "little")
        return self.body


def tile_data():
    for rows in GLYPHS.values():
        for row in (*bytes.fromhex(rows), 0):
            yield from (row << 2, row << 2)


def build():
    c = Code()
    c.emit(0xF3)  # di
    c.address(0x31, 0xCFFF)  # ld sp,$cfff — fixed WRAM while changing SVBK
    c.emit(0xAF)
    c.write(0xFFFF)  # IE
    c.ldh_write(IF)
    c.ldh_read(LCDC)
    c.emit(0xE6, 0x80)
    c.jr(0x28, "lcd_off")
    c.call("wait_vblank")
    c.label("lcd_off")
    c.set_io(LCDC, 0)
    c.set_io(SCY, 0)
    c.set_io(SCX, 0)
    c.set_io(JOYP, 0x30)
    c.emit(0xAF)
    c.write(PHASE)
    c.write(HELD)
    c.write(LAST_DIV)
    for bank, marker in enumerate(WRAM_MARKS, 1):
        c.set_io(SVBK, bank)
        c.imm(marker)
        c.write(WRAM_MARK)
    for bank, marker in enumerate(VRAM_MARKS):
        c.set_io(VBK, bank)
        c.imm(marker)
        c.write(VRAM_MARK)
        c.address(0x21, MAP_BASE)  # ld hl,tilemap
        c.address(0x01, 32 * 32)  # ld bc,1024
        c.call("clear")
    c.set_io(VBK, 0)
    c.address(0x21, "font")  # ld hl,source
    c.address(0x11, 0x8000)  # ld de,destination
    c.address(0x01, len(GLYPHS) * 16)
    c.call("copy")
    for row, label in LABEL_ROWS.items():
        c.address(0x21, f"row_{row}")
        c.address(0x11, MAP_BASE + row * 32)
        c.address(0x01, len(label))
        c.call("copy")
    c.call("apply_phase")
    c.set_io(LCDC, 0x91)  # LCD on, BG unsigned tile indices, OBJ off

    c.label("frame")
    c.call("wait_vblank")
    c.ldh_read(DIV)
    c.emit(0x47)  # ld b,a
    c.read(LAST_DIV)
    c.emit(0x4F, 0x78)  # ld c,a; ld a,b
    c.write(LAST_DIV)
    c.emit(0x91)  # sub c, including modulo-256 wrap
    c.write(DIV_STEP)
    c.set_io(JOYP, 0x10)  # poll only A and B
    for _ in range(3):
        c.ldh_read(JOYP)
    c.emit(0x2F, 0xE6, 0x03, 0x47)  # cpl; and 3; ld b,a
    c.set_io(JOYP, 0x30)
    c.read(HELD)
    c.emit(0x2F, 0xA0, 0x4F, 0x78)  # cpl; and b; ld c,a; ld a,b
    c.write(HELD)
    c.emit(0xCB, 0x41)  # bit 0,c
    c.jr(0x28, "check_b")
    c.read(PHASE)
    c.emit(0x3C, 0xFE, len(STAGES))
    c.jr(0x38, "save_phase")
    c.emit(0xAF)
    c.label("save_phase")
    c.write(PHASE)
    c.call("apply_phase")
    c.jr(0x18, "draw")
    c.label("check_b")
    c.emit(0xCB, 0x49)  # bit 1,c
    c.jr(0x28, "draw")
    for address in (WRAM_MARK, VRAM_MARK):
        c.read(address)
        c.emit(0x3C)
        c.write(address)
    c.label("draw")
    c.call("draw_fields")
    c.jr(0x18, "frame")

    c.label("apply_phase")
    c.address(0x21, "phase_0")
    c.read(PHASE)
    c.emit(0xB7)  # or a
    c.jr(0x28, "apply_speed")
    c.address(0x21, "phase_1")
    c.emit(0x3D)  # dec a
    c.jr(0x28, "apply_speed")
    c.address(0x21, "phase_2")
    c.label("apply_speed")
    c.emit(0x2A, 0x47)  # ld a,[hli]; ld b,a
    c.ldh_read(KEY1)
    c.emit(0xE6, 0x80, 0xB8)  # and $80; cp b
    c.jr(0x28, "phase_vblank")
    c.set_io(JOYP, 0x30)
    c.set_io(IF, 0)
    c.set_io(KEY1, 1)
    c.emit(0x10, 0x00)  # stop 0 — CGB speed switch
    c.label("phase_vblank")
    c.ldh_read(LCDC)
    c.emit(0xE6, 0x80)
    c.jr(0x28, "phase_registers")
    # STOP can span the current VBlank. Start bank/palette writes at a
    # known fresh VBlank before accessing any video data.
    c.call("wait_vblank")
    c.label("phase_registers")
    c.emit(0x2A)
    c.ldh_write(VBK)
    c.emit(0x2A)
    c.ldh_write(SVBK)
    c.set_io(BGPI, 0x80)
    c.emit(0x06, 8)  # ld b,8
    c.label("palette_write")
    c.emit(0x2A)
    c.ldh_write(BGPD)
    c.emit(0x05)
    c.jr(0x20, "palette_write")
    c.emit(0xC9)

    c.label("wait_vblank")
    c.ldh_read(LY)
    c.emit(0xFE, 144)
    c.jr(0x30, "wait_vblank")  # wait out any previous VBlank
    c.label("wait_vblank_begin")
    c.ldh_read(LY)
    c.emit(0xFE, 144)
    c.jr(0x38, "wait_vblank_begin")
    c.emit(0xC9)

    c.label("draw_fields")
    for register, mask, address in ((VBK, 1, ACTIVE_VBK), (SVBK, 7, ACTIVE_SVBK)):
        c.ldh_read(register)
        c.emit(0xE6, mask)
        c.write(address)
    for marker, address in ((VRAM_MARK, WITHIN_VRAM), (WRAM_MARK, WITHIN_WRAM)):
        c.read(marker)
        c.write(address)
    c.ldh_read(BGPI)
    c.write(PALETTE_INDEX)
    for index, address in ((0, PALETTE_LOW), (1, PALETTE_HIGH)):
        c.set_io(BGPI, index)
        c.ldh_read(BGPD)
        c.write(address)
    c.read(PALETTE_INDEX)
    c.ldh_write(BGPI)
    c.set_io(VBK, 0)

    def cell(row, column=14):
        return MAP_BASE + row * 32 + column

    for address, row in ((PHASE, 3), (ACTIVE_VBK, 7), (ACTIVE_SVBK, 9)):
        c.read(address)
        c.emit(0x3C)  # digit tiles begin at 1
        c.write(cell(row))
    c.ldh_read(KEY1)
    c.emit(0xE6, 0x80)
    c.imm(TILE["N"])  # ld a does not change flags
    c.jr(0x28, "write_speed")
    c.imm(TILE["D"])
    c.label("write_speed")
    c.write(cell(4))
    for address, row, column in (
        (DIV_STEP, 5, 14), (WITHIN_VRAM, 8, 14), (WITHIN_WRAM, 10, 14),
        (PALETTE_HIGH, 12, 14), (PALETTE_LOW, 12, 16),
    ):
        c.address(0x21, cell(row, column))
        c.read(address)
        c.call("hex_byte")
    c.read(ACTIVE_VBK)
    c.ldh_write(VBK)
    c.emit(0xC9)

    c.label("hex_byte")
    c.emit(0x47, 0xCB, 0x37, 0xE6, 0x0F, 0x3C, 0x22)  # b=a; swap; mask; write
    c.emit(0x78, 0xE6, 0x0F, 0x3C, 0x22, 0xC9)

    c.label("clear")
    c.emit(0xAF, 0x22, 0x0B, 0x78, 0xB1)  # xor a; ld [hli],a; dec bc; a=b|c
    c.jr(0x20, "clear")
    c.emit(0xC9)
    c.label("copy")
    c.emit(0x2A, 0x12, 0x13, 0x0B, 0x78, 0xB1)  # [hli] -> [de]; dec bc; a=b|c
    c.jr(0x20, "copy")
    c.emit(0xC9)

    for stage, (speed, vram, wram, color) in enumerate(STAGES):
        c.label(f"phase_{stage}")
        c.emit(speed, vram, wram)
        for value in (color, 0x4210, 0x56B5, 0x7FFF):
            c.word(value)
    c.label("font")
    c.emit(*tile_data())
    for row, label in LABEL_ROWS.items():
        if len(label) > 20:
            raise ValueError(f"label longer than 20 tiles on row {row}")
        c.label(f"row_{row}")
        c.emit(*(TILE[character] for character in label))

    program = c.resolve()
    if ENTRY + len(program) > ROM_SIZE:
        raise ValueError("diagnostic no longer fits a 32 KiB cartridge")
    rom = bytearray(ROM_SIZE)
    rom[0x100:0x104] = bytes((0x00, 0xC3, ENTRY & 0xFF, ENTRY >> 8))
    rom[0x104:0x134] = BOOT_SIGNATURE
    rom[0x134:0x134 + len(TITLE)] = TITLE
    rom[0x143] = 0xC0  # CGB-only
    rom[0x144:0x146] = b"00"
    rom[0x147:0x14A] = bytes((0x00, 0x00, 0x00))  # ROM-only, 32 KiB, no SRAM
    rom[0x14A] = 0x01
    rom[0x14B] = 0x33
    rom[ENTRY:ENTRY + len(program)] = program
    rom[0x14D] = (-sum(rom[0x134:0x14D]) - 25) & 0xFF
    rom[0x14E:0x150] = (sum(rom) & 0xFFFF).to_bytes(2, "big")
    return bytes(rom)


def validate(rom):
    if len(rom) != ROM_SIZE or rom[0x104:0x134] != BOOT_SIGNATURE:
        raise ValueError("invalid cartridge length or boot signature")
    if rom[0x143] != 0xC0 or rom[0x147:0x14A] != b"\0\0\0":
        raise ValueError("expected a CGB-only 32 KiB ROM with no mapper or RAM")
    checksum = 0
    for value in rom[0x134:0x14D]:
        checksum = (checksum - value - 1) & 0xFF
    if checksum != rom[0x14D]:
        raise ValueError("header checksum mismatch")
    checksum = (sum(rom[:0x14E]) + sum(rom[0x150:])) & 0xFFFF
    if int.from_bytes(rom[0x14E:0x150], "big") != checksum:
        raise ValueError("global checksum mismatch")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("path", nargs="?", type=Path,
                        default=Path(__file__).with_name("CGB-Snap-Check.gbc"))
    parser.add_argument("--check", action="store_true",
                        help="check the existing ROM against a fresh build")
    args = parser.parse_args()
    rom = build()
    validate(rom)
    if args.check:
        if args.path.read_bytes() != rom:
            raise SystemExit("ROM does not match the current generator")
    else:
        args.path.write_bytes(rom)
    print(f"{args.path.name} {len(rom)} bytes SHA-256 {hashlib.sha256(rom).hexdigest()}")


if __name__ == "__main__":
    main()
