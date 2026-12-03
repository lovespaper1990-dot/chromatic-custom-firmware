# MBC1 和 MBC5 的 SD 快照诊断

`MBC1-Snap-Check.gb` 是 256 KiB 的黑白 GB 诊断程序。`MBC5-Snap-Check.gbc` 是 4 MiB 的彩色 GBC 诊断程序。两份 ROM 都是原创的，各声明 32 KiB 卡带 RAM。

两份 ROM 放进 FAT32 卡的 `ROMS` 后，从「SD 游戏」启动。按 A 切换到下一个状态，按 B 读取四个 RAM bank 的首尾字节。每次切换都会写入相应测试值，所以读档恢复时先看屏幕上方的状态，再按 B 检查四个 bank。两个 ROM 的普通存档使用各自独立的文件。

| 状态 | MBC1 bank（ROM MARK） | MBC5 bank（ROM MARK） | 当前 RAM 首字节 | 当前 RAM 尾字节 |
| --- | --- | --- | --- | --- |
| 00 | 01（A4） | 01（A4） | 20 | DF |
| 01 | 03（A6） | 41（E4） | 32 | CD |
| 02 | 07（A2） | FF（5A） | FF | FF |

状态 02 关闭了 RAM 门控，故直接读取为 FF。B 临时打开 RAM 读取四个 bank，再恢复该状态的门控。状态 00 的四个首字节是 20、21、22、23，状态 01 是 30、31、32、33，状态 02 是 40、41、42、43。每个尾字节等于该 bank 首字节逐位取反。

把状态 00、01、02 分别存入三个槽。完全关机后，从「SD 游戏」重新启动同一诊断 ROM，再乱序读回三槽。每次核对当前 ROM bank、RAM 门控以及四个 RAM bank 的首尾值。两个诊断都应执行这组检查，另用 d7S2 留下的 ROM-only 和实体卡快照回归旧档。

源码脚本 `make_mapper_snapshot_rom.py` 负责生成 ROM，`check_mapper_snapshot_rom.py` 使用电脑端的指令与映射器模型检查显示是否会暴露分页或 RAM 的恢复错误。模型结果不代替 Chromatic 真机存读档验收。
