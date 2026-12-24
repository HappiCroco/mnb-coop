"""Game files for a set of mods, patched as QuarterMaster would, without launching the game.

    python tests/screentest/build.py OUT mod-folder [mod-folder ...]

QuarterMaster's own code (its menu, its input layer) comes out of the main.lua it dumped at the last
launch of the co-op profile (QM_DUMP); every mod's patches are then put on the unpacked game
(game-versions/current) with the patch code of mnb-tools/tools/qm.py. OUT is a throwaway folder: QM_DUMP for
the screen test (main.lua here). A patch that matches nothing is said, and fails the build.
"""
import os
import re
import sys
import tomllib
from pathlib import Path

HERE = Path(__file__).resolve()
GITHUB = HERE.parents[4] # (this repo is in GitHub/published)
VANILLA = Path(os.environ.get("MNB_VANILLA_DIR", GITHUB.parent / "game-versions" / "current"))
DUMP = Path(os.environ.get("QM_DUMP",
    "D:/Games/QuarterMaster/qm-data/workspace/profiles/mnb_co-op_pack/Mods/qm/dump"))
sys.path.insert(0, str(GITHUB / "workspace" / "mnb-tools" / "tools"))
import qm  # noqa: E402

# QuarterMaster's own patch of the menu's buttons (qm-core/src/patch/menu.rs, urb_screens): it matches 1.0
SCREENS = {"times": 1, "match_indent": True, "position": "after", "pattern": '''elseif(menuPage == 10) then
buttons[#buttons+1] = Button.new(32, 686, 60, 30, "menu_back","active", true, mouseOverBack)''',
    "payload": '''elseif(menuPage == 85) then
  if QM and QM.Menu then QM.Menu.registerModModesButtons() end
elseif(menuPage == 86) then
  if QM and QM.Menu then QM.Menu.registerModOptionsButtons() end
elseif(menuPage == 87) then
  if QM and QM.Input then QM.Input.registerControlsButtons() end'''}


def main() -> None:
    out, mods = Path(sys.argv[1]), [Path(m).resolve() for m in sys.argv[2:]]
    texts: dict[str, str] = {}

    def read(t: str) -> str:
        if t not in texts:
            texts[t] = (VANILLA / t).read_text(encoding="utf-8", errors="replace", newline="").replace("\r\n", "\n")
        return texts[t]

    main_lua = (DUMP / "main.lua").read_text(encoding="utf-8", errors="replace", newline="").replace("\r\n", "\n")
    texts["main.lua"] = re.sub(r'(?m)^require\("(?:includes/mods|msEngine)/[^"]+"\)$', "", main_lua)
    texts["includes/urb_engine.lua"], n = qm.apply_pattern(read("includes/urb_engine.lua"), SCREENS)
    bad = 0 if n else 1
    if not n:
        print("QuarterMaster's own menu patch matches nothing")

    files = []
    for mod in mods:
        for f in [mod / "qm.toml", *sorted((mod / "qm").glob("*.toml"))]:
            data = tomllib.loads(f.read_text(encoding="utf-8"))
            files.append((data.get("manifest", {}).get("priority", 0), f, data))
    files.sort(key=lambda x: x[0])
    for _, f, data in files:
        for i, patch in enumerate(data.get("patches", []), 1):
            (kind, p), = patch.items()
            if kind == "module":
                continue # (the test reads those from the mod's folder)
            targets = p["target"] if isinstance(p["target"], list) else [p["target"]]
            hits = 0
            for t in targets:
                if kind == "copy":
                    assert p["position"] == "append", f"{f} #{i}"
                    texts[t], hits = read(t) + "\n" + p.get("payload", ""), 1
                elif kind == "pattern":
                    texts[t], n = qm.apply_pattern(read(t), p)
                    hits += n
                else:
                    # a regex's named group with position "at" is what gets replaced; without one, the match
                    rx = re.compile(p["pattern"])
                    roots = p.get("root_capture", "")
                    texts[t], n = replace(rx, p, roots, read(t))
                    hits += n
            if not hits and targets == ["main.lua"] and p.get("payload", "\0").strip().splitlines()[0].strip() in texts["main.lua"]:
                continue # (the dump's main.lua already has it)
            if not hits:
                bad += 1
                print(f"no match: {f.parent.name}/{f.name} patch {i} on {targets}")
    for t, text in texts.items():
        to = out / t
        to.parent.mkdir(parents=True, exist_ok=True)
        to.write_text(text, encoding="utf-8", newline="\n")
    print(f"{out}: {len(texts)} files for {', '.join(m.name for m in mods)}")
    sys.exit(1 if bad else 0)


def replace(rx: re.Pattern, p: dict, root: str, text: str) -> tuple[str, int]:
    root = root.lstrip("$")
    count = 0

    def one(m: re.Match) -> str:
        nonlocal count
        if p.get("times") and count >= p["times"]:
            return m.group(0)
        count += 1
        payload = re.sub(r"\$(?:\{(\w+)\}|(\w+))",
            lambda v: m.group(int(v[1] or v[2]) if (v[1] or v[2]).isdigit() else (v[1] or v[2])), p.get("payload", ""))
        whole = m.group(0)
        a, b = (m.start(root) - m.start(), m.end(root) - m.start()) if root else (0, len(whole))
        pos = p.get("position", "at")
        if pos == "before":
            return whole[:a] + payload + whole[a:]
        if pos == "after":
            return whole[:b] + payload + whole[b:]
        return whole[:a] + payload + whole[b:]

    return rx.sub(one, text), count


main()
