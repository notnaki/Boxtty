# boxtty-mac

A native SwiftUI macOS mail client — the **halo/Vesta** terminal-instrument aesthetic
(monospace type, one uniform surface, hairlines, corner-tick focus rings, slim seamless
titlebar, status footer) painted in **Caelis's** blue-tinted dark palette and brand blue.
Local, in-memory data → everything loads instantly.

## Build & run

```sh
xcodegen generate                 # regenerate Boxtty.xcodeproj from project.yml
open Boxtty.xcodeproj              # ⌘R in Xcode
# or headless:
xcodebuild -project Boxtty.xcodeproj -scheme Boxtty -configuration Debug \
  -derivedDataPath .build build
open .build/Build/Products/Debug/Boxtty.app
```

## Customize

Everything visual is a key in `~/.config/boxtty/config.toml`, watched and applied **live**
(no relaunch). Copy `config.example.toml` there and edit, or use the in-app **settings sheet**
(sidebar → settings). The single `accent` knob re-themes the entire UI — dots, titlebar glyph,
selection bar, focus ticks, status. Accepts `oklch(L C H [/ a])` or `#RRGGBB`.

## Keyboard (keyboard-first, like both source apps)

| Keys | Action | Keys | Action |
|------|--------|------|--------|
| `j` / `k` / `↓` `↑` | move cursor | `e` | archive |
| `enter` / `l` | open thread | `s` | star |
| `h` / `esc` | back to list | `u` | toggle read |
| `⌘K` | command palette | `⌫` | trash |
| `⌘N` / `c` | compose | `r` / `f` | reply / forward |
| `⌘B` | toggle sidebar | `⇧⌘D` | toggle density |
| `⌘0` | all inboxes | `⌘Z` | undo (after archive/trash) |
| `x` | select row (multi) | `esc` | clear selection / back |
| `z` | snooze (until tomorrow) | | |

## Search operators

`from:name`, `is:unread`, `is:read`, `is:starred` — combine with free text, e.g.
`from:linear is:unread deploy`.

## Layout & theme

**Two-pane**: a thread list on the left (drag the divider to resize) and a reading pane on the
right; `j`/`k` preview as you move. Sidebar collapses with `⌘B`. **Light / dark / system** theme
(`theme.mode` or the settings sheet) — the whole UI, titlebar included, follows it.

## Folders & actions

Sidebar folders (inbox / starred / snoozed / sent / drafts / trash) with live unread badges. Archive,
trash, and **snooze** are optimistic with an **undo** toast; snoozed mail leaves the inbox for the
Snoozed folder; opening a thread marks it read; compose/reply/forward land in **Sent**. **Multi-select** rows (`x` or the hover checkbox) for bulk archive/trash/star/read.
In the unified inbox each row carries a per-account colour stripe and a sender avatar. The reading
pane shows the newest message expanded with older ones **collapsed** (click to expand). Mutable state
(read/archive/trash/star/snooze + sent) **persists** to `~/.config/boxtty/threads.json` across
relaunches, and the **dock badge** shows the inbox unread count. Data is in-memory mock — instant.

## Real Gmail (non-mock)

The UI talks only to a `MailSource` (Caelis's "one rule"). Two implementations:
`MockMailSource` (default, in-memory) and `GmailSource` (real Gmail REST v1).

To connect a real account: put your Google OAuth **Desktop** client in an untracked file
`~/.config/boxtty/oauth.toml`:

```toml
client_id = "…apps.googleusercontent.com"
client_secret = "…"
```

(The OAuth client must have `http://127.0.0.1:8000` as an authorized redirect URI and the
`https://mail.google.com/` scope.) Then **⌘K → connect** (or the sidebar "add account") →
**sign in with Google**: boxtty opens your browser, runs auth-code + **PKCE** with a one-shot
loopback listener on `127.0.0.1:8000`, and stores the token in `~/.config/boxtty/tokens.json`.
No password ever touches the app. On next launch it auto-connects if a token exists; **disconnect**
from the connect sheet. Reads (`threads.list`/`get`), label edits (read/star/archive), `trash`, and
`send` all go through the Gmail API; the UI stays optimistic.

## Run

```sh
./build.sh            # → dist/Boxtty.app and dist/boxtty
open dist/Boxtty.app  # the GUI
# or, from source:
xcodegen generate && open Boxtty.xcodeproj   # ⌘R in Xcode
```

## CLI (SwiftPM)

The running app hosts a Unix-socket control server (`~/.config/boxtty/control.sock`); the `boxtty`
tool is a thin SwiftPM client (with embedded Lua):

```sh
swift run boxtty            # no args → opens the GUI (also: swift run boxtty gui)
swift run boxtty commands   # full verb list
swift run boxtty list       # current folder as a table
swift run boxtty unread     # inbox unread count
swift run boxtty archive 102        # archive / trash / star / read / snooze <id>
swift run boxtty select starred     # switch folder
swift run boxtty send --to a@b.com --subject hi --body "from the cli"
```

## Lua

`swift run boxtty run [script.lua]` (default `~/.config/boxtty/init.lua`) runs Lua 5.4 (embedded via
the `CLua` SwiftPM target) with a `boxtty` table that drives the app over the same socket:

```lua
for _, t in ipairs(boxtty.list().threads) do
  if t.from == "GitHub" then boxtty.archive(t.id) end
end
print("unread: " .. boxtty.unread())
boxtty.send{ to = "a@b.com", subject = "hi", body = "sent from lua" }
```

See `examples/init.lua`. Run `boxtty commands` for the full verb list. API (CLI verbs == Lua
`boxtty.*` functions): `list · unread · count · folders · selected · open · archive · trash · star ·
read · snooze · unsnooze · reply · forward · select · search · reload · compose · send`.

## Self-check

```sh
.build/Build/Products/Debug/Boxtty.app/Contents/MacOS/Boxtty --selfcheck   # asserts AppState logic, exits 0/1
```

## Shape

`BoxttyApp` → `RootView` (titlebar + sidebar + list/detail) over `AppState` (mock mail) and
`Config` (the live TOML). `Theme.swift` holds the Caelis palette + mono helpers + the
corner-tick focus ring. Data is `Mock.*` — wire a real `MailSource` later; the views don't care.
