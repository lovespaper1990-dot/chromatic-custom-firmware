#!/usr/bin/env python3
"""Check that the MBC diagnostics expose real mapper and SRAM values."""

from copy import deepcopy

from check_cgb_snapshot_rom import ProbeCPU
from make_mapper_snapshot_rom import (
    AUDIT_ROW, MAPPERS, RAM_BANKS, TILE, build, cell, snapshot_ram_marker, snapshot_rom_marker,
)


class MapperProbeCPU(ProbeCPU):
    """Instruction and mapper test double for the generated diagnostic ROMs."""

    def __init__(self, mapper, rom):
        super().__init__(rom[:0x8000])
        self.mapper = mapper
        self.rom = rom
        self.rom_mask = len(rom) // 0x4000 - 1
        self.rom_bank = 1
        self.ram_bank = 0
        self.ram_enabled = False
        self.bank_mode = 0
        self.sram = bytearray(0x8000)

    def mapped_ram(self, addr):
        bank = self.ram_bank if self.mapper.name == 'MBC5' or self.bank_mode else 0
        return bank * 0x2000 + addr - 0xA000

    def read(self, addr):
        if 0x4000 <= addr < 0x8000:
            bank = self.rom_bank
            if self.mapper.name == 'MBC1':
                bank |= self.ram_bank << 5
            return self.rom[(bank & self.rom_mask) * 0x4000 + addr - 0x4000]
        if 0xA000 <= addr < 0xC000:
            return self.sram[self.mapped_ram(addr)] if self.ram_enabled else 0xFF
        return super().read(addr)

    def write(self, addr, value):
        if addr < 0x2000:
            self.ram_enabled = value & 0x0F == 0x0A
        elif addr < 0x4000:
            if self.mapper.name == 'MBC1':
                self.rom_bank = value & 0x1F or 1
            elif addr < 0x3000:
                self.rom_bank = self.rom_bank & 0x100 | value
            else:
                self.rom_bank = self.rom_bank & 0xFF | (value & 1) << 8
        elif addr < 0x6000:
            self.ram_bank = value & 3
        elif addr < 0x8000:
            if self.mapper.name == 'MBC1':
                self.bank_mode = value & 1
        elif 0xA000 <= addr < 0xC000:
            if self.ram_enabled:
                self.sram[self.mapped_ram(addr)] = value
        else:
            super().write(addr, value)

    def hex_field(self, row, col=14):
        offset = cell(row, col) - 0x8000
        symbols = tuple(TILE)
        return ''.join(symbols[tile] for tile in self.vram[0][offset:offset + 2])

    def displayed(self):
        return tuple(self.hex_field(row) for row in range(3, 7))


def check(mapper):
    rom = build(mapper)
    assert len(rom) == 32768 << mapper.rom_code
    assert rom[0x147:0x14A] == bytes((mapper.type_code, mapper.rom_code, 3))
    assert (sum(rom[0x134:0x14E]) + 25) & 0xFF == 0
    assert int.from_bytes(rom[0x14E:0x150], 'big') == (sum(rom[:0x14E] + rom[0x150:]) & 0xFFFF)
    cpu = MapperProbeCPU(mapper, rom)
    cpu.frames(10)
    slots = []
    values = []
    for phase, rom_bank in enumerate(mapper.banks):
        tag = snapshot_ram_marker(phase, (0, 2, 3)[phase])
        rom_tag = snapshot_rom_marker(rom_bank)
        expected = (phase, rom_tag, tag, tag ^ 0xFF) if phase != 2 else (phase, rom_tag, 255, 255)
        values.append(tuple(f'{v:02X}' for v in expected))
        assert cpu.displayed() == values[-1], cpu.displayed()
        slots.append(deepcopy(cpu))
        cpu.frames(2, keys=2)
        cpu.frames(2)
        for bank in range(RAM_BANKS):
            tag = snapshot_ram_marker(phase, bank)
            assert cpu.hex_field(AUDIT_ROW + bank, 11) == f'{tag:02X}'
            assert cpu.hex_field(AUDIT_ROW + bank, 16) == f'{tag ^ 255:02X}'
        cpu.frames(2, keys=1)
        cpu.frames(2)
    for index, saved in enumerate(slots):
        saved.frames(2)
        assert saved.displayed() == values[index]
    bad = deepcopy(slots[1])
    bad.rom_bank = mapper.banks[0]
    bad.sram[2 * 0x2000 + 0x1FFF] ^= 1
    bad.frames(2)
    assert bad.hex_field(4) != values[1][1] and bad.hex_field(6) != values[1][3]
    bad.frames(2, keys=2)
    assert bad.hex_field(AUDIT_ROW + 2, 16) != values[1][3]
    print(f'PASS {mapper.name}: all phases, bank markers, SRAM head/tail, enable and corruption detection')


if __name__ == '__main__':
    for selection in MAPPERS:
        check(selection)
