"""Exercise the real ROM browser catalog against generated host directories."""
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory


root = Path(__file__).resolve().parents[1]
components = root / "components"
host = root / "tests/host"
with TemporaryDirectory(prefix="chromatic-catalog-", dir="/tmp") as dirname:
    tmp = Path(dirname)
    roms = tmp / "ROMS"
    roms.mkdir()
    for index in reversed(range(286)):
        (roms / f"游戏{index:03d}.GB").touch()
    (roms / "游戏000.GB.sav").touch()
    for folder, count, prefix in (
        ("A-full", 512, "game"),
        ("B-too-many", 513, "game"),
        ("C-name-budget", 280, "a" * 231),
    ):
        directory = roms / folder
        directory.mkdir()
        for index in reversed(range(count)):
            (directory / f"{prefix}{index:03d}.gbc").touch()
        (directory / "README.txt").touch()

    (tmp / "lvgl.h").write_text("typedef struct lv_style_t lv_style_t;\n")
    includes = (
        tmp, root / "main", components / "osd", components / "osd/system",
        components / "common", components / "button", components / "dlist",
        components / "snapshot", host / "stubs",
    )
    executable = tmp / "catalog-test"
    command = [
        os.environ.get("CC", "cc"), "-std=c11", "-D_DARWIN_C_SOURCE",
        "-D_POSIX_C_SOURCE=200809L", f'-DROM_BROWSER_ROOT="{roms}"',
        "-fsanitize=address,undefined", "-Wall", "-Wextra", "-Werror",
    ]
    for include in includes:
        command += ["-I", str(include)]
    command += [str(root / "main/rom_browser.c"), str(host / "rom_catalog_test.c"),
                "-o", str(executable)]
    subprocess.run(command, check=True)
    subprocess.run([str(executable)], check=True)
