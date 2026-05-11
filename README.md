# mac-bootstrap

Bring a fresh macOS machine (Apple Silicon) up to my standard setup.

## One-liner

```sh
curl -fsSL https://raw.githubusercontent.com/johnmollberg/mac-bootstrap/main/bootstrap.sh | bash
```

The script downloads itself plus the `Brewfile` and `dotfiles/` into a temp dir, then runs from there. Re-running is safe — every phase is idempotent.

## What it does

1. Preflight checks (macOS, Apple Silicon, `/Applications` writable).
2. Installs Xcode Command Line Tools.
3. Installs Homebrew.
4. `brew bundle` against the `Brewfile`:
   - **Casks:** 1Password, Arc, Claude, Claude Code, Docker Desktop, Figma, Ghostty, iTerm2, Mailbird, Rectangle, Spotify, Sublime Text, Visual Studio Code.
   - **Formulae:** awscli, defaultbrowser, gh, mise.
5. Sets Arc as the default browser. (Arc registers as `browser`, not `arc`.)
6. Installs oh-my-zsh, appends a sentinel-guarded custom block to `~/.zshrc`, and writes `~/.zprofile` and `~/.aliases`.
7. Installs Node LTS + Python 3.13 via `mise`; enables `corepack` (Yarn Berry shim).
8. Installs Rust via `rustup`.
9. **Interactive:** prompts for git name/email and runs `gh auth login` (SSH protocol). Generates `~/.ssh/id_ed25519` if missing. Refreshes the gh token to include `admin:ssh_signing_key`.
10. macOS defaults: Dock autohide, natural-scroll off, battery percentage in menu bar.
11. `sudo pmset`: battery display sleep 30min, AC never.
12. Dock cleanup: removes 18 default Apple apps; pins Mailbird, GCal for Google Calendar, Ghostty, 1Password, Figma, Arc, Spotify, Claude.
13. Adds Rectangle as a legacy login item (via AppleScript).
14. Prints a manual-followup checklist.

## What it can't do

Printed at the end of the run. Includes:

- TCC permissions (Rectangle needs Accessibility).
- Spotify autostart disable (requires Spotify-mediated SMAppService unregister).
- Installing App Store apps (e.g. "GCal for Google Calendar"; install via `mas` or App Store GUI).
- Signing into 1Password, Arc, Mailbird, Claude desktop, Spotify, Figma.
- Setting up SSH commit signing in `~/.gitconfig` (snippet provided in the followup).

## Layout

```
mac-bootstrap/
├── README.md
├── bootstrap.sh       # entry point — orchestrates all phases
├── Brewfile           # declarative brew bundle
└── dotfiles/
    ├── zshrc.append   # appended to oh-my-zsh's .zshrc (sentinel-guarded)
    ├── zprofile       # brew shellenv eval for login shells
    └── aliases        # claude-yolo, projects, gwa, gwr
```

## Source notes

Derived from `~/computer-setup-log/setup-summary.md` on the original machine, which captured the manual setup done on 2026-05-08. Gotchas worth re-reading:

- Arc's LaunchServices name is `browser`.
- `cfprefsd` mediates `com.apple.dock.plist` — direct PlistBuddy edits don't stick; round-trip via `defaults export` / `defaults import` instead.
- Pinning apps to the Dock requires URL-encoded spaces in `_CFURLString`.
- `SMAppService` login items (Spotify's `StartUpHelper`, 1Password's) can't be flipped from CLI — only the owning app's preference toggle can call `SMAppService.unregister()`.
