#include "fpga_tx.h"
#include "osd.h"
#include "rom_browser.h"
#include "rom_browser_ui.h"
#include "snapshot_sd.h"
#include "virtual_cart.h"

#include <assert.h>
#include <string.h>

static const RomBrowserDataSource_t *Catalog;
static sdmmc_card_t Card;
static bool Mounted;
static unsigned MountCount;

void RomBrowserUI_RegisterDataSource(const RomBrowserDataSource_t *Source)
{
    Catalog = Source;
}

esp_err_t SDCard_Mount(sdmmc_card_t **pCard)
{
    assert(!Mounted);
    Mounted = true;
    ++MountCount;
    *pCard = &Card;
    return ESP_OK;
}

esp_err_t SDCard_Unmount(sdmmc_card_t *pCard)
{
    assert(Mounted && pCard == &Card);
    Mounted = false;
    return ESP_OK;
}

esp_err_t VirtualCart_Start(const char *Path)
{
    assert(strcmp(Path, ROM_BROWSER_ROOT "/游戏285.GB") == 0);
    return ESP_OK;
}

esp_err_t VirtualCart_RequestStop(void) { return ESP_OK; }
bool VirtualCart_IsActive(void) { return false; }
bool OSD_IsVisible(void) { return false; }
esp_err_t FPGA_Tx_PulseButtons(uint16_t buttons) { (void)buttons; return ESP_OK; }

int main(void)
{
    assert(RomBrowser_Init() == ESP_OK && Catalog != NULL);
    size_t Count = 0, Selected = 0;
    assert(Catalog->Open(&Count) == ESP_OK && Count == 289);
    assert(Catalog->AtRoot() && Catalog->IsDirectory(0));
    assert(strcmp(Catalog->NameAt(3), "游戏000.GB") == 0);
    assert(strcmp(Catalog->NameAt(Count - 1), "游戏285.GB") == 0);
    assert(Catalog->Start(Catalog->NameAt(Count - 1)) == ESP_OK);

    assert(Catalog->Enter(0, &Count) == ESP_OK && Count == 512);
    assert(!Catalog->AtRoot() && !Catalog->IsDirectory(0));
    assert(strcmp(Catalog->NameAt(Count - 1), "game511.gbc") == 0);
    assert(Catalog->Parent(&Count, &Selected) == ESP_OK && Count == 289 && Selected == 0);

    for (size_t Index = 1; Index <= 2; ++Index)
    {
        // Recover via the same parent callback used by B after either limit.
        assert(Catalog->Enter(Index, &Count) == ESP_ERR_INVALID_SIZE);
        assert(Count == 0 && !Catalog->AtRoot() && Catalog->NameAt(0) == NULL);
        assert(Catalog->Parent(&Count, &Selected) == ESP_OK && Count == 289 && Selected == Index);
        assert(Catalog->AtRoot());
    }

    Catalog->Close();
    assert(Catalog->NameAt(0) == NULL && !Mounted && MountCount == 7);
    puts("PASS ROM catalog: 286 UTF-8 games, full 512-entry folder, both limits and parent recovery");
}
