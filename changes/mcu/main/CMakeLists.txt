cmake_minimum_required(VERSION 3.22)

idf_component_register(
    SRCS
        "main.c" "gfx.c" "fpga_tx.c" "fpga_rx.c" "fpga_common.c" "pwrmgr.c"
        "cart_link.c" "cart_bulk.c" "cart_mapper.c" "cart_rtc.c"
        "rom_browser.c" "virtual_cart.c" "sd_publish.c"
        "rom_import.c" "rom_import_core.c" "rom_identity.c"
    INCLUDE_DIRS "."
    REQUIRES
        images esp_driver_uart esp_driver_spi esp_driver_gpio nvs_flash fatfs
        common battery button osd menu_mgr settings mutex
        console crc snapshot
    PRIV_REQUIRES mbedtls
)
