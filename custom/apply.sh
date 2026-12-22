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
    """Remove a balanced `call_name(...)` (plus optional trailing lambda/comma/line) containing `marker`."""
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
        # Consume trailing Kotlin lambda `{ ... }` if present (e.g. `Surface(...) { ... }`)
        peek = end
        while peek < len(text) and text[peek] in " \t\n":
            peek += 1
        if peek < len(text) and text[peek] == "{":
            end = find_balanced_end(text, peek, "{", "}")
        block = text[pos:end]
        if marker in block:
            line_start = text.rfind("\n", 0, pos)
            start = 0 if line_start == -1 else line_start + 1
            tail = end
            while tail < len(text) and text[tail] in " \t":
                tail += 1
            if tail < len(text) and text[tail] == ",":
                tail += 1
            if tail < len(text) and text[tail] == "\n":
                tail += 1
            return text[:start] + text[tail:]
        idx = pos + len(call_name)


def replace_string_tag_value(xml: str, name: str, value: str) -> str:
    return re.sub(
        rf'(<string\s+name="{re.escape(name)}"[^>]*>)[^<]*(</string>)',
        lambda m: f"{m.group(1)}{value}{m.group(2)}",
        xml,
    )


def sanitize_vivi_in_string_tags(xml: str, allowed_names=None) -> str:
    """Replace user-visible ViviMusic / vivimusic / Vivi Music / Vividh text inside <string> values."""
    def repl(m):
        prefix, name, val, suffix = m.group(1), m.group(2), m.group(3), m.group(4)
        if allowed_names is not None and name not in allowed_names:
            return m.group(0)
        new_val = val
        # Specific overrides first
        if name == "wrapped_special_thanks":
            new_val = f"Thanks for listening with {app_name}"
        elif name in ("vivi_equalizer", "eq_enable_title"):
            new_val = "Equalizer"
        elif name in ("eq_preset_vivi_signature", "eq_label_vivi"):
            new_val = "Signature"
        elif name in ("youtube_decryption_settings", "youtube_decryption_support"):
            new_val = "Extractor"
        else:
            new_val = re.sub(r'\bVIVI\s*MUSIC\b', app_name, new_val, flags=re.I)
            new_val = re.sub(r'\bvivi-music\b', app_name, new_val, flags=re.I)
            new_val = re.sub(r'\bvivimusic\b', app_name, new_val, flags=re.I)
        return f"{prefix}{new_val}{suffix}"

    return re.sub(
        r'(<string\s+name="([^"]+)"[^>]*>)([^<]*)(</string>)',
        repl,
        xml,
    )


# ---------------------------------------------------------------------------
# 1. App Name & User-Facing Strings -> Music (all locales)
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

# Rebrand updater_strings*.xml across all locales
for p in sorted((target / "app/src/main/res").glob("values*/updater_strings*.xml")):
    txt = p.read_text(encoding="utf-8")
    new_txt = replace_string_tag_value(txt, "vivi_music_title", app_name)
    new_txt = sanitize_vivi_in_string_tags(
        new_txt,
        allowed_names={"vivi_music_version", "update_includes_features"},
    )
    if new_txt != txt:
        p.write_text(new_txt, encoding="utf-8")

# Rebrand vivi_strings*.xml across all locales (Wrapped, Setup Wizard, Equalizer, Discord, Canvas, etc.)
vivi_string_targets = {
    "setup_welcome_app_name",
    "setup_permissions_desc",
    "setup_community_website_desc",
    "setting_up_vivimusic",
    "whats_new_title",
    "wrapped_intro_title",
    "wrapped_end_thanks",
    "wrapped_logo_content_description",
    "wrapped_special_thanks",
    "vivimusic_1",
    "canvas_source_auto_desc",
    "canvas_source_vivimusic",
    "canvas_source_vivimusic_desc",
    "vivi_equalizer",
    "eq_enable_title",
    "eq_preset_vivi_signature",
    "eq_label_vivi",
    "youtube_decryption_settings",
    "youtube_decryption_support",
    "last_fm_send_likes_description",
    "listening_to_vivimusic",
    "visit_vivimusic",
    "tap_to_open",
    "tap_to_play",
    "play_on_app",
    "crash_report_subject",
    "discord_playing_vivimusic",
    "discord_watching_vivimusic",
    "discord_competing_vivimusic",
}
for p in sorted((target / "app/src/main/res").glob("values*/vivi_strings*.xml")):
    txt = p.read_text(encoding="utf-8")
    new_txt = sanitize_vivi_in_string_tags(txt, allowed_names=vivi_string_targets)
    new_txt = replace_string_tag_value(new_txt, "setup_welcome_app_name", app_name)
    new_txt = replace_string_tag_value(new_txt, "wrapped_intro_title", app_name)
    if new_txt != txt:
        p.write_text(new_txt, encoding="utf-8")

# Rebrand strings*.xml across all locales (Discord info & release notification info)
for p in sorted((target / "app/src/main/res").glob("values*/strings*.xml")):
    txt = p.read_text(encoding="utf-8")
    new_txt = sanitize_vivi_in_string_tags(
        txt,
        allowed_names={"discord_information", "new_release_notifications_info"},
    )
    if new_txt != txt:
        p.write_text(new_txt, encoding="utf-8")

# Rebrand Wrapped Kotlin string literals
wrapped_const = target / "app/src/main/kotlin/com/music/vivi/ui/screens/wrapped/WrappedConstants.kt"
if wrapped_const.exists():
    wc = wrapped_const.read_text(encoding="utf-8")
    wc = wc.replace('val PLAYLIST_NAME = "vivimusic $YEAR"', f'val PLAYLIST_NAME = "{app_name} $YEAR"')
    wrapped_const.write_text(wc, encoding="utf-8")

wrapped_data = target / "app/src/main/kotlin/com/music/vivi/ui/screens/wrapped/WrappedData.kt"
if wrapped_data.exists():
    wd = wrapped_data.read_text(encoding="utf-8")
    wd = wd.replace("found vivimusic recently", f"found {app_name} recently")
    wrapped_data.write_text(wd, encoding="utf-8")

# Rebrand ListenTogether server display name/operator (keep wss URL intact)
lt_servers = target / "app/src/main/kotlin/com/music/vivi/listentogether/ListenTogetherServers.kt"
if lt_servers.exists():
    lts = lt_servers.read_text(encoding="utf-8")
    lts = lts.replace('"name": "ViviMusic Sync Server"', f'"name": "{app_name} Sync Server"')
    lts = lts.replace('"operator": "Vividh"', f'"operator": "{app_name}"')
    lt_servers.write_text(lts, encoding="utf-8")

# Rebrand updater display headings & Discord RPC fallback link/label
updater_kt = target / "app/src/main/kotlin/com/music/vivi/vivimusic/updater/vivimusicupdater.kt"
if updater_kt.exists():
    uk = updater_kt.read_text(encoding="utf-8")
    uk = uk.replace('text = "VIVI MUSIC $displayVer"', f'text = "{app_name} $displayVer"')
    uk = uk.replace('text = "VIVI MUSIC VERSION $displayVer"', f'text = "{app_name} Version $displayVer"')
    updater_kt.write_text(uk, encoding="utf-8")

discord_rpc = target / "app/src/main/kotlin/com/music/vivi/utils/DiscordRPC.kt"
if discord_rpc.exists():
    dr = discord_rpc.read_text(encoding="utf-8")
    dr = dr.replace('"Visit vivimusic"', f'"Visit {app_name}"')
    dr = dr.replace('"https://github.com/vivizzz007/vivi-music"', '"https://github.com/irexanon/Music"')
    discord_rpc.write_text(dr, encoding="utf-8")

discord_settings = target / "app/src/main/kotlin/com/music/vivi/ui/screens/settings/integrations/DiscordSettings.kt"
if discord_settings.exists():
    ds = discord_settings.read_text(encoding="utf-8")
    ds = ds.replace('"https://github.com/vivizzz007/vivi-music"', '"https://github.com/irexanon/Music"')
    discord_settings.write_text(ds, encoding="utf-8")

# ---------------------------------------------------------------------------
# 2. SettingsDropdownMenu.kt: Hide top GitHub/Update/Changelog/Share icons row
#    AND hide "About" from the topbar Settings popup
# ---------------------------------------------------------------------------
dropdown_path = target / "app/src/main/kotlin/com/music/vivi/ui/screens/SettingsDropdownMenu.kt"
dd = dropdown_path.read_text(encoding="utf-8")

# Remove unused GitHub star / update check state & LaunchedEffect inside SettingsDropdownMenu
dd = remove_call_containing(dd, "LaunchedEffect", "gitHubViewModel.checkStarStatus")
for line_pat in (
    r'^[ \t]*val uriHandler = LocalUriHandler\.current\n',
    r'^[ \t]*val context = LocalContext\.current\n',
    r'^[ \t]*var isUpdateAvailable by remember \{ mutableStateOf\(getUpdateAvailableState\(context\)\) \}\n',
    r'^[ \t]*val isStarred by gitHubViewModel\.isStarred\.collectAsState\(\)\n',
):
    dd = re.sub(line_pat, '', dd, count=1, flags=re.MULTILINE)

# Remove entire top icons row/group (Star Repo, Update, Changelog, Share App)
if re.search(r'\bExpressiveConnectedButtonGroup\s*\(', dd):
    dd = remove_call_containing(dd, "ExpressiveConnectedButtonGroup", 'contentDescription = "Star Repo"')
elif re.search(r'\bRow\s*\(', dd):
    dd = remove_call_containing(dd, "Row", 'contentDescription = "Star Repo"')
dd = dd.replace("        // --- 0. Connected Top Actions Row ---\n", "", 1)
dd = dd.replace("        // --- 0. Chrome-like Top Icons Row with Circular Backgrounds ---\n", "", 1)
dd = re.sub(r'^[ \t]*Spacer\(modifier = Modifier\.height\(4\.dp\)\)\n', '', dd, count=1, flags=re.MULTILINE)

# Keep Settings as a single rounded item and remove About item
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
# 3. SetupWizardScreen.kt:
#    - Hide "By Vividh P Ashokan" pill on Welcome screen
#    - Hide "Auto update check" item on Permissions step
#    - Sanitize fetched Privacy Policy text (ViviMusic -> Music)
#    - Remove "Join our community" step (GitHub/Telegram/Website) and renumber
#      final step cleanly (steps 0 -> 1 -> 2 -> 3)
# ---------------------------------------------------------------------------
setup_path = target / "app/src/main/kotlin/com/music/vivi/ui/screens/setup/SetupWizardScreen.kt"
sw = setup_path.read_text(encoding="utf-8")

# Hide "By Vividh P Ashokan" Surface pill on Welcome step
sw = remove_call_containing(sw, "Surface", 'text = "By Vividh P Ashokan"')

# Hide "Auto update check" item on Permissions step
sw = remove_call_containing(sw, "add", "R.string.auto_update_check")

# Sanitize Privacy Policy text so it shows Music instead of ViviMusic
sw, n_priv = re.subn(
    r'privacyText = fetched',
    f'privacyText = fetched.replace("ViviMusic", "{app_name}", ignoreCase = true).replace("https://github.com/vivizzz007/vivi-music/blob/main/LICENSE", "https://www.gnu.org/licenses/gpl-3.0.html")',
    sw,
    count=1,
)
if n_priv != 1:
    raise SystemExit("Failed to sanitize privacyText in SetupWizardScreen.kt")

# Update progress bar from 4 steps to 3 steps
old_progress = """        val targetProgress = when (currentStep) {
            1 -> 0.25f
            2 -> 0.50f
            3 -> 0.75f
            4 -> 1.0f
            else -> 0f
        }"""
new_progress = """        val targetProgress = when (currentStep) {
            1 -> 0.33f
            2 -> 0.67f
            3 -> 1.0f
            else -> 0f
        }"""
if old_progress not in sw:
    raise SystemExit("Could not find targetProgress block in SetupWizardScreen.kt")
sw = sw.replace(old_progress, new_progress, 1)

# Remove Step 3 ("Join our community") branch and renumber Step 4 -> Step 3
step3_m = re.search(r'^[ \t]*3 -> \{', sw, flags=re.MULTILINE)
if not step3_m:
    raise SystemExit("Could not find step `3 -> {` in SetupWizardScreen.kt")
brace_start = sw.find("{", step3_m.start())
brace_end = find_balanced_end(sw, brace_start, "{", "}")
# Verify we found the Community step
if "setup_community_title" not in sw[step3_m.start():brace_end]:
    raise SystemExit("Matched `3 -> {` does not contain setup_community_title!")
le = brace_end + (1 if brace_end < len(sw) and sw[brace_end] == "\n" else 0)
sw = sw[:step3_m.start()] + sw[le:]

sw, n_step4 = re.subn(r'^([ \t]*)4 -> \{', r'\g<1>3 -> {', sw, count=1, flags=re.MULTILINE)
if n_step4 != 1:
    raise SystemExit("Failed to renumber step 4 -> 3 in SetupWizardScreen.kt")

setup_path.write_text(sw, encoding="utf-8")

# ---------------------------------------------------------------------------
# 4. AboutScreen.kt: Hide Dev name, Support, GitHub Stars, Website, Telegram,
#    and License (plus top header GitHub repo button & SupportDialog)
# ---------------------------------------------------------------------------
about_path = target / "app/src/main/kotlin/com/music/vivi/ui/screens/settings/AboutScreen.kt"
ab = about_path.read_text(encoding="utf-8")

ab = re.sub(
    r'\n[ \t]*LaunchedEffect\(Unit\)\s*\{\s*gitHubViewModel\.fetchStarCount\(\)\s*\}\s*',
    '\n',
    ab,
    count=1,
)

for line_pat in (
    r'^[ \t]*val uriHandler = LocalUriHandler\.current\n',
    r'^[ \t]*var showSupportDialog by remember \{ mutableStateOf\(false\) \}\n',
    r'^[ \t]*val cloverShape = MaterialShapes\.Clover4Leaf\.toShape\(\)\n',
    r'^[ \t]*val cookieShape = MaterialShapes\.Cookie7Sided\.toShape\(\)\n',
):
    ab = re.sub(line_pat, '', ab, count=1, flags=re.MULTILINE)

trail_m = re.search(r',\s*trailingContent\s*=\s*\{', ab)
if not trail_m:
    raise SystemExit("Could not find trailingContent in AboutScreen.kt")
brace_start = ab.find("{", trail_m.start())
brace_end = find_balanced_end(ab, brace_start, "{", "}")
ab = ab[:trail_m.start()] + ab[brace_end:]

ab = remove_call_containing(ab, "ExpressiveSettingGroup", "R.string.developer_name")
ab = ab.replace("        // Developer Section\n", "", 1)

ab = re.sub(
    r'(\n[ \t]*Spacer\(modifier = Modifier\.height\(10\.dp\)\)\s*\n)(?=[ \t]*\n*(?://[^\n]*\n)*[ \t]*Spacer\(modifier = Modifier\.height\(10\.dp\)\)\s*\n\s*// App Information Section)',
    '\n',
    ab,
    count=1,
)

ab = remove_call_containing(ab, "Material3SettingsItem", "R.string.license")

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
# 5. SettingsScreen.kt & SettingsSearch.kt: Hide upstream GitHub updater item
#    & stop background checks to vivizzz007/vivi-music
# ---------------------------------------------------------------------------
settings_path = target / "app/src/main/kotlin/com/music/vivi/ui/screens/settings/SettingsScreen.kt"
if settings_path.exists():
    st = settings_path.read_text(encoding="utf-8")
    st = remove_call_containing(st, "LaunchedEffect", "checkForUpdate(")
    st = remove_call_containing(st, "add", "R.string.system_update")
    settings_path.write_text(st, encoding="utf-8")

search_path = target / "app/src/main/kotlin/com/music/vivi/ui/screens/settings/SettingsSearch.kt"
if search_path.exists():
    ss = search_path.read_text(encoding="utf-8")
    hidden_keys = (
        "R.string.support",
        "R.string.website",
        "R.string.telegram_channel",
        "R.string.license",
        "R.string.github_stars",
        "R.string.system_update",
        "R.string.auto_update_check",
        "R.string.beta_updates",
        "R.string.notification_settings",
        "R.string.clear_downloaded_updates",
        "R.string.changelog",
    )
    filtered_lines = [
        ln for ln in ss.splitlines(keepends=True)
        if not any(f"SettingSearchItem({k}," in ln for k in hidden_keys)
    ]
    search_path.write_text("".join(filtered_lines), encoding="utf-8")

# ---------------------------------------------------------------------------
# 6. MainActivity.kt, HomeScreen.kt, AccountSettingsScreen.kt:
#    - Disable "Support ViviMusic ⭐" GitHub star prompt dialog
#    - Hide HomeAnnouncementCard (ViviMusicGroup GitHub announcements)
#    - Hide "Give feedback" GitHub issues button in AccountSettingsScreen
# ---------------------------------------------------------------------------
main_act = target / "app/src/main/kotlin/com/music/vivi/MainActivity.kt"
if main_act.exists():
    ma = main_act.read_text(encoding="utf-8")
    ma = re.sub(
        r'^[ \t]*gitHubViewModel\.checkStarStatus\(this@MainActivity\)\n',
        '',
        ma,
        count=1,
        flags=re.MULTILINE,
    )
    ma, n_star = re.subn(
        r'if \(isSetupCompleted && lastSeenStarPromptVersion\.isNotEmpty\(\)',
        'if (false && isSetupCompleted && lastSeenStarPromptVersion.isNotEmpty()',
        ma,
        count=1,
    )
    if n_star != 1:
        raise SystemExit("Failed to disable GitHub star prompt dialog in MainActivity.kt")
    main_act.write_text(ma, encoding="utf-8")

home_screen = target / "app/src/main/kotlin/com/music/vivi/ui/screens/HomeScreen.kt"
if home_screen.exists():
    hs = home_screen.read_text(encoding="utf-8")
    hs, n_ann = re.subn(
        r'(item\(key = "announcement_card"\)\s*\{\s*AnimatedVisibility\(\s*visible = )announcement != null',
        r'\1false',
        hs,
        count=1,
    )
    if n_ann != 1:
        raise SystemExit("Failed to hide HomeAnnouncementCard in HomeScreen.kt")
    home_screen.write_text(hs, encoding="utf-8")

acct_screen = target / "app/src/main/kotlin/com/music/vivi/ui/screens/settings/AccountSettingsScreen.kt"
if acct_screen.exists():
    ac = acct_screen.read_text(encoding="utf-8")
    ac = remove_call_containing(ac, "Row", "https://github.com/vivizzz007/vivi-music/issues")
    acct_screen.write_text(ac, encoding="utf-8")

print("✅ Music patch overlay applied cleanly.")
PY
