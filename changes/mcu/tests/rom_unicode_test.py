"""Run the production filename formatter and ESP-IDF FatFs on a FAT32 test volume."""
import os
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory


root = Path(__file__).resolve().parents[1]
config = (root / "sdkconfig").read_text()
defaults = (root / "sdkconfig.defaults").read_text()
for source in (config, defaults):
    assert "CONFIG_FATFS_API_ENCODING_UTF_8=y" in source
    assert "CONFIG_FATFS_LFN_HEAP=y" in source

ui = (root / "components/osd/system/rom_browser_ui.c").read_text()
formatters = []
for name in ("DecodeDisplayCharacter", "MakeDisplayName"):
    match = re.search(rf"^static [^\n]+\b{name}\(.*?^}}", ui, re.M | re.S)
    assert match is not None
    formatters.append(match[0])

font = (root / "components/fonts/osd_cjk.c").read_text()
glyphs = sorted({ord(glyph) for glyph in re.findall(r"    /\* (.) \*/", font)})
assert len(glyphs) >= 3700 and 0x1f680 not in glyphs

idf = Path(os.environ["IDF_PATH"])
fatfs = idf / "components/fatfs/src"
with TemporaryDirectory(prefix="chromatic-rom-unicode-") as dirname:
    tmp = Path(dirname)
    (tmp / "display_name_under_test.h").write_text("\n".join(formatters))
    (tmp / "glyphs_under_test.h").write_text(
        "static const uint32_t glyphs[] = {" + ",".join(map(str, glyphs)) + "};\n"
    )
    config_lines = [
        f"#define {key} {1 if value == 'y' else value}"
        for key, value in re.findall(r"^(CONFIG_(?:FATFS_|WL_)[^=]+)=(.+)$", config, re.M)
        if value != "n"
    ]
    (tmp / "sdkconfig.h").write_text("\n".join(config_lines))
    subprocess.run([
        os.environ.get("CC", "cc"), "-std=c11", "-DportTICK_PERIOD_MS=10",
        "-I", str(tmp), "-I", str(fatfs), "-I", str(root / "tests/host/stubs"),
        str(root / "tests/host/rom_unicode_test.c"), str(fatfs / "ff.c"),
        str(fatfs / "ffunicode.c"), "-o", str(tmp / "test"),
    ], check=True)
    subprocess.run([str(tmp / "test")], check=True)
