# Dumb Cat Security Module (dumbcat-guard)

[繁體中文（台灣用語）](README.zh-Hant.md) ｜ **English** ｜ [Français (Québec)](README.fr-CA.md)

A generic Magisk module that runs entirely on the device itself at `127.0.0.1`.
Interface languages: **繁體中文（台灣用語） / English / Français (Québec)**.

## Features

- **Lock-screen guard**: When the screen is locked, ADB / USB data is turned off automatically, keeping only authorized computers; it is restored automatically after unlocking.
- **Cast Away mode**: One tap cuts the mobile network (no service), Wi‑Fi, hotspot, Bluetooth, and wireless ADB, leaving USB for charging only. Manually re-enabling Wi‑Fi / Bluetooth turns it right back off; everything is restored only after the mode is turned off.
- **Local panel 127.0.0.1:8098**: Material 3 Expressive UI that follows the system light/dark mode and wallpaper-based dynamic color (Android 12+).
  - Full USB data cut-off with a timed auto-restore
  - One-tap wireless ADB toggle
  - Cast Away mode toggle
  - Trusted ADB computer management, ADB authorization while the screen is off
  - Rescue and recovery instructions
  - Change the browser login username and password (native window inside the app; the app itself needs no login)
- **X SIM hiding**: Makes X (Twitter) believe the SIM card is Singapore's **Singtel** (`52501`); toggle it on or off from the panel, and X restarts automatically after switching. Requires Vector (or an LSPosed-class framework) on the device and X running.
- **Holiday themes and icons**: Small animations and title icons for 14 holidays, a master holiday switch plus per-item switches, live preview; 7 home-screen icon colors (switchable only inside the shell app).
- **Shell app (Dumb Cat Security Module)**: Packages the local panel as a standalone app with built-in login credentials, a native password-change window, and dynamic color that follows the system.
- **Multi-language and multi-resolution**: 繁體中文（台灣用語）, English, Français (Québec); adapts to phones, tablets, landscape, and desktop widths.

## Notes

- Requires Magisk (Android 8+); some features (Cast Away network cut, vendor ROM behavior) vary by device and ROM.
- X SIM hiding requires Vector (`zygisk_vector`) or LSPosed and only affects `com.twitter.android`.
- Home-screen icon switching works only inside the shell app; opening 8098 directly in a browser still shows holiday effects, but icons cannot be changed there.

## Disclaimer

After I totally blew my driving test in 2023, the highest education I've got left is "dropped out of driving school." I don't know the first thing about computers — everything here was made by AI, so please cut me some slack if something's wrong.

## License

[Unlicense](LICENSE) (public domain) — no conditions; free to use, modify, and redistribute.
