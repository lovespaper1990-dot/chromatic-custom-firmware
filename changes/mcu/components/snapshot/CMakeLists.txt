idf_component_register(SRCS "snapshot.c" "slot.c" INCLUDE_DIRS "."
    REQUIRES sdmmc
    PRIV_REQUIRES crc fatfs esp_driver_sdmmc esp_driver_uart)
