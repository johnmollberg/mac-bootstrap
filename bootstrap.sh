#!/usr/bin/env bash
# mac-bootstrap: bring a fresh macOS machine to John's standard setup.
# Idempotent — safe to re-run.
set -euo pipefail

REPO_URL="https://github.com/johnmollberg/mac-bootstrap"
TARBALL_URL="$REPO_URL/archive/refs/heads/main.tar.gz"

# ---------------------------------------------------------------------------
# Self-fetch: when invoked via `curl | bash` there is no co-located Brewfile,
# so download the rest of the repo into a temp dir and re-exec from there.
# ---------------------------------------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd || true)"
if [ -z "$SCRIPT_DIR" ] || [ ! -f "$SCRIPT_DIR/Brewfile" ]; then
    TMP=$(mktemp -d)
    echo "==> Fetching mac-bootstrap into $TMP"
    curl -fsSL "$TARBALL_URL" | tar -xzC "$TMP"
    exec bash "$TMP/mac-bootstrap-main/bootstrap.sh" "$@"
fi

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
log()  { printf '\n==> %s\n' "$*"; }
note() { printf '    %s\n' "$*"; }
warn() { printf '\n!!  %s\n' "$*" >&2; }

confirm() {
    local prompt="$1" default="${2:-N}" reply
    if [ "$default" = "Y" ]; then prompt="$prompt [Y/n] "; else prompt="$prompt [y/N] "; fi
    read -r -p "$prompt" reply || reply=""
    reply="${reply:-$default}"
    [[ "$reply" =~ ^[Yy]$ ]]
}

install_dotfile() {
    local src="$1" dest="$2"
    if [ -f "$dest" ] && cmp -s "$src" "$dest"; then
        note "$(basename "$dest") already up to date"
        return
    fi
    cp "$src" "$dest.mac-bootstrap-tmp"
    mv "$dest.mac-bootstrap-tmp" "$dest"
    note "installed $dest"
}

# ---------------------------------------------------------------------------
# Phase 1: Preflight
# ---------------------------------------------------------------------------
phase_preflight() {
    log "Preflight"
    [ "$(uname -s)" = "Darwin" ] || { warn "macOS only"; exit 1; }
    [ "$(uname -m)" = "arm64" ]  || { warn "Apple Silicon only"; exit 1; }
    [ -w /Applications ]         || { warn "/Applications not writable"; exit 1; }
    note "macOS $(sw_vers -productVersion) on $(uname -m)"
}

# ---------------------------------------------------------------------------
# Phase 2: Xcode Command Line Tools
# ---------------------------------------------------------------------------
phase_xcode_clt() {
    log "Xcode Command Line Tools"
    if xcode-select -p >/dev/null 2>&1; then
        note "already installed: $(xcode-select -p)"
        return
    fi
    xcode-select --install 2>/dev/null || true
    note "GUI installer launched — waiting for it to finish"
    until xcode-select -p >/dev/null 2>&1; do sleep 5; done
}

# ---------------------------------------------------------------------------
# Phase 3: Homebrew
# ---------------------------------------------------------------------------
phase_homebrew() {
    log "Homebrew"
    if [ -x /opt/homebrew/bin/brew ]; then
        note "already installed"
    else
        NONINTERACTIVE=1 /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
    fi
    eval "$(/opt/homebrew/bin/brew shellenv)"
}

# ---------------------------------------------------------------------------
# Phase 4: brew bundle
# ---------------------------------------------------------------------------
phase_bundle() {
    log "brew bundle"
    brew bundle --file="$SCRIPT_DIR/Brewfile"
}

# ---------------------------------------------------------------------------
# Phase 5: Default browser — Arc registers as "browser", not "arc"
# ---------------------------------------------------------------------------
phase_default_browser() {
    log "Default browser → Arc"
    if [ ! -d "/Applications/Arc.app" ]; then
        warn "Arc.app missing — skipping"
        return
    fi
    # defaultbrowser prints a prompt and reads a single keypress on stdin; pipe "y\n"
    printf 'y\n' | defaultbrowser browser >/dev/null 2>&1 || \
        defaultbrowser browser >/dev/null 2>&1 || true
    note "default browser set"
}

# ---------------------------------------------------------------------------
# Phase 6: oh-my-zsh + dotfiles
# ---------------------------------------------------------------------------
phase_shell() {
    log "Shell config (oh-my-zsh + dotfiles)"
    if [ ! -d "$HOME/.oh-my-zsh" ]; then
        RUNZSH=no CHSH=no KEEP_ZSHRC=yes \
            sh -c "$(curl -fsSL https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh)" || true
    else
        note "oh-my-zsh already installed"
    fi

    # oh-my-zsh installs its own .zshrc template. Append our custom block
    # only if neither the sentinel nor the mise-activate line is already there
    # (the latter handles machines that were set up before the sentinel existed).
    local marker="# >>> mac-bootstrap custom block >>>"
    # shellcheck disable=SC2016  # literal-string match, intentional single-quotes
    local mise_line='eval "$(mise activate zsh)"'
    if [ -f "$HOME/.zshrc" ] && \
       ! grep -qF "$marker" "$HOME/.zshrc" && \
       ! grep -qF "$mise_line" "$HOME/.zshrc"; then
        printf '\n' >> "$HOME/.zshrc"
        cat "$SCRIPT_DIR/dotfiles/zshrc.append" >> "$HOME/.zshrc"
        note "appended custom block to ~/.zshrc"
    else
        note "$HOME/.zshrc custom block already present (or file missing)"
    fi

    install_dotfile "$SCRIPT_DIR/dotfiles/zprofile" "$HOME/.zprofile"
    install_dotfile "$SCRIPT_DIR/dotfiles/aliases" "$HOME/.aliases"
}

# ---------------------------------------------------------------------------
# Phase 7: mise toolchains
# ---------------------------------------------------------------------------
phase_mise() {
    log "mise toolchains"
    eval "$(/opt/homebrew/bin/mise activate bash)" || true
    /opt/homebrew/bin/mise use --global node@lts python@3.13
    note "enabling corepack (Yarn Berry shim)"
    /opt/homebrew/bin/mise exec -- corepack enable 2>/dev/null || true
}

# ---------------------------------------------------------------------------
# Phase 8: Rust via rustup
# ---------------------------------------------------------------------------
phase_rust() {
    log "Rust (rustup)"
    if [ -x "$HOME/.cargo/bin/rustc" ]; then
        note "already installed: $("$HOME"/.cargo/bin/rustc --version)"
        return
    fi
    curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --no-modify-path
}

# ---------------------------------------------------------------------------
# Phase 9: Git + GitHub CLI (interactive)
# ---------------------------------------------------------------------------
phase_git_github() {
    log "Git + GitHub"
    if ! confirm "Configure git identity and GitHub auth now?" Y; then
        note "skipped — re-run later or configure manually"
        return
    fi

    local name email cur_name cur_email
    cur_name=$(git config --global --get user.name  2>/dev/null || true)
    cur_email=$(git config --global --get user.email 2>/dev/null || true)
    read -r -p "Git user.name [${cur_name:-}]: "  name
    read -r -p "Git user.email [${cur_email:-}]: " email
    name="${name:-$cur_name}"
    email="${email:-$cur_email}"
    if [ -z "$name" ] || [ -z "$email" ]; then
        warn "name or email empty — skipping git config"
    else
        git config --global user.name  "$name"
        git config --global user.email "$email"
        git config --global init.defaultBranch main
        note "set user.name=$name user.email=$email"
    fi

    if [ ! -f "$HOME/.ssh/id_ed25519" ]; then
        mkdir -p "$HOME/.ssh" && chmod 700 "$HOME/.ssh"
        ssh-keygen -t ed25519 -N "" -f "$HOME/.ssh/id_ed25519" -C "${email:-$(whoami)@$(hostname)}"
    else
        note "$HOME/.ssh/id_ed25519 already exists"
    fi
    ssh-add --apple-use-keychain "$HOME/.ssh/id_ed25519" 2>/dev/null || true

    if gh auth status >/dev/null 2>&1; then
        note "gh already authenticated"
    else
        gh auth login --git-protocol ssh --hostname github.com
    fi
    gh auth refresh -h github.com -s admin:ssh_signing_key || true
}

# ---------------------------------------------------------------------------
# Phase 10: macOS defaults (no sudo)
# ---------------------------------------------------------------------------
phase_macos_defaults() {
    log "macOS defaults"
    defaults write com.apple.dock                autohide                -bool true
    defaults write NSGlobalDomain                com.apple.swipescrolldirection -bool false
    defaults write com.apple.controlcenter       BatteryShowPercentage   -bool true
    defaults -currentHost write com.apple.controlcenter BatteryShowPercentage -bool true
    killall Dock           2>/dev/null || true
    killall ControlCenter  2>/dev/null || true
    note "dock autohide, natural-scroll off, battery % on"
}

# ---------------------------------------------------------------------------
# Phase 11: Power management (sudo)
# ---------------------------------------------------------------------------
phase_pmset() {
    log "Power management (pmset — needs sudo)"
    sudo pmset -b displaysleep 30
    sudo pmset -c displaysleep 0
    note "battery: 30min, AC: never"
}

# ---------------------------------------------------------------------------
# Phase 12: Dock — remove default apps, then pin chosen apps
# ---------------------------------------------------------------------------
# cfprefsd mediates ~/Library/Preferences/com.apple.dock.plist, so direct
# PlistBuddy edits to that file are unreliable. Round-trip via
# `defaults export` → edit → `defaults import` is the working path.
phase_dock() {
    log "Dock cleanup + pinning"

    local plist=/tmp/dock.plist
    defaults export com.apple.dock "$plist"

    local remove_labels=(
        "Safari" "Messages" "Mail" "Maps" "Photos" "FaceTime" "Phone"
        "Calendar" "Contacts" "Reminders" "Notes" "TV" "Music"
        "Keynote" "Numbers" "Pages" "iPhone Mirroring" "Games"
    )

    local i=0 label matched target
    while :; do
        label=$(/usr/libexec/PlistBuddy -c "Print persistent-apps:${i}:tile-data:file-label" "$plist" 2>/dev/null) || break
        [ -z "$label" ] && break
        matched=0
        for target in "${remove_labels[@]}"; do
            if [ "$label" = "$target" ]; then
                /usr/libexec/PlistBuddy -c "Delete persistent-apps:${i}" "$plist"
                matched=1
                break
            fi
        done
        # Don't increment i when a deletion happens — items shift up into the slot.
        [ $matched -eq 0 ] && i=$((i+1))
    done

    defaults import com.apple.dock "$plist"

    # Pin our apps. New entries land at the end of persistent-apps. Skip ones
    # already pinned and ones whose .app doesn't exist.
    local pin_apps=(
        "Mailbird"
        "GCal for Google Calendar"
        "Ghostty"
        "1Password"
        "Figma"
        "Arc"
        "Spotify"
        "Claude"
    )

    defaults export com.apple.dock "$plist"
    local existing
    existing=$(/usr/libexec/PlistBuddy -c "Print persistent-apps" "$plist" 2>/dev/null || true)

    local app encoded app_path
    for app in "${pin_apps[@]}"; do
        app_path="/Applications/${app}.app"
        if [ ! -d "$app_path" ]; then
            warn "skip pin: $app_path not installed"
            continue
        fi
        encoded=$(printf '%s' "$app" | sed 's/ /%20/g')
        # `-a` because PlistBuddy output contains binary `book` blobs that
        # otherwise make grep treat the input as binary and suppress matches.
        if printf '%s' "$existing" | grep -aqF "file:///Applications/${encoded}.app/"; then
            note "already pinned: $app"
            continue
        fi
        defaults write com.apple.dock persistent-apps -array-add \
            "<dict><key>tile-data</key><dict><key>file-data</key><dict><key>_CFURLString</key><string>file:///Applications/${encoded}.app/</string><key>_CFURLStringType</key><integer>15</integer></dict></dict><key>tile-type</key><string>file-tile</string></dict>"
        note "pinned: $app"
    done

    killall Dock 2>/dev/null || true
}

# ---------------------------------------------------------------------------
# Phase 13: Login items — legacy AppleScript path (Rectangle)
# ---------------------------------------------------------------------------
phase_login_items() {
    log "Login items"
    if [ ! -d "/Applications/Rectangle.app" ]; then
        warn "Rectangle.app missing — skipping login item"
        return
    fi
    local existing
    existing=$(osascript -e 'tell application "System Events" to get the name of every login item' 2>/dev/null || true)
    if printf '%s' "$existing" | grep -qw "Rectangle"; then
        note "Rectangle already in login items"
        return
    fi
    osascript -e 'tell application "System Events" to make login item at end with properties {path:"/Applications/Rectangle.app", hidden:false}' >/dev/null
    note "added Rectangle to login items"
}

# ---------------------------------------------------------------------------
# Phase 14: Manual followup checklist
# ---------------------------------------------------------------------------
phase_followup() {
    log "Manual followup (script can't do these)"
    cat <<'EOF'
    1.  Open System Settings → Privacy & Security → Accessibility and enable
        Rectangle. (TCC permissions can't be scripted.)

    2.  If you want commit signing on, add to ~/.gitconfig:
            [gpg]
                format = ssh
            [user]
                signingkey = ~/.ssh/id_ed25519.pub
            [commit]
                gpgsign = true

    3.  Disable Spotify autostart:
            - Quit Spotify completely.
            - Edit ~/Library/Application Support/Spotify/prefs and add:
                  app.autostart-mode="off"
            - Launch Spotify once so it picks up the pref and unregisters
              its SMAppService helper. Verify with:
                  sfltool dumpbtm | grep -A6 StartUpHelper

    4.  Install "GCal for Google Calendar" from the App Store if you want
        the Dock pin to resolve. (Mac App Store apps can't be installed
        via Homebrew without `mas`.)

    5.  Sign into apps: 1Password, Arc, Mailbird, Claude desktop, Spotify,
        Figma. These all require GUI consent / account login.

    6.  Verify shell config by opening a new terminal — should see mise
        activated and aliases (claude-yolo, projects, gwa, gwr) available.
EOF
}

# ---------------------------------------------------------------------------
# Run all phases.
# ---------------------------------------------------------------------------
phase_preflight
phase_xcode_clt
phase_homebrew
phase_bundle
phase_default_browser
phase_shell
phase_mise
phase_rust
phase_git_github
phase_macos_defaults
phase_pmset
phase_dock
phase_login_items
phase_followup

log "Done."
