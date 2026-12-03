#!/usr/bin/env python3
"""Build original MBC1 and MBC5 diagnostics for SD snapshot verification."""

import argparse
from dataclasses import dataclass
from hashlib import sha256
from pathlib import Path

from make_cgb_snapshot_rom import BOOT_SIGNATURE, Code, ENTRY, GLYPHS, JOYP, LCDC, LY, TILE, tile_data


@dataclass(frozen=True)
class Mapper:
    name: str
    type_code: int
    rom_code: int
    color: bool
    banks: tuple

    @property
    def filename(self):
        return f'{self.name}-Snap-Check.' + ('gbc' if self.color else 'gb')


MAPPERS = (
    Mapper('MBC1', 0x03, 0x03, False, (1, 3, 7)),
    Mapper('MBC5', 0x1B, 0x07, True, (1, 65, 255)),
)
PHASE, HELD = 0xC100, 0xC101
TILEMAP = 0x9800
RAM_HEAD, RAM_TAIL = 0xA000, 0xBFFF
RAM_BANKS = 4
AUDIT_ROW = 10
LABEL_ROWS = {
    3: ' PHASE',
    4: ' ROM MARK',
    5: ' RAM HEAD',
    6: ' RAM TAIL',
    8: ' SRAM BANK HEAD TAIL',
    10: ' BANK 0',
    11: ' BANK 1',
    12: ' BANK 2',
    13: ' BANK 3',
    16: ' A PHASE   B READ',
}


def cell(row, col):
    return TILEMAP + row * 32 + col


def store(code, addr, value):
    code.imm(value)
    code.write(addr)


def snapshot_ram_marker(phase, bank):
    return 0x20 + phase * 0x10 + bank


def snapshot_rom_marker(bank):
    # Bank FF must produce a value distinct from an undriven cartridge bus.
    return (bank & 0xFF) ^ 0xA5


def bank_select(code, mapper, rom_bank, ram_bank, mode, enable_ram):
    store(code, 0x0000, 0x0A if enable_ram else 0)
    if mapper.name == 'MBC1':
        store(code, 0x6000, mode)
        store(code, 0x4000, ram_bank)
        store(code, 0x2000, rom_bank)
    else:
        store(code, 0x3000, rom_bank >> 8)
        store(code, 0x2000, rom_bank & 0xFF)
        store(code, 0x4000, ram_bank)


def emit_phase_dispatch(code, label, routines):
    code.label(label)
    code.read(PHASE)
    for phase, routine in enumerate(routines):
        code.emit(0xFE, phase)  # cp phase
        code.jr(0x20, f'{label}_next_{phase}')
        code.call(routine)
        code.emit(0xC9)
        code.label(f'{label}_next_{phase}')
    code.emit(0xC9)


def draw_hex(code, address, row, column):
    code.address(0x21, cell(row, column))
    code.read(address)
    code.call('hex_byte')


def build(mapper):
    code = Code()
    labels = {1: f'  {mapper.name} SNAP CHECK', **LABEL_ROWS}
    code.emit(0xF3)  # di
    code.address(0x31, 0xCFFF)
    code.ldh_read(LCDC)
    code.emit(0xE6, 0x80)
    code.jr(0x28, 'lcd_off')
    code.call('wait_vblank')
    code.label('lcd_off')
    for register, value in ((LCDC, 0), (0x42, 0), (0x43, 0), (0x47, 0xE4), (JOYP, 0x30)):
        code.set_io(register, value)
    if mapper.color:
        code.set_io(0x4F, 0)  # VBK
        code.set_io(0x68, 0x80)  # CGB BG color index with autoincrement
        for color in (0x7FFF, 0x56B5, 0x2529, 0x0000):
            code.set_io(0x69, color & 0xFF)
            code.set_io(0x69, color >> 8)
    store(code, PHASE, 0)
    store(code, HELD, 0)
    code.address(0x21, TILEMAP)
    code.address(0x01, 32 * 32)
    code.call('clear')
    code.address(0x21, 'font')
    code.address(0x11, 0x8000)
    code.address(0x01, len(GLYPHS) * 16)
    code.call('copy')
    for row, label in labels.items():
        if len(label) > 20:
            raise ValueError(label)
        code.address(0x21, f'row_{row}')
        code.address(0x11, cell(row, 0))
        code.address(0x01, len(label))
        code.call('copy')
    code.call('initialize_phase')
    code.set_io(LCDC, 0x91)

    code.label('frame')
    code.call('wait_vblank')
    code.set_io(JOYP, 0x10)
    for _ in range(3):
        code.ldh_read(JOYP)
    code.emit(0x2F, 0xE6, 0x03, 0x47)  # inverted A/B state in b
    code.set_io(JOYP, 0x30)
    code.read(HELD)
    code.emit(0x2F, 0xA0, 0x4F, 0x78)  # rising edges in c
    code.write(HELD)
    code.emit(0xCB, 0x41)  # bit 0,c
    code.jr(0x28, 'check_b')
    code.read(PHASE)
    code.emit(0x3C, 0xFE, 3)
    code.jr(0x38, 'store_phase')
    code.emit(0xAF)
    code.label('store_phase')
    code.write(PHASE)
    code.call('initialize_phase')
    code.jr(0x18, 'draw')
    code.label('check_b')
    code.emit(0xCB, 0x49)  # bit 1,c
    code.jr(0x28, 'draw')
    code.call('audit')
    code.label('draw')
    draw_hex(code, PHASE, 3, 14)
    draw_hex(code, 0x4000, 4, 14)
    draw_hex(code, RAM_HEAD, 5, 14)
    draw_hex(code, RAM_TAIL, 6, 14)
    code.jr(0x18, 'frame')

    emit_phase_dispatch(code, 'initialize_phase', [f'phase_{phase}' for phase in range(3)])
    emit_phase_dispatch(code, 'select_phase', [f'select_{phase}' for phase in range(3)])
    for phase, rom_bank in enumerate(mapper.banks):
        code.label(f'phase_{phase}')
        for bank in range(RAM_BANKS):
            bank_select(code, mapper, rom_bank, bank, 1, True)
            marker = snapshot_ram_marker(phase, bank)
            store(code, RAM_HEAD, marker)
            store(code, RAM_TAIL, marker ^ 0xFF)
            for col in (11, 12, 16, 17):
                store(code, cell(AUDIT_ROW + bank, col), TILE[' '])
        code.label(f'select_{phase}')
        # Phase 2 keeps a nonzero bank register but disables RAM. On MBC1 it
        # also changes the banking mode, independently of the selected ROM.
        bank_select(code, mapper, rom_bank, (0, 2, 3)[phase], int(phase != 2), phase != 2)
        code.emit(0xC9)

    code.label('audit')
    store(code, 0x0000, 0x0A)
    if mapper.name == 'MBC1':
        store(code, 0x6000, 1)
    for bank in range(RAM_BANKS):
        store(code, 0x4000, bank)
        draw_hex(code, RAM_HEAD, AUDIT_ROW + bank, 11)
        draw_hex(code, RAM_TAIL, AUDIT_ROW + bank, 16)
    code.call('select_phase')
    code.emit(0xC9)

    code.label('wait_vblank')
    code.ldh_read(LY)
    code.emit(0xFE, 144)
    code.jr(0x30, 'wait_vblank')  # wait for visible period first
    code.label('wait_for_blank')
    code.ldh_read(LY)
    code.emit(0xFE, 144)
    code.jr(0x38, 'wait_for_blank')
    code.emit(0xC9)
    code.label('hex_byte')
    code.emit(0x47, 0xCB, 0x37, 0xE6, 0x0F, 0x3C, 0x22, 0x78, 0xE6, 0x0F, 0x3C, 0x22, 0xC9)
    code.label('clear')
    code.emit(0xAF, 0x22, 0x0B, 0x78, 0xB1)
    code.jr(0x20, 'clear')
    code.emit(0xC9)
    code.label('copy')
    code.emit(0x2A, 0x12, 0x13, 0x0B, 0x78, 0xB1)
    code.jr(0x20, 'copy')
    code.emit(0xC9)
    code.label('font')
    code.emit(*tile_data())
    for row, label in labels.items():
        code.label(f'row_{row}')
        code.emit(*(TILE[character] for character in label))

    rom = bytearray(32768 << mapper.rom_code)
    for bank in range(1, len(rom) // 0x4000):
        rom[bank * 0x4000] = snapshot_rom_marker(bank)
    program = code.resolve()
    if ENTRY + len(program) >= 0x4000:
        raise ValueError('diagnostic code crossed its fixed ROM bank')
    rom[0x100:0x104] = bytes((0, 0xC3, ENTRY & 0xFF, ENTRY >> 8))
    rom[0x104:0x134] = BOOT_SIGNATURE
    title = (mapper.name + ' SNAP').encode('ascii')
    rom[0x134:0x134 + len(title)] = title
    rom[0x143] = 0x80 if mapper.color else 0
    rom[0x144:0x146] = b'00'
    rom[0x147:0x14D] = bytes((mapper.type_code, mapper.rom_code, 0x03, 1, 0x33, 0))
    rom[ENTRY:ENTRY + len(program)] = program
    rom[0x14D] = (-sum(rom[0x134:0x14D]) - 25) & 0xFF
    rom[0x14E:0x150] = (sum(rom) & 0xFFFF).to_bytes(2, 'big')
    return bytes(rom)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('output', type=Path, help='diagnostic output directory')
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    for mapper in MAPPERS:
        rom = build(mapper)
        path = args.output / mapper.filename
        path.write_bytes(rom)
        print(f'{path.name} {len(rom)} bytes SHA-256 {sha256(rom).hexdigest()}')


if __name__ == '__main__':
    main()
