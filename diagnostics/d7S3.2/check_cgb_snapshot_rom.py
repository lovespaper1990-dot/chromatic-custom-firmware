#!/usr/bin/env python3
"""Execute the diagnostic's instruction subset against a banked CGB test model."""

from copy import deepcopy
from pathlib import Path

from make_cgb_snapshot_rom import TILE, build, validate


class ProbeCPU:
    # This is an instruction/IO test double for this specific ROM, not an
    # accurate implementation of the Game Boy Color or its restore engine.
    def __init__(self, rom):
        self.mem = bytearray(0x10000)
        self.mem[:len(rom)] = rom
        self.vram = [bytearray(0x2000) for _ in range(2)]
        self.wram = [bytearray(0x1000) for _ in range(8)]
        self.palette = bytearray(64)
        self.pc = 0x100
        self.sp = self.hl = self.de = 0
        self.a = self.b = self.c = 0
        self.zero = self.carry = False
        self.speed = self.vbk = self.palette_index = self.keys = 0
        self.svbk = 1
        self.div_cycles = 0
        self.dots = 456 * 120
        self.mem[0xFF40] = 0x91

    @property
    def ly(self):
        return self.dots // 456 % 154 if self.mem[0xFF40] & 0x80 else 0

    def video_access(self):
        assert not (self.mem[0xFF40] & 0x80) or self.ly >= 144, (
            f"diagnostic accessed video outside VBlank at {self.pc:#06x}, LY={self.ly}"
        )

    def read(self, addr):
        if 0x8000 <= addr < 0xA000:
            self.video_access()
            return self.vram[self.vbk][addr - 0x8000]
        if 0xD000 <= addr < 0xE000:
            return self.wram[self.svbk or 1][addr - 0xD000]
        if addr == 0xFF00:
            return 0xDF ^ self.keys if self.mem[addr] & 0x30 == 0x10 else 0xFF
        if addr == 0xFF04:
            return self.div_cycles >> 8 & 0xFF
        if addr == 0xFF44:
            return self.ly
        if addr == 0xFF4D:
            return (self.speed << 7) | 0x7E | self.mem[addr]
        if addr == 0xFF4F:
            return 0xFE | self.vbk
        if addr == 0xFF68:
            return self.palette_index
        if addr == 0xFF69:
            self.video_access()
            return self.palette[self.palette_index & 63]
        if addr == 0xFF70:
            return 0xF8 | self.svbk
        return self.mem[addr]

    def write(self, addr, value):
        if 0x8000 <= addr < 0xA000:
            self.video_access()
            self.vram[self.vbk][addr - 0x8000] = value
        elif 0xD000 <= addr < 0xE000:
            self.wram[self.svbk or 1][addr - 0xD000] = value
        elif addr == 0xFF4F:
            self.vbk = value & 1
        elif addr == 0xFF68:
            self.palette_index = value & 0xBF
        elif addr == 0xFF69:
            self.video_access()
            self.palette[self.palette_index & 63] = value
            if self.palette_index & 0x80:
                self.palette_index = 0x80 | ((self.palette_index + 1) & 63)
        elif addr == 0xFF70:
            self.svbk = value & 7
        else:
            self.mem[addr] = value

    def fetch(self):
        value = self.read(self.pc)
        self.pc += 1
        return value

    def word(self):
        low = self.fetch()
        return low | self.fetch() << 8

    def logic(self, value):
        self.a = value
        self.zero = value == 0
        self.carry = False

    def compare(self, value):
        self.zero = self.a == value
        self.carry = self.a < value

    def run_instruction(self):
        op = self.fetch()
        cycles = 4
        if op in (0x00, 0xF3):  # nop, di
            pass
        elif op in (0x01, 0x11, 0x21, 0x31):
            word = self.word()
            if op == 0x01:
                self.b, self.c = word >> 8, word & 0xFF
            else:
                setattr(self, {0x11: "de", 0x21: "hl", 0x31: "sp"}[op], word)
            cycles = 12
        elif op in (0x05, 0x3C, 0x3D):
            name = "b" if op == 0x05 else "a"
            value = (getattr(self, name) + (1 if op == 0x3C else -1)) & 0xFF
            setattr(self, name, value)
            self.zero = value == 0
        elif op in (0x0B, 0x13):
            if op == 0x0B:
                word = ((self.b << 8 | self.c) - 1) & 0xFFFF
                self.b, self.c = word >> 8, word & 0xFF
            else:
                self.de = (self.de + 1) & 0xFFFF
            cycles = 8
        elif op == 0x10:
            assert self.fetch() == 0 and self.mem[0xFF4D] == 1
            self.mem[0xFF4D] = self.div_cycles = 0
            self.speed ^= 1
            cycles = 8192  # deliberately cross VBlank on a speed switch
        elif op == 0x12:
            self.write(self.de, self.a)
            cycles = 8
        elif op in (0x18, 0x20, 0x28, 0x30, 0x38):
            relative = int.from_bytes(bytes((self.fetch(),)), "little", signed=True)
            taken = {0x18: True, 0x20: not self.zero, 0x28: self.zero,
                     0x30: not self.carry, 0x38: self.carry}[op]
            if taken:
                self.pc += relative
            cycles = 12 if taken else 8
        elif op in (0x22, 0x2A):
            if op == 0x22:
                self.write(self.hl, self.a)
            else:
                self.a = self.read(self.hl)
            self.hl += 1
            cycles = 8
        elif op == 0x2F:
            self.a ^= 0xFF
        elif op in (0x06, 0x3E):
            setattr(self, "b" if op == 0x06 else "a", self.fetch())
            cycles = 8
        elif op in (0x47, 0x4F, 0x78):
            setattr(self, {0x47: "b", 0x4F: "c", 0x78: "a"}[op],
                    self.b if op == 0x78 else self.a)
        elif op == 0x91:
            self.compare(self.c)
            self.a = (self.a - self.c) & 0xFF
        elif op in (0xA0, 0xAF, 0xB1, 0xB7):
            self.logic({0xA0: self.a & self.b, 0xAF: 0,
                        0xB1: self.a | self.c, 0xB7: self.a}[op])
        elif op in (0xB8, 0xFE):
            self.compare(self.b if op == 0xB8 else self.fetch())
            cycles = 4 if op == 0xB8 else 8
        elif op in (0xC3, 0xCD):
            target = self.word()
            if op == 0xCD:
                self.sp -= 2
                self.write(self.sp, self.pc & 0xFF)
                self.write(self.sp + 1, self.pc >> 8)
            self.pc = target
            cycles = 24 if op == 0xCD else 16
        elif op == 0xC9:
            self.pc = self.read(self.sp) | self.read(self.sp + 1) << 8
            self.sp += 2
            cycles = 16
        elif op == 0xCB:
            extension = self.fetch()
            if extension == 0x37:
                self.logic((self.a & 15) << 4 | self.a >> 4)
            else:
                assert extension in (0x41, 0x49)
                self.zero = not self.c & (1 if extension == 0x41 else 2)
            cycles = 8
        elif op == 0xE6:
            self.logic(self.a & self.fetch())
            cycles = 8
        elif op in (0xE0, 0xEA, 0xF0, 0xFA):
            high_io = op in (0xE0, 0xF0)
            address = 0xFF00 + self.fetch() if high_io else self.word()
            if op in (0xE0, 0xEA):
                self.write(address, self.a)
            else:
                self.a = self.read(address)
            cycles = 12 if high_io else 16
        else:
            raise AssertionError(f"unexpected opcode {op:02x} at {self.pc - 1:04x}")
        self.dots += cycles >> self.speed
        self.div_cycles += cycles

    def frames(self, frames=1, keys=0):
        self.keys = keys
        target = (self.dots // 70224 + frames) * 70224
        while self.dots < target:
            self.run_instruction()

    def field(self, row, count=1):
        address = 0x1800 + row * 32 + 14
        symbols = tuple(TILE)
        return "".join(symbols[cell] for cell in self.vram[0][address:address + count])

    def fields(self):
        return [self.field(row, size) for row, size in
                ((3, 1), (4, 1), (7, 1), (8, 2), (9, 1), (10, 2), (12, 4))]


def main():
    source = Path(__file__).with_name("CGB-Snap-Check.gbc")
    rom = source.read_bytes()
    validate(rom)
    assert rom == build()
    cpu = ProbeCPU(rom)
    cpu.frames(8)
    assert cpu.fields() == ["0", "N", "0", "59", "1", "31", "2CE1"], cpu.fields()
    assert cpu.field(5, 2) in ("12", "13"), cpu.field(5, 2)
    slots = [deepcopy(cpu)]
    cpu.frames(4, keys=1)
    cpu.frames(4)
    assert cpu.fields() == ["1", "D", "1", "A6", "2", "72", "440D"], cpu.fields()
    assert cpu.field(5, 2) in ("24", "25"), cpu.field(5, 2)
    cpu.frames(4, keys=2)
    cpu.frames(4)
    assert cpu.fields() == ["1", "D", "1", "A7", "2", "73", "440D"], cpu.fields()
    slots.append(deepcopy(cpu))
    cpu.frames(4, keys=1)
    cpu.frames(4)
    assert cpu.fields() == ["2", "N", "1", "A7", "3", "B4", "016C"], cpu.fields()
    slots.append(deepcopy(cpu))
    cpu.frames(4, keys=2)
    cpu.frames(4)
    assert cpu.fields() == ["2", "N", "1", "A8", "3", "B5", "016C"], cpu.fields()
    for saved in slots:
        restored = deepcopy(saved)
        restored.frames(3)
        assert restored.fields() == saved.fields()

    # Deliberately corrupt restored selectors and palette. The diagnostic
    # must expose that corruption instead of reapplying its phase defaults.
    broken = deepcopy(slots[1])
    broken.vbk = 0
    broken.svbk = 3
    broken.palette[0] ^= 1
    broken.frames(3)
    assert broken.fields() == ["1", "D", "0", "59", "3", "B4", "440C"], broken.fields()
    print("PASS CGB diagnostic model: three phases, speed/DIV, bank contents, palette, visible restore and fault detection")


if __name__ == "__main__":
    main()
