# Test firmware disclaimer

**This is an unofficial, independently shared, open-source firmware project in experimental public testing.** It is intended for learning and personal testing on the ModRetro Chromatic. ModRetro, Gowin, game publishers, and other related brands provide no compatibility guarantee or technical support commitment for this project.

## Before installing

Read the installation instructions and verify the hardware configuration, firmware version, and file checksums before deciding whether to proceed. Keep the official recovery option available. Use a card reader to back up important in-game saves and the complete `SNAP` and `SNAPV` directories on the FAT32 microSD card. Flash the MCU and FPGA images from the same release package. [Installation instructions](4.6-d7S3.2-install-for-ai.en.md)

Flashing and testing can cause startup failures, display or audio problems, cartridge incompatibility, save-state errors, and missing or damaged saves. Recovery may require additional tools. Test records apply to the devices, cartridges, and procedures described in them.

## Save data and power

Loading a save state rewinds the running game and may change the cartridge RAM that holds in-game progress. Restoring a state for a supported physical cartridge writes to its RAM in the final stage. A power loss or cartridge removal during that stage can leave its save partly written. Wait for the completion message before switching off or changing cards.

Two generations per slot can help recover after an interrupted write. The FAT32 filesystem, the storage controller, and power interruptions can still affect data integrity. Temporary standby requires continuous power. Turning the device off or losing power clears the live standby state.

## Verification scope

For `v4.6-d7S3.2`, hardware testing covered FPGA and ESP32 flashing from a Mac, startup, and the two original MBC1 and MBC5 diagnostic ROMs. The release notes describe the specific save-state tests, outstanding hardware checks, and routed FPGA timing. Earlier dev6.2 testing included a complete power-off and slot 3 restore with the bundled *Tetris* cartridge on one device. [d7S3.2 release notes](4.6-d7S3.2-release-notes.en.md) · [dev6.2 test record](4.6-dev6.2-test测试说明.md)

## License and responsibility

The software is released under the GNU GPLv3 and provided as is under its terms. To the extent permitted by applicable law, the license contains warranty exclusions and limits on liability. Read the full license for the governing terms. [GNU GPLv3](../LICENSE)

The release provides firmware, corresponding source, documentation, and license files. Keep your own game ROMs, personal saves, Gowin license, device serial numbers, Bluetooth addresses, and account credentials private. The installation package may include original diagnostic ROMs listed in the release notes.

## Restoring official firmware

Use the official ModRetro Updater to return to stock firmware and verify that it actually writes both the MCU and the FPGA. This custom FPGA reports the `18.14` base version, so the updater may skip a component it considers current. If the updater reports that the device is already current, cannot identify it, or stops during the update, follow ModRetro support's recovery instructions. A complete return to stock using the official updater remains unverified for this release. [Official updater instructions](https://support.modretro.com/en_us/chromatic-firmware-updater-ryhoYnzCx)

[简体中文免责声明](免责声明.md)
