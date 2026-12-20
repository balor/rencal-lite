# renCal Lite

Lightweight, native C++/Qt Quick + Rust (`caldir-core`) calendar client for Linux / [Omarchy](https://omarchy.org) — a drop-in native alternative to [renCal](https://github.com/t4t5/rencal) sharing the same [caldir](https://caldir.org) calendar storage, providers, and configuration.

> **Upstream credit:** renCal Lite is an unofficial native rewrite inspired by [t4t5/rencal](https://github.com/t4t5/rencal) and powered by [`caldir-core`](https://caldir.org). It reads and writes the exact same `~/caldir/` `.ics` files, `~/.config/caldir/config.toml`, and `~/.config/rencal/config.toml` so you can run it alongside or in place of renCal seamlessly.

## Why renCal Lite?

- **No WebView / Electron overhead** — single native Qt Quick binary (~12 MiB stripped) with built-in D-Bus notifications (no separate reminder daemon needed).
- **Low memory & thread footprint** — measured live against 17 Google calendars, 2 connected accounts, and 4,213 `.ics` events: **~126 MiB PSS** (~100 MiB private RAM), **1 process**, **20 idle threads**, and full 17-calendar concurrent sync in ~4.1s.
- **Native Omarchy integration** — live palette tracking (`~/.config/omarchy/current/theme/colors.toml`), Hyprland corner radius, and full 1:1 localization for all **50 Omarchy languages**.
- **Drop-in config compatibility** — shares `first_day_of_week`, `auto_sync_enabled`, `show_week_numbers`, and `[groups]` in `~/.config/rencal/config.toml`, syncs `default_reminders` natively with `~/.config/caldir/config.toml`, and keeps Qt-only preferences namespaced under `[qt]`.

## Features

- **Views:** Month (virtualized infinite scroll), Week, Day (with cascading overlap layout), Year overview, and Agenda sidebar with mini-calendar.
- **Sync & providers:** Google Calendar, iCloud, Outlook, CalDAV, and Webcal via installed `caldir-provider-*` binaries, including custom Google Cloud OAuth credentials, expired OAuth session detection + 1-click reconnect, and batched auto-sync on edits/window blur.
- **Events:** Create, edit, duplicate, drag-and-drop reschedule/resize, recurring events (with `This event` / `This and following` / `All events` scopes), RSVP responses, multi-reminders, per-event Google colors (`X-GOOGLE-COLOR-ID`), clickable conference links (Google Meet / Zoom / Teams), quick-add natural input, and `.ics` drag-and-drop / CLI import.
- **Keyboard-driven:** Vim-style navigation (`j`/`k`, `t`, `m`/`w`/`d`/`y`, `n`/`a`, `Ctrl+K` / `/`, `Ctrl+B`, `s`, `,`, `?`, `q`).
- **Desktop reminders:** Native D-Bus notifications with interactive **Open** and **Join meeting** actions.

## Dependencies (Arch / Omarchy)

```bash
sudo pacman -S --needed base-devel cmake rust qt6-base qt6-declarative qt6-svg
```

For remote calendar sync, install the `caldir` provider binaries (`caldir-provider-google`, `caldir-provider-icloud`, `caldir-provider-outlook`, `caldir-provider-caldav`, `caldir-provider-webcal`) on `$PATH` (or alongside an existing `renCal` install in `/usr/lib/renCal/providers`).

## Build & Run

```bash
./bin/build
./build/rencal-lite
```

### Install locally

```bash
cmake --install build --prefix ~/.local
```

## Tests

```bash
# Rust bridge unit tests
cargo test --manifest-path rust-bridge/Cargo.toml

# C++ / QML / i18n / integration tests (offscreen)
./bin/test -V
```

## License

MIT — see [LICENSE](LICENSE).
