# Upstream firmware

Base is the ModRetro Chromatic 4.6 / FPGA 18.14 custom firmware, dev6.2 snapshot baseline `27c1b7c33c37f87f7a22d6c17911bcd30afbe388`. Preserve its GPLv3 and inherited notices.

SD cartridge loading, mapper/RTC helpers and browser are derived from CursedToast's [ChroMagic](https://github.com/cursedtoast2/ChroMagic/tree/e611a1ef36eb9aa93f706d836f5b0e46129d7137), GPLv3. The upstream NOTICE, original license texts and file notices remain applicable. The Game Boy core is based on MiSTer's Gameboy core and its upstream MiST port. SameBoy-derived boot ROM source retains MIT notices.

The CDC-only implementation follows the Chromatic USB protocol and uses the [Magic Trick](https://github.com/agentichunter-blip/magic-trick/tree/edfcc0b0a90e6dd81270b69d42a53d16beb9bdd6) CDC-only design as a reference. No game ROMs or personal saves are included.
