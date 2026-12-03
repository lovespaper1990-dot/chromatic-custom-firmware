#!/usr/bin/env python3
"""Copy GB/GBC ROMs into /ROMS on a running Chromatic using the ROMIO console."""
from __future__ import annotations

import argparse
from dataclasses import dataclass
import os
from pathlib import Path
import re
import sys
import time
import unicodedata
import zlib


BAUD_RATE = 115200
MAX_ROM_BYTES = 4 * 1024 * 1024
MAX_NAME_BYTES = 247
MAX_BLOCK_BYTES = 480
# Keep a DATA line within the ESP32 console's 256-byte RX buffer.
HOST_DATA_BYTES = 112
UART_WRITE_BYTES = 64
UART_WRITE_MARGIN_SECONDS = 0.006
RESULT = re.compile(rb"ROMIO (OK|ERR) ([A-Z]+)(?: ([A-Z0-9_ ]+))?")
ANSI_ESCAPE = re.compile(rb"\x1b\[[0-?]*[ -/]*[@-~]")


class TransferError(Exception):
    pass


class ConsoleTimeout(TransferError):
    pass


class Rejected(TransferError):
    def __init__(self, command: str, reason: str):
        self.command = command
        self.reason = reason
        messages = {
            "EXISTS": "SD 卡上已有同名文件。",
            "BUSY": "掌机正在使用 SD 卡，请等当前操作结束。",
            "SD": "无法挂载 microSD，请检查卡是否已插入且为 FAT32。",
            "NO_SD": "无法挂载 microSD，请检查卡是否已插入且为 FAT32。",
            "CRC": "接收校验失败，文件未被确认为导入成功。",
            "SAVE_EXISTS": "卡上有同名游戏留下的存档，请给新 ROM 换个名字。",
        }
        super().__init__(f"{command} {reason}。{messages.get(reason, '掌机拒绝了这次操作。')}")


@dataclass(frozen=True)
class Rom:
    path: Path
    name: str
    name_bytes: bytes

    @classmethod
    def from_path(cls, path: Path) -> Rom:
        name = unicodedata.normalize("NFC", path.name)
        if Path(name).suffix.lower() not in (".gb", ".gbc"):
            raise TransferError("请选择扩展名为 .gb 或 .gbc 的文件。")
        if (name != name.strip() or name.startswith(".")
                or any(char in '/\\:*?"<>|' or ord(char) < 32 or 0x7F <= ord(char) <= 0x9F
                       for char in name)):
            raise TransferError("文件名含有 FAT32 不接受的字符或空格。")
        try:
            encoded = name.encode("utf-8")
        except UnicodeEncodeError as error:
            raise TransferError("文件名无法编码为 UTF-8。") from error
        if len(encoded) > MAX_NAME_BYTES:
            raise TransferError("文件名过长，请缩短名称后再导入。")
        if not path.is_file():
            raise TransferError(f"找不到文件 {path.name}。")
        return cls(path, name, encoded)

    def read(self) -> bytes:
        with self.path.open("rb") as source:
            data = source.read(MAX_ROM_BYTES + 1)
        if not 0 < len(data) <= MAX_ROM_BYTES:
            raise TransferError(f"{self.name} 为空或大于 4 MiB。")
        return data


class Console:
    def __init__(self, port):
        self.port = port
        self.buffer = bytearray()
        self.block_size = 0
        self.name_size = 0
        self.rom_size = 0

    def request(self, command: str, *args: str, timeout: float = 15) -> list[str]:
        line = " ".join(("romio", command.lower(), *args)).encode("ascii") + b"\r"
        if len(line) > 1024:
            raise TransferError("导入命令超过掌机控制台的行长度。")
        for offset in range(0, len(line), UART_WRITE_BYTES):
            chunk = line[offset:offset + UART_WRITE_BYTES]
            if self.port.write(chunk) != len(chunk):
                raise TransferError("USB 串口没有送完命令。")
            if offset + len(chunk) < len(line):
                # The USB packet reaches the FPGA faster than its UART can
                # drain. Give the console time to consume each slice.
                time.sleep(len(chunk) * 10 / BAUD_RATE + UART_WRITE_MARGIN_SECONDS)

        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            while (end := self.buffer.find(b"\n")) != -1:
                incoming = bytes(self.buffer[:end])
                del self.buffer[:end + 1]
                cleaned = ANSI_ESCAPE.sub(b"", incoming).strip()
                reply = RESULT.fullmatch(cleaned)
                if not reply or reply[2].decode("ascii") != command:
                    continue
                fields = (reply[3] or b"").decode("ascii").split()
                if reply[1] == b"ERR":
                    raise Rejected(command, " ".join(fields))
                return fields
            chunk = self.port.read(min(max(self.port.in_waiting, 1), 4096))
            self.buffer.extend(chunk)
            if len(self.buffer) > 8192 and b"\n" not in self.buffer:
                self.buffer.clear()
        raise ConsoleTimeout(f"{command} 超时。")

    def connect(self) -> None:
        try:
            try:
                fields = self.request("INFO", timeout=2)
            except ConsoleTimeout:
                # ESP-IDF may consume the first character during its
                # terminal probe immediately after a cold boot.
                fields = self.request("INFO", timeout=4)
        except ConsoleTimeout as error:
            raise TransferError("掌机没有回应导入协议。请短按 MENU 唤醒，确认装有支持导入的测试版。") from error
        if len(fields) != 4 or fields[0] != "1" or not all(field.isdecimal() for field in fields[1:]):
            raise TransferError("掌机的 ROM 导入协议版本无法识别。")
        self.block_size, self.name_size, self.rom_size = map(int, fields[1:])
        if not (0 < self.block_size <= MAX_BLOCK_BYTES and
                0 < self.name_size <= MAX_NAME_BYTES and
                0 < self.rom_size <= MAX_ROM_BYTES):
            raise TransferError("掌机给出的导入限制无效。")
        self.block_size = min(self.block_size, HOST_DATA_BYTES)

    def import_rom(self, rom: Rom, data: bytes, progress) -> None:
        if len(rom.name_bytes) > self.name_size or len(data) > self.rom_size:
            raise TransferError(f"{rom.name} 超过掌机允许的导入大小。")
        started = False
        try:
            fields = self.request("BEGIN", str(len(data)), f"{zlib.crc32(data):08x}", rom.name_bytes.hex())
            started = True
            if fields != ["0"]:
                raise TransferError("掌机返回了无效的起始位置。")
            for offset in range(0, len(data), self.block_size):
                block = data[offset:offset + self.block_size]
                end = offset + len(block)
                if self.request("DATA", str(offset), block.hex(), timeout=8) != [str(end)]:
                    raise TransferError("掌机确认的位置与已发送的数据不一致。")
                progress(end, len(data))
            if self.request("END", timeout=25) != [str(len(data))]:
                raise TransferError("掌机返回了无效的导入长度。")
        except (Exception, KeyboardInterrupt):
            if started:
                try:
                    self.request("ABORT", timeout=3)
                except Exception:
                    pass  # Firmware expires and cleans up an abandoned upload.
            raise


def choose_port(ports) -> str:
    devices = sorted({str(port.device) for port in ports
                      if port.vid == 0x374E and port.pid in range(0x0100, 0x0109)
                      and not any(word in (getattr(port, "interface", None) or "").lower()
                                  for word in ("audio", "video", "jtag"))})
    if len(devices) != 1:
        raise TransferError("需要恰好一台 USB 连接的 Chromatic，也可用 --port 指定已知串口。")
    return devices[0]


def main() -> int:
    parser = argparse.ArgumentParser(description="把 GB/GBC ROM 导入 Chromatic 的 microSD")
    parser.add_argument("roms", nargs="+", type=Path, metavar="ROM")
    parser.add_argument("--port", help="串口名称，默认查找一台 Chromatic")
    args = parser.parse_args()

    try:
        import serial
        from serial.tools import list_ports
    except ModuleNotFoundError:
        print("此工具需要 pyserial。", file=sys.stderr)
        return 1

    try:
        roms = [Rom.from_path(path) for path in args.roms]
        if len({rom.name.casefold() for rom in roms}) != len(roms):
            raise TransferError("选中的几个 ROM 使用了相同文件名。")
        device = args.port or choose_port(list_ports.comports())
        # Preconfigure inactive modem lines before open. Do not toggle the
        # Chromatic's ESP boot/restart controls or enter download mode.
        port = serial.Serial(baudrate=BAUD_RATE, timeout=0.15, write_timeout=3,
                             exclusive=True if os.name == "posix" else None)
        port.dtr = False
        port.rts = False
        port.port = device
        with port:
            console = Console(port)
            console.connect()
            for rom in roms:
                print(f"正在导入 {rom.name}", flush=True)

                def progress(written: int, total: int) -> None:
                    if written == total or written // 32768 != (written - console.block_size) // 32768:
                        print(f"\r已发送 {written}/{total} 字节", end="", flush=True)

                try:
                    console.import_rom(rom, rom.read(), progress)
                except Rejected as error:
                    if (error.command, error.reason) != ("BEGIN", "EXISTS"):
                        raise
                    print(f"{rom.name} 已存在，保留 SD 卡上的文件。")
                    continue
                print(f"\r已校验并写入 {rom.name}                ")
    except KeyboardInterrupt:
        print("\n导入已取消。", file=sys.stderr)
        return 130
    except (TransferError, OSError) as error:
        print(f"\n{error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
