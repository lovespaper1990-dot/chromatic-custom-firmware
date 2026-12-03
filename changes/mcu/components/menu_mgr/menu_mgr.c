#include "menu_mgr.h"
#include "osd_language.h"

#include "osd_shared.h"
#include "lvgl.h"
#include "esp_log.h"
#include "button.h"

#include <stddef.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>

LV_IMG_DECLARE(menu_palette_gbc);
LV_IMG_DECLARE(menu_palette);
LV_IMG_DECLARE(menu_status);
LV_IMG_DECLARE(menu_system);

enum {
    kMenuArtWidth = 143,
    kHeaderHeight = 16,
    kFirstTabX = 9,
    kTabWidth = 18,
    kOriginalTabCount = 5,
    kTabArtHeight = 13,
};

typedef struct MenuMgrCtx
{
    TabID_t eCurTab;
    lv_obj_t *localizedTitle;  // Child of the active tab image.
    lv_obj_t *pHeader;
    const lv_img_dsc_t *pBackground;
    lv_img_dsc_t BodyImage;
    MenuTab_t* pMenus[kNumTabIDs];
} MenuMgrCtx_t;

const lv_point_t _MenuOrigin_px = {
    .x = 8,
    .y = 7,
};

static MenuMgrCtx_t _Ctx;
static lv_color_t HeaderPixels[kHeaderHeight][kMenuArtWidth];
static const lv_img_dsc_t HeaderImage = {
    .header = {
        .cf = LV_IMG_CF_TRUE_COLOR_CHROMA_KEYED,
        .w = kMenuArtWidth,
        .h = kHeaderHeight,
    },
    .data_size = sizeof(HeaderPixels),
    .data = (const uint8_t *)HeaderPixels,
};

static const char* TAG = "MenuMgr";
static OSD_Result_t MenuMgr_OnButton(const Button_t Button, const ButtonState_t State, void *arg);
static OSD_Result_t MenuMgr_Draw(void* arg);
static OSD_Result_t MenuMgr_OnTransition(void *arg);
static void MenuMgr_NextTab(void);
static void MenuMgr_PrevTab(void);
static bool MenuMgr_IsTabActive(TabID_t eID);
static TabID_t MenuMgr_FindNextActiveTab(TabID_t eFrom, bool forward);

OSD_Result_t MenuMgr_Initialize(OSD_Widget_t* const pWidget, lv_obj_t *const pScreen)
{
    if (pScreen == NULL)
    {
        return kOSD_Result_Err_NullDataPtr;
    }

    if (sys_dnode_is_linked(&pWidget->Node))
    {
        return kOSD_Result_Err_MenuAlreadyInit;
    }

    pWidget->fnDraw = MenuMgr_Draw;
    pWidget->fnOnButton = MenuMgr_OnButton;
    pWidget->fnOnTransition = MenuMgr_OnTransition;

    _Ctx.eCurTab = kTabID_First;

    return kOSD_Result_Ok;
}

OSD_Result_t MenuMgr_AddTab(TabID_t eID, MenuTab_t *const pTab)
{
    if ((unsigned)eID >= kNumTabIDs)
    {
        return kOSD_Result_Err_InvalidTabID;
    }

    if ((pTab == NULL) || (pTab->pImageDesc == NULL))
    {
        return kOSD_Result_Err_NullDataPtr;
    }

    if ((_Ctx.pMenus[eID] != NULL) || (pTab->pImgObj != NULL))
    {
        return kOSD_Result_Err_MenuTabAlreadyInit;
    }

    _Ctx.pMenus[eID] = pTab;

    return kOSD_Result_Ok;
}

static void DrawMenuHeader(const lv_img_dsc_t *art, TabID_t id)
{
    static const uint8_t TabSlot[kNumTabIDs] = {
        [kTabID_Status] = 0,
        [kTabID_SDGames] = 1,
        [kTabID_Display] = 2,
        [kTabID_Controls] = 3,
        [kTabID_Palette] = 4,
        [kTabID_ColorTemp] = 4,
        [kTabID_System] = 5,
    };
    static const char SdCardIcon[][10] = {
        "   ##### ",
        "  #    # ",
        " # # # # ",
        " # # # # ",
        " #     # ",
        " #     # ",
        " #     # ",
        " #     # ",
        " ####### ",
    };
    const int sdX = kFirstTabX + kTabWidth;
    const int oldSystemX = kFirstTabX + (kOriginalTabCount - 1) * kTabWidth;
    const int rightEdge = oldSystemX + 2 * kTabWidth;
    const size_t stride = sizeof(HeaderPixels[0]);
    const bool sdActive = id == kTabID_SDGames;
    const lv_color_t black = lv_color_black();

    memcpy(HeaderPixels, art->data, sizeof(HeaderPixels));
    const lv_color_t accent = HeaderPixels[15][6];
    lv_color_t inactiveEdge;
    memcpy(&inactiveEdge, menu_system.data + stride + (kFirstTabX + 5) * sizeof(inactiveEdge),
           sizeof(inactiveEdge));

    // Keep the original icons and arrows. Insert the SD card between Home and Display.
    for (int y = 0; y < kTabArtHeight; ++y)
    {
        lv_color_t *row = HeaderPixels[y];
        memmove(&row[sdX + kTabWidth], &row[sdX],
                (kOriginalTabCount - 1) * kTabWidth * sizeof(*row));
        memcpy(&row[sdX], menu_system.data + y * stride + kFirstTabX * sizeof(*row),
               kTabWidth * sizeof(*row));

        if (sdActive)
        {
            memcpy(&row[oldSystemX + kTabWidth],
                   menu_status.data + y * stride + oldSystemX * sizeof(*row),
                   kTabWidth * sizeof(*row));
            for (int x = sdX; x < sdX + kTabWidth; ++x)
            {
                if (row[x].full == inactiveEdge.full)
                    row[x] = accent;
            }
        }
    }

    const lv_color_t icon = sdActive ? lv_color_white() : lv_color_hex(0xb6b6b6);
    for (int y = 0; y < 9; ++y)
    {
        for (int x = 0; x < 9; ++x)
            HeaderPixels[y + 4][sdX + 4 + x] = SdCardIcon[y][x] == '#' ? icon : black;
    }

    // The active outline joins the panel below. The palette and color-temperature
    // pages are mutually exclusive and share the same position.
    const int selectedX = kFirstTabX + TabSlot[id] * kTabWidth;
    for (int x = kFirstTabX; x < rightEdge; ++x)
    {
        const bool edge = x == selectedX + 1 || x == selectedX + 15;
        HeaderPixels[13][x] = edge ? accent : black;
        HeaderPixels[14][x] = edge ? accent : black;
        const bool inside = x > selectedX + 1 && x < selectedX + 15;
        HeaderPixels[15][x] = inside ? black : accent;
    }
}

static OSD_Result_t MenuMgr_Draw(void* arg)
{
    if (arg == NULL)
    {
        return kOSD_Result_Err_NullDataPtr;
    }

    lv_obj_t *const pScreen = (lv_obj_t*)arg;

    const TabID_t eID = _Ctx.eCurTab;

    if ((unsigned)eID >= kNumTabIDs)
    {
        return kOSD_Result_Err_InvalidTabID;
    }

    MenuTab_t *const pTab = _Ctx.pMenus[eID];
    if ((pTab == NULL) || (pTab->pImageDesc == NULL))
    {
        return kOSD_Result_Err_NullDataPtr;
    }

    const bool chinese = OSD_IsChinese();
    // The stock GB palette image includes an English palette grid. The GBC
    // variant has the same frame and an empty body for a localized grid.
    const lv_img_dsc_t *background = (chinese && eID == kTabID_Palette)
        ? &menu_palette_gbc : pTab->pImageDesc;
    if (pTab->pImgObj == NULL)
    {
        _Ctx.pHeader = lv_img_create(pScreen);
        lv_obj_align(_Ctx.pHeader, LV_ALIGN_TOP_LEFT, _MenuOrigin_px.x, _MenuOrigin_px.y);
        pTab->pImgObj = lv_img_create(pScreen);
        lv_obj_align(pTab->pImgObj, LV_ALIGN_TOP_LEFT,
                     _MenuOrigin_px.x, _MenuOrigin_px.y + kHeaderHeight);
    }
    if (_Ctx.pBackground != background)
    {
        lv_img_cache_invalidate_src(&HeaderImage);
        // The GBC palette body has alpha pixels, but its header matches the
        // regular palette art. Only the body needs the alpha format.
        const lv_img_dsc_t *headerArt = background == &menu_palette_gbc
            ? &menu_palette : background;
        DrawMenuHeader(headerArt, eID);
        lv_img_set_src(_Ctx.pHeader, &HeaderImage);

        const size_t bodyOffset = (size_t)background->header.w * kHeaderHeight
            * lv_img_cf_get_px_size(background->header.cf) / 8;
        lv_img_cache_invalidate_src(&_Ctx.BodyImage);
        _Ctx.BodyImage = *background;
        _Ctx.BodyImage.header.h -= kHeaderHeight;
        _Ctx.BodyImage.data += bodyOffset;
        _Ctx.BodyImage.data_size -= bodyOffset;
        lv_img_set_src(pTab->pImgObj, &_Ctx.BodyImage);
        _Ctx.pBackground = background;
    }

    const bool useTitle = chinese || eID == kTabID_SDGames;
    if (useTitle && !_Ctx.localizedTitle) {
        static const char *const titles[kNumTabIDs] = {
            [kTabID_Status] = "HOME", [kTabID_Display] = "DISPLAY",
            [kTabID_Controls] = "CONTROLS", [kTabID_Palette] = "PALETTE",
            [kTabID_ColorTemp] = "COLOR TEMP", [kTabID_System] = "SYSTEM",
            [kTabID_SDGames] = "SD GAMES",
        };
        // Titles in the stock 143x106 menu art occupy the solid part of the banner.
        lv_obj_t *title = lv_label_create(pTab->pImgObj);
        lv_obj_add_style(title, OSD_GetStyleTextBlack(), 0);
        lv_obj_set_pos(title, 11, 20 - kHeaderHeight);
        lv_obj_set_size(title, 91, 12);
        lv_obj_set_style_pad_top(title, 1, 0);
        lv_obj_set_style_bg_color(title, eID == kTabID_Display
            ? lv_color_hex(0xffe400) : pTab->Accent, 0);
        lv_obj_set_style_bg_opa(title, LV_OPA_COVER, 0);
        lv_label_set_text_static(title, OSD_Text(titles[eID]));
        _Ctx.localizedTitle = title;
    } else if (!useTitle && _Ctx.localizedTitle) {
        lv_obj_del(_Ctx.localizedTitle);
        _Ctx.localizedTitle = NULL;
    }

    if (pTab->Widget.fnDraw != NULL)
    {
        Tab_DrawCtx_t Ctx = { pTab->Menu, pScreen, pTab->Accent };
        pTab->Widget.fnDraw(&Ctx);
    }

    return kOSD_Result_Ok;
}

static OSD_Result_t MenuMgr_OnButton(const Button_t Button, const ButtonState_t State, void *arg)
{
    (void)arg;

    const TabID_t eID = _Ctx.eCurTab;

    if ((unsigned)eID >= kNumTabIDs)
    {
        return kOSD_Result_Err_InvalidTabID;
    }

    MenuTab_t *const pTab = _Ctx.pMenus[eID];
    if (pTab == NULL)
    {
        ESP_LOGE(TAG, "no tab in %s", __func__ );
        return kOSD_Result_Err_NullDataPtr;
    }

    switch (Button)
    {
        // Fall-through
        case kButton_Start:
        case kButton_B:
        case kButton_A:
        case kButton_Down:
        case kButton_Up:
            if (pTab->Widget.fnOnButton != NULL)
            {
                const OSD_Result_t eResult = pTab->Widget.fnOnButton(Button, State, pTab->Menu);

                if (eResult != kOSD_Result_Ok)
                {
                    ESP_LOGE(TAG, "%s OnButton call failed with %d", pTab->Widget.Name, eResult);
                }
            }
            break;
        case kButton_Left:
            if (State == kButtonState_Pressed)
            {
                MenuMgr_PrevTab();
            }
            break;
        case kButton_Right:
            if (State == kButtonState_Pressed)
            {
                MenuMgr_NextTab();
            }
            break;
        default:
            break;
    }

    return kOSD_Result_Ok;
}

static void MenuMgr_NextTab(void)
{
    const TabID_t eNextID = MenuMgr_FindNextActiveTab(_Ctx.eCurTab, true);

    if (eNextID == _Ctx.eCurTab)
    {
        return;
    }

    // Clean up the old tab data
    (void)MenuMgr_OnTransition(NULL);
    _Ctx.eCurTab = eNextID;
}

static void MenuMgr_PrevTab(void)
{
    const TabID_t ePrevID = MenuMgr_FindNextActiveTab(_Ctx.eCurTab, false);

    if (ePrevID == _Ctx.eCurTab)
    {
        return;
    }

    // Clean up the old tab data
    (void)MenuMgr_OnTransition(NULL);
    _Ctx.eCurTab = ePrevID;
}

static bool MenuMgr_IsTabActive(TabID_t eID)
{
    if ((unsigned)eID >= kNumTabIDs)
    {
        return false;
    }

    MenuTab_t *const pTab = _Ctx.pMenus[eID];
    if (pTab == NULL)
    {
        return false;
    }

    if (pTab->fnIsActive == NULL)
    {
        return true;
    }

    return pTab->fnIsActive();
}

static TabID_t MenuMgr_FindNextActiveTab(TabID_t eFrom, bool forward)
{
    TabID_t eCandidate = eFrom;

    for (size_t i = 0; i < kNumTabIDs; i++)
    {
        if (forward)
        {
            eCandidate = (eCandidate + 1 >= kNumTabIDs) ? kTabID_First : eCandidate + 1;
        }
        else
        {
            eCandidate = ((signed)eCandidate - 1 < 0) ? kTabID_Last : eCandidate - 1;
        }

        if (MenuMgr_IsTabActive(eCandidate))
        {
            return eCandidate;
        }
    }

    return eFrom;
}

static OSD_Result_t MenuMgr_OnTransition(void *arg)
{
    (void) arg;
    OSD_Result_t eResult = kOSD_Result_Ok;

    MenuTab_t *const pTab = _Ctx.pMenus[_Ctx.eCurTab];

    if (pTab->Widget.fnOnTransition != NULL)
    {
        eResult = pTab->Widget.fnOnTransition(pTab->Menu);
        if (eResult != kOSD_Result_Ok)
        {
            ESP_LOGE(TAG, "%s OnTransition failed with %d", pTab->Widget.Name, eResult);
        }
    }

    if (pTab->pImgObj != NULL)
    {
        lv_obj_del(pTab->pImgObj);
        lv_obj_del(_Ctx.pHeader);
        pTab->pImgObj = NULL;
        _Ctx.pHeader = NULL;
        _Ctx.pBackground = NULL;
        _Ctx.localizedTitle = NULL;
    }

    return eResult;
}
