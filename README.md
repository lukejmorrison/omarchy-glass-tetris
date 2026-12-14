# Glass Tetris for Omarchy

![Glass Tetris Preview](preview.png)

A modern, frosted-glass mini Tetris desktop widget built as a native **Omarchy Shell (`omarchy-shell`)** service plugin. It pins directly onto your Wayland desktop behind your windows (`WlrLayer.Bottom`), supports real Hyprland backdrop blur, stays fully controllable right on the desktop, and includes customizable glass themes, two sizes, and optional crystalline sound effects.

## Features

- **Native Desktop Widget** — runs inside `omarchy-shell` (Quickshell / Qt Quick) on `WlrLayer.Bottom` behind windows, or pin it **On Top** (`WlrLayer.Top`) with one click.
- **Frosted Glass Styling** — 5 curated palettes (**Aurora**, **Omarchy** live theme sync, **Cyber Mint**, **Sunset**, **Frost**) and 3 glass opacity modes (**Air**, **Frost**, **Deep**).
- **Modern Guideline Tetris** — 7-bag randomizer, SRS rotation with wall kicks, ghost landing preview, Hold piece, 3-piece Next queue, lock delay, combos, Back-to-Back Tetris bonuses, and persistent high score.
- **Two Sizes** — switch between **Mini** (`296 × 480`) and **Large** (`390 × 616`) right from the style drawer.
- **Crystalline Sound Effects** — 9 lightweight synthesized glass audio cues via `QtMultimedia`, **muted by default** (zero audio streams until unmuted).
- **Optional Live Music (Audioflo)** — pick a Music track in the style drawer and a SuperCollider score follows your play speed. **Off by default**; needs SuperCollider.
- **Full Desktop Control** — click the widget to focus keyboard controls (auto-pauses when you click another window), drag the header bar anywhere on screen, use the tactile bottom mouse buttons, or close (`✕`) and reopen anytime.

## Installation

Install directly with the Omarchy CLI:

```bash
omarchy plugin add https://github.com/tonydeagle/omarchy-glass-tetris.git --enable
```

> **Note:** If the widget does not appear immediately after enabling, reload or restart the shell with `omarchy restart shell`.

### Enable Frosted Glass Blur (Recommended)

Add the Hyprland layer rule to `~/.config/hypr/looknfeel.lua` so Hyprland blurs your wallpaper behind the widget:

```lua
-- Glass Tetris desktop widget: enable Omarchy frosted glass blur behind its layer surface.
require("default.hypr.glass")()
hl.layer_rule({
  match = { namespace = "^omarchy-tetris$" },
  blur = true,
  ignore_alpha = 0.2,
})
```

Then reload Hyprland:

```bash
hyprctl reload
```

### Optional: App Launcher Entry (Reopen After Closing)

To reopen or toggle the widget from the Omarchy app launcher (`Super + Space`) after clicking `✕`:

```bash
mkdir -p ~/.local/share/applications ~/.local/share/icons
cp ~/.config/omarchy/plugins/tonydeagle.tetris/assets/glass-tetris.svg ~/.local/share/icons/glass-tetris.svg

cat <<EOF > ~/.local/share/applications/glass-tetris.desktop
[Desktop Entry]
Version=1.0
Type=Application
Name=Glass Tetris
Comment=Toggle the Glass Tetris Omarchy desktop widget
Exec=omarchy-shell tonydeagle.tetris toggle
Icon=$HOME/.local/share/icons/glass-tetris.svg
Terminal=false
Categories=Game;Utility;
Keywords=tetris;widget;desktop;glass;game;
EOF
```


## Live Music (Audioflo, optional)

Audioflo adds live background music that follows how fast you play. The game's drop interval is the music's 16th-note clock, so the tempo climbs as you level up, and key taps, falling pieces, locks and line clears push the groove.

Music is **off by default**. With it off, or without SuperCollider installed, the widget behaves exactly as before and starts no extra processes.

To turn it on:

1. Install SuperCollider (provides `sclang`): `omarchy pkg add supercollider` (or `sudo pacman -S supercollider`).
2. Open the style drawer and pick a **Music** track:
   - **Pulse** — a rate-driven bed that gets busier and louder as you speed up.
   - **Riffs** — plucked chord riffs on your moves, drops and clears.
   - **Rubber** — playful rubber-toy squeaks and slides.
   - **Glassline** — an original D-minor synthwave theme that loops cleanly and opens a higher section from level 5.

If SuperCollider is missing, the drawer shows a hint and nothing else changes. Pick **Off** to stop the music.

Under the hood, `audioflo/bridge.py` reads trigger lines from the widget and sends them over OSC to `audioflo/engine.scd`. It uses UDP ports 57140/57141 on localhost (override with `AUDIOFLO_LANG_PORT` / `AUDIOFLO_SERVER_PORT`) and logs to `~/.local/state/omarchy/audioflo.log`. Run `python3 audioflo/test_theme.py` for the score tests (needs numpy), and `python3 audioflo/render_preview.py` to render a Glassline preview to `previews/glass-theme.ogg` (needs numpy and ffmpeg).

Music by [Luke Morrison](https://github.com/lukejmorrison), built on top of tonydeagle's Glass Tetris. Thanks to [tonydeagle](https://github.com/tonydeagle) for the original widget.

## Controls

| Action | Keyboard | Mouse / Widget |
|---|---|---|
| Move Left / Right | `←` / `→` or `A` / `D` | `◀` / `▶` |
| Soft Drop | `↓` / `S` | `▼` |
| Rotate CW / CCW | `↑` / `W` / `X` · `Z` | `↻` |
| Hard Drop | `Space` | `⤓` |
| Hold Piece | `C` / `Shift` | `HOLD` or Hold box |
| Pause / Resume | `P` / `Enter` | `▶` / `❚❚` |
| New Game | `R` | `↻` (header) |
| Toggle Sound | `M` | `♪` (header) |
| Pause & Unfocus | `Esc` | Click outside widget |
| Reposition Widget | — | Drag the `TETRIS` header bar |
| Close Widget | — | `✕` (header) |

## IPC Commands

Control the widget from scripts or Hyprland keybindings:

```bash
omarchy-shell tonydeagle.tetris toggle          # Show or hide the widget
omarchy-shell tonydeagle.tetris open            # Show the widget
omarchy-shell tonydeagle.tetris close           # Hide the widget
omarchy-shell tonydeagle.tetris toggleLayer     # Switch Desktop vs. On Top
omarchy-shell tonydeagle.tetris toggleSound     # Mute / unmute sound effects
omarchy-shell tonydeagle.tetris size large      # Switch size: mini | large
omarchy-shell tonydeagle.tetris palette aurora  # aurora | omarchy | cyber | sunset | frosted
omarchy-shell tonydeagle.tetris audioProfile glassline  # Music: off | pulse | riff | rubber | glassline
omarchy-shell tonydeagle.tetris resetPosition   # Reset to default desktop position
```

State (position, high score, palette, glass opacity, size, sound, music, and visibility) is stored in `~/.local/state/omarchy/tetris-widget.json`.

## License

MIT — see [LICENSE](LICENSE).
