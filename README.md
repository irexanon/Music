# Music (Patch Overlay)

Automated patch overlay on top of [vivi-music](https://github.com/vivizzz007/vivi-music), using the same zero-conflict overlay workflow as DotLink.

## What `custom/apply.sh` Patches

- **App Name**: Renames the app to `Music` (`app_name`, About title, and Setup Wizard app name).
- **Settings Popup (`SettingsDropdownMenu.kt`)**: Hides the **About** item from the top-bar Settings popup menu.
- **About Screen (`AboutScreen.kt` & `SettingsSearch.kt`)**: Hides **Developer Name**, **Support**, **GitHub Stars**, **Website**, **Telegram**, **License**, and the header GitHub link.

## Usage

- **Local apply**:
  ```sh
  bash custom/apply.sh /path/to/vivi-music
  ```
- **GitHub Actions**:
  1. Push the contents of `vivi-music-patch/` to a GitHub repository.
  2. Enable **Read and write permissions** under **Settings → Actions → General → Workflow permissions**.
  3. *(Optional)* Add `KEYSTORE`, `KEY_ALIAS`, `KEYSTORE_PASSWORD`, `KEY_PASSWORD` secrets for custom release signing.
  4. Run **Actions → Music Auto-Sync & Release**.
