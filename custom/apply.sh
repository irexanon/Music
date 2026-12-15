#!/usr/bin/env bash
# ==========================================================================
# custom/apply.sh
# Applies Music rebranding and UI privacy/cleanup patches cleanly onto an
# upstream vivizzz007/vivi-music checkout.
#
# Usage:
#   bash custom/apply.sh /path/to/vivi-music
# ==========================================================================
set -euo pipefail

TARGET="${1:-$PWD}"
APP_NAME="${APP_NAME:-Music}"

if [ ! -f "$TARGET/app/build.gradle.kts" ] || [ ! -d "$TARGET/app/src/main/kotlin/com/music/vivi" ]; then
  echo "❌ Target does not look like a vivi-music checkout: $TARGET" >&2
  exit 1
fi

echo "→ Applying Music patch overlay onto: $TARGET (APP_NAME=$APP_NAME)"

python3 - "$TARGET" "$APP_NAME" <<'PY'
import re
import sys
from pathlib import Path

target = Path(sys.argv[1])
app_name = sys.argv[2]


def find_balanced_end(text: str, open_idx: int, open_ch: str = "(", close_ch: str = ")") -> int:
    """Return index just after the matching closing delimiter starting at open_idx."""
    depth = 0
    i = open_idx
    n = len(text)
    in_str = None
    esc = False
    while i < n:
        ch = text[i]
        if in_str:
            if esc:
                esc = False
            elif ch == "\\":
                esc = True
            elif ch == in_str:
                in_str = None
        else:
            if ch in ('"', "'"):
                in_str = ch
            elif ch == "/" and i + 1 < n and text[i + 1] == "/":
                nl = text.find("\n", i)
                i = n if nl == -1 else nl + 1
                continue
            elif ch == open_ch:
                depth += 1
            elif ch == close_ch:
                depth -= 1
                if depth == 0:
                    return i + 1
        i += 1
    raise SystemExit(f"Unbalanced delimiter {open_ch}{close_ch} starting at {open_idx}")


def remove_call_containing(text: str, call_name: str, marker: str) -> str:
    """Remove a balanced `call_name(...)` (plus optional trailing comma/line) containing `marker`."""
    idx = 0
    while True:
        pos = text.find(f"{call_name}(", idx)
        if pos == -1:
            raise SystemExit(f"Could not find {call_name}(...) containing {marker!r}")
        line_start = text.rfind("\n", 0, pos) + 1
        if "//" in text[line_start:pos]:
            idx = pos + len(call_name)
            continue
        open_paren = pos + len(call_name)
        end = find_balanced_end(text, open_paren, "(", ")")
        # Also consume trailing Kotlin lambda `{ ... }` if present (e.g. `Surface(...) { ... }`)
        peek = end
        while peek < len(text) and text[peek] in " \t\n":
            peek += 1
        if peek < len(text) and text[peek] == "{":
            end = find_balanced_end(text, peek, "{", "}")
        block = text[pos:end]
        if marker in block:
            # Expand backwards to start of line
            line_start = text.rfind("\n", 0, pos)
            start = 0 if line_start == -1 else line_start + 1
            # Consume optional trailing comma and newline
            tail = end
            while tail < len(text) and text[tail] in " \t":
                tail += 1
            if tail < len(text) and text[tail] == ",":
                tail += 1
            if tail < len(text) and text[tail] == "\n":
                tail += 1
            return text[:start] + text[tail:]
        idx = pos + len(call_name)


# ---------------------------------------------------------------------------
# 1. App Name -> Music (launcher name, About title, Setup Wizard name)
# ---------------------------------------------------------------------------
app_name_xml = target / "app/src/main/res/values/app_name.xml"
src = app_name_xml.read_text(encoding="utf-8")
updated, n = re.subn(
    r'(<string\s+name="app_name">)[^<]*(</string>)',
    rf"\g<1>{app_name}\g<2>",
    src,
    count=1,
)
if n != 1:
    raise SystemExit("Failed to update app_name in values/app_name.xml")
app_name_xml.write_text(updated, encoding="utf-8")

# Rebrand About header title across all updater_strings*.xml locales
for p in sorted((target / "app/src/main/res").glob("values*/updater_strings*.xml")):
    txt = p.read_text(encoding="utf-8")
    new_txt, count = re.subn(
        r'(<string\s+name="vivi_music_title">)[^<]*(</string>)',
        rf"\g<1>{app_name}\g<2>",
        txt,
    )
    if count:
        p.write_text(new_txt, encoding="utf-8")

vivi_strings = target / "app/src/main/res/values/vivi_strings.xml"
if vivi_strings.exists():
    vs = vivi_strings.read_text(encoding="utf-8")
    vs_new, _ = re.subn(
        r'(<string\s+name="setup_welcome_app_name">)[^<]*(</string>)',
        rf"\g<1>{app_name}\g<2>",
        vs,
        count=1,
    )
    vivi_strings.write_text(vs_new, encoding="utf-8")

# ---------------------------------------------------------------------------
# 2. SettingsDropdownMenu.kt: Hide "About" from the topbar Settings popup
# ---------------------------------------------------------------------------
dropdown_path = target / "app/src/main/kotlin/com/music/vivi/ui/screens/SettingsDropdownMenu.kt"
dd = dropdown_path.read_text(encoding="utf-8")

dd, n_shape = re.subn(
    r'(title\s*=\s*stringResource\(R\.string\.settings\),\s*icon\s*=\s*R\.drawable\.settings,\s*shape\s*=\s*)listItemShape\(0,\s*2,\s*16\.dp\)',
    r'\1listItemShape(0, 1, 16.dp)',
    dd,
    count=1,
)
if n_shape != 1:
    raise SystemExit("Failed to update Settings item shape in SettingsDropdownMenu.kt")

dd = remove_call_containing(dd, "Surface", 'onNavigate("settings/about")')
dd = dd.replace("// --- Section 3: Settings & About ---", "// --- Section 3: Settings ---")
dropdown_path.write_text(dd, encoding="utf-8")

# ---------------------------------------------------------------------------
# 3. AboutScreen.kt: Hide Dev name, Support, GitHub Stars, Website, Telegram,
#    and License (plus top header GitHub repo button & SupportDialog)
# ---------------------------------------------------------------------------
about_path = target / "app/src/main/kotlin/com/music/vivi/ui/screens/settings/AboutScreen.kt"
ab = about_path.read_text(encoding="utf-8")

# Remove GitHub star fetch LaunchedEffect
ab = re.sub(
    r'\n[ \t]*LaunchedEffect\(Unit\)\s*\{\s*gitHubViewModel\.fetchStarCount\(\)\s*\}\s*',
    '\n',
    ab,
    count=1,
)

# Clean SupportDialog state & unused UI helpers
for line_pat in (
    r'^[ \t]*val uriHandler = LocalUriHandler\.current\n',
    r'^[ \t]*var showSupportDialog by remember \{ mutableStateOf\(false\) \}\n',
    r'^[ \t]*val cloverShape = MaterialShapes\.Clover4Leaf\.toShape\(\)\n',
    r'^[ \t]*val cookieShape = MaterialShapes\.Cookie7Sided\.toShape\(\)\n',
):
    ab = re.sub(line_pat, '', ab, count=1, flags=re.MULTILINE)

# Hide GitHub repo trailing button in top header card using brace balancing
trail_m = re.search(r',\s*trailingContent\s*=\s*\{', ab)
if not trail_m:
    raise SystemExit("Could not find trailingContent in AboutScreen.kt")
brace_start = ab.find("{", trail_m.start())
brace_end = find_balanced_end(ab, brace_start, "{", "}")
ab = ab[:trail_m.start()] + ab[brace_end:]

# Remove Developer Section ExpressiveSettingGroup (Dev name, Support, GitHub Stars, Website, Telegram)
ab = remove_call_containing(ab, "ExpressiveSettingGroup", "R.string.developer_name")
ab = ab.replace("        // Developer Section\n", "", 1)

# Remove extra spacer that preceded the removed Developer group
ab = re.sub(
    r'(\n[ \t]*Spacer\(modifier = Modifier\.height\(10\.dp\)\)\s*\n)(?=[ \t]*\n*(?://[^\n]*\n)*[ \t]*Spacer\(modifier = Modifier\.height\(10\.dp\)\)\s*\n\s*// App Information Section)',
    '\n',
    ab,
    count=1,
)

# Remove License item from App Information ExpressiveSettingGroup
ab = remove_call_containing(ab, "Material3SettingsItem", "R.string.license")

# Remove SupportDialog invocation and helper composable
sd_idx = ab.find("if (showSupportDialog)")
if sd_idx != -1:
    brace_start = ab.find("{", sd_idx)
    brace_end = find_balanced_end(ab, brace_start, "{", "}")
    ls = ab.rfind("\n", 0, sd_idx) + 1
    le = brace_end + (1 if brace_end < len(ab) and ab[brace_end] == "\n" else 0)
    ab = ab[:ls] + ab[le:]

ab = re.sub(
    r'\n@Composable\s*\nprivate fun SupportDialog\(.*$',
    '\n',
    ab,
    count=1,
    flags=re.DOTALL,
)

about_path.write_text(ab, encoding="utf-8")

# ---------------------------------------------------------------------------
# 4. SettingsSearch.kt: Hide Support, Website, Telegram, License, GitHub Stars
#    from Settings search results
# ---------------------------------------------------------------------------
search_path = target / "app/src/main/kotlin/com/music/vivi/ui/screens/settings/SettingsSearch.kt"
if search_path.exists():
    ss = search_path.read_text(encoding="utf-8")
    hidden_keys = (
        "R.string.support",
        "R.string.website",
        "R.string.telegram_channel",
        "R.string.license",
        "R.string.github_stars",
    )
    filtered_lines = [
        ln for ln in ss.splitlines(keepends=True)
        if not any(f"SettingSearchItem({k}," in ln for k in hidden_keys)
    ]
    search_path.write_text("".join(filtered_lines), encoding="utf-8")

print("✅ Music patch overlay applied cleanly.")
PY
