#!/usr/bin/env bash

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

print_info() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

print_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1"
}

print_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

print_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# Check if running from dotfiles directory
DOTFILES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
print_info "Dotfiles directory: $DOTFILES_DIR"

if [[ ! -f "$DOTFILES_DIR/.zshenv" ]]; then
    print_error "This script must be run from the dotfiles directory!"
    exit 1
fi

# Check if running Arch Linux
if [[ ! -f /etc/arch-release ]]; then
    print_error "This script is designed for Arch Linux!"
    exit 1
fi

print_info "Starting dotfiles installation..."

# ============================================================================
# 1. INSTALL BASE PACKAGES
# ============================================================================

print_info "Installing base packages with pacman..."

PACMAN_PACKAGES=(
    # Build tools (needed for makepkg / AUR)
    base-devel

    # Hyprland ecosystem
    hyprland
    hyprpaper
    hypridle
    hyprlock
    xdg-desktop-portal-hyprland

    # Desktop UI
    waybar
    wofi

    # Applications
    kitty
    dolphin
    firefox

    # System utilities
    wireplumber
    pipewire
    pipewire-audio
    pipewire-pulse
    brightnessctl
    playerctl
    polkit-gnome
    networkmanager
    bluez
    bluez-utils
    wl-clipboard

    # Screenshot tools
    slurp
    grim
    hyprshot

    # System monitor & utilities
    btop
    less
    libnotify
    eza
    fastfetch

    # Notification center
    swaync
    nwg-dock-hyprland

    # Applications
    obsidian

    # Shell & terminal tools
    zsh
    git
    curl
    jq

    # NVIDIA
    nvidia-utils

    # Fonts
    ttf-font-awesome
    ttf-jetbrains-mono-nerd
    noto-fonts-emoji
    ttf-dejavu
)

if ! sudo pacman -S --needed --noconfirm "${PACMAN_PACKAGES[@]}"; then
    print_error "Some pacman packages failed to install. Check output above."
    exit 1
fi
print_success "Base packages installed"

# ============================================================================
# 2. INSTALL AUR HELPER (if not already installed)
# ============================================================================

if ! command -v yay &> /dev/null && ! command -v paru &> /dev/null; then
    print_info "No AUR helper found. Installing yay..."

    TMP_DIR=$(mktemp -d)
    git clone https://aur.archlinux.org/yay.git "$TMP_DIR/yay"
    (cd "$TMP_DIR/yay" && makepkg -si --noconfirm)
    rm -rf "$TMP_DIR"

    print_success "yay installed"
else
    print_success "AUR helper already installed"
fi

# Detect which AUR helper to use
if command -v yay &> /dev/null; then
    AUR_HELPER="yay"
elif command -v paru &> /dev/null; then
    AUR_HELPER="paru"
fi

print_info "Using AUR helper: $AUR_HELPER"

# ============================================================================
# 3. INSTALL AUR PACKAGES
# ============================================================================

print_info "Installing AUR packages..."

AUR_PACKAGES=(
    bluetuith
    wlogout
    pokego
    spotify-player
)

for pkg in "${AUR_PACKAGES[@]}"; do
    if ! $AUR_HELPER -S --needed --noconfirm "$pkg"; then
        print_warning "Failed to install AUR package: $pkg (continuing...)"
    fi
done
print_success "AUR packages installed"

# ============================================================================
# 4. INSTALL OH-MY-ZSH AND PLUGINS
# ============================================================================

if [[ ! -d "$HOME/.oh-my-zsh" ]]; then
    print_info "Installing oh-my-zsh..."
    sh -c "$(curl -fsSL https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh)" "" --unattended
    print_success "oh-my-zsh installed"
else
    print_success "oh-my-zsh already installed"
fi

# Install zsh plugins
ZSH_CUSTOM="${ZSH_CUSTOM:-$HOME/.oh-my-zsh/custom}"

print_info "Installing zsh plugins..."

if [[ ! -d "$ZSH_CUSTOM/plugins/zsh-autosuggestions" ]]; then
    git clone https://github.com/zsh-users/zsh-autosuggestions "$ZSH_CUSTOM/plugins/zsh-autosuggestions"
fi

if [[ ! -d "$ZSH_CUSTOM/plugins/zsh-syntax-highlighting" ]]; then
    git clone https://github.com/zsh-users/zsh-syntax-highlighting "$ZSH_CUSTOM/plugins/zsh-syntax-highlighting"
fi

if [[ ! -d "$ZSH_CUSTOM/plugins/zsh-256color" ]]; then
    git clone https://github.com/chrissicool/zsh-256color "$ZSH_CUSTOM/plugins/zsh-256color"
fi

print_success "zsh plugins installed"

# Install Powerlevel10k theme
if [[ ! -d "$ZSH_CUSTOM/themes/powerlevel10k" ]]; then
    print_info "Installing Powerlevel10k theme..."
    git clone --depth=1 https://github.com/romkatv/powerlevel10k.git "$ZSH_CUSTOM/themes/powerlevel10k"
    print_success "Powerlevel10k theme installed"
else
    print_success "Powerlevel10k theme already installed"
fi

# ============================================================================
# 5. CREATE SYMLINKS FOR DOTFILES
# ============================================================================

print_info "Creating symlinks for dotfiles..."

mkdir -p "$HOME/.config"

# Symlink config directories
CONFIG_DIRS=(
    "hypr"
    "waybar"
    "wofi"
    "wlogout"
    "kitty"
    "assets"
    "spotify-player"
    "xdg-desktop-portal"
    "swaync"
    "nwg-dock-hyprland"
)

for dir in "${CONFIG_DIRS[@]}"; do
    if [[ -L "$HOME/.config/$dir" ]]; then
        print_warning "$HOME/.config/$dir is already a symlink, skipping..."
    elif [[ -d "$HOME/.config/$dir" ]]; then
        print_warning "$HOME/.config/$dir exists. Backing up to $HOME/.config/$dir.backup"
        mv "$HOME/.config/$dir" "$HOME/.config/$dir.backup"
        ln -sfn "$DOTFILES_DIR/.config/$dir" "$HOME/.config/$dir"
        print_success "Backed up and symlinked $dir"
    else
        ln -sfn "$DOTFILES_DIR/.config/$dir" "$HOME/.config/$dir"
        print_success "Symlinked $dir"
    fi
done

# Symlink .zshenv
if [[ -f "$HOME/.zshenv" ]] && [[ ! -L "$HOME/.zshenv" ]]; then
    print_warning "$HOME/.zshenv exists. Backing up to $HOME/.zshenv.backup"
    mv "$HOME/.zshenv" "$HOME/.zshenv.backup"
fi
ln -sf "$DOTFILES_DIR/.zshenv" "$HOME/.zshenv"
print_success "Symlinked .zshenv"

# Symlink .p10k.zsh
if [[ -f "$HOME/.p10k.zsh" ]] && [[ ! -L "$HOME/.p10k.zsh" ]]; then
    print_warning "$HOME/.p10k.zsh exists. Backing up to $HOME/.p10k.zsh.backup"
    mv "$HOME/.p10k.zsh" "$HOME/.p10k.zsh.backup"
fi
ln -sf "$DOTFILES_DIR/.p10k.zsh" "$HOME/.p10k.zsh"
print_success "Symlinked .p10k.zsh"

# ============================================================================
# 6. MONITOR SETUP
# ============================================================================

print_info "Configuring monitors..."
echo ""

# Detect connected monitors
if command -v hyprctl &> /dev/null && hyprctl monitors -j &> /dev/null; then
    DETECTED=$(hyprctl monitors -j 2>/dev/null | jq -r '.[].name' 2>/dev/null)
    if [[ -n "$DETECTED" ]]; then
        echo "  Detected monitors:"
        echo "$DETECTED" | while read -r mon; do echo "    - $mon"; done
        echo ""
    fi
fi

HYPR_CONF="$DOTFILES_DIR/.config/hypr/hyprland.lua"
HYPRPAPER_CONF="$DOTFILES_DIR/.config/hypr/hyprpaper.conf"
HYPRIDLE_CONF="$DOTFILES_DIR/.config/hypr/hypridle.conf"

echo "  How many monitors do you have?"
read -rp "  > " NUM_MONITORS
NUM_MONITORS=${NUM_MONITORS:-1}

MONITOR_NAMES=()
MONITOR_LINES=""
PRELOAD_LINES=""
WALLPAPER_LINES=""
DEFAULT_WALLPAPER="$HOME/.config/assets/img/wallpaper/earth.jpg"

for i in $(seq 1 "$NUM_MONITORS"); do
    echo ""
    echo "  --- Monitor $i ---"
    read -rp "  Name (e.g. DP-1, HDMI-A-1, eDP-1): " MON_NAME
    read -rp "  Resolution (e.g. 2560x1440@144) [1920x1080@60]: " MON_RES
    MON_RES=${MON_RES:-1920x1080@60}

    if [[ $i -eq 1 ]]; then
        MON_POS="0x0"
    else
        read -rp "  Position (e.g. 1920x0) [auto]: " MON_POS
        MON_POS=${MON_POS:-auto}
    fi

    read -rp "  Scale [1]: " MON_SCALE
    MON_SCALE=${MON_SCALE:-1}

    read -rp "  Transform (0=normal, 1=90°, 2=180°, 3=270°) [0]: " MON_TRANSFORM
    MON_TRANSFORM=${MON_TRANSFORM:-0}

    MONITOR_NAMES+=("$MON_NAME")

    if [[ "$MON_TRANSFORM" != "0" ]]; then
        MONITOR_LINES+="hl.monitor({ output = \"$MON_NAME\", mode = \"$MON_RES\", position = \"$MON_POS\", scale = $MON_SCALE, transform = $MON_TRANSFORM })"$'\n'
    else
        MONITOR_LINES+="hl.monitor({ output = \"$MON_NAME\", mode = \"$MON_RES\", position = \"$MON_POS\", scale = $MON_SCALE })"$'\n'
    fi

    read -rp "  Wallpaper path [$DEFAULT_WALLPAPER]: " MON_WALL
    MON_WALL=${MON_WALL:-$DEFAULT_WALLPAPER}

    PRELOAD_LINES+="preload = $MON_WALL"$'\n'
    WALLPAPER_LINES+="wallpaper {"$'\n'"    monitor = $MON_NAME"$'\n'"    path = $MON_WALL"$'\n'"}"$'\n'$'\n'
done

# Write monitor lines into hyprland.lua between markers
{
    # Print everything up to and including -- MONITORS BEGIN
    sed -n '1,/^-- MONITORS BEGIN$/p' "$HYPR_CONF"
    # Print the new monitor lines
    printf '%s' "$MONITOR_LINES"
    # Print everything from -- MONITORS END onward
    sed -n '/^-- MONITORS END$/,$p' "$HYPR_CONF"
} > "$HYPR_CONF.tmp" && mv "$HYPR_CONF.tmp" "$HYPR_CONF"

# Write hyprpaper.conf
printf '%s\n%s\nsplash = false\n' "$PRELOAD_LINES" "$WALLPAPER_LINES" > "$HYPRPAPER_CONF"

# Update hyprlock to use the first monitor for all widgets
HYPRLOCK_CONF="$DOTFILES_DIR/.config/hypr/hyprlock.conf"
PRIMARY_MONITOR="${MONITOR_NAMES[0]}"
sed -i -E "s/^([[:space:]]*)monitor = .+$/\1monitor = $PRIMARY_MONITOR/" "$HYPRLOCK_CONF"

print_success "Monitor configuration written (primary: $PRIMARY_MONITOR)"

# ============================================================================
# 7. ADDITIONAL SETUP
# ============================================================================

print_info "Performing additional setup..."

# Install split-monitor-workspaces (Lua module, required by hyprland.lua)
SMW_DIR="$DOTFILES_DIR/.config/hypr/plugins/split-monitor-workspaces"
HYPR_MINOR=$(pacman -Q hyprland 2>/dev/null | grep -oP ' \K[0-9]+\.[0-9]+')
SMW_BRANCH="release/${HYPR_MINOR}.x"
if [[ ! -d "$SMW_DIR" ]]; then
    print_info "Installing split-monitor-workspaces ($SMW_BRANCH)..."
    git clone -b "$SMW_BRANCH" https://github.com/zjeffer/split-monitor-workspaces "$SMW_DIR" \
        || git clone https://github.com/zjeffer/split-monitor-workspaces "$SMW_DIR"
else
    print_info "Updating split-monitor-workspaces ($SMW_BRANCH)..."
    git -C "$SMW_DIR" fetch -q origin && \
        { git -C "$SMW_DIR" checkout -q "$SMW_BRANCH" 2>/dev/null || true; git -C "$SMW_DIR" pull -q --ff-only; }
fi
print_success "split-monitor-workspaces ready"

# Make scripts executable
chmod +x "$DOTFILES_DIR/.config/hypr/scripts/"*.sh
chmod +x "$DOTFILES_DIR/.config/waybar/scripts/"*.sh
print_success "Made scripts executable"

# Generate theme files (waybar config, kitty theme, wlogout icons, etc.)
# Only run if Hyprland is available (load_theme.sh uses hyprctl for workspace config)
print_info "Generating theme files..."
if command -v hyprctl &> /dev/null && hyprctl monitors -j &> /dev/null; then
    bash "$DOTFILES_DIR/.config/hypr/scripts/load_theme.sh" galactic
    print_success "Theme files generated"
else
    print_warning "Hyprland is not running — theme files will be generated on first login"
fi

# Enable NetworkManager and Bluetooth services
print_info "Enabling system services..."
sudo systemctl enable --now NetworkManager
sudo systemctl enable --now bluetooth
print_success "System services enabled"

# Set zsh as default shell
if [[ "$SHELL" != "$(command -v zsh)" ]]; then
    print_info "Setting zsh as default shell..."
    chsh -s "$(command -v zsh)"
    print_success "Default shell set to zsh (will take effect on next login)"
else
    print_success "zsh is already the default shell"
fi

# ============================================================================
# FINAL NOTES
# ============================================================================

echo ""
print_success "Installation complete!"
echo ""
print_info "Next steps:"
echo "  1. Add wallpapers to ~/.config/assets/img/wallpaper/"
echo "     - Expected: earth.jpg, saturn.jpg, mars.jpg"
echo "     - Or update .config/hypr/hyprpaper.conf with your wallpaper paths"
echo "  2. Log out and log back in (or reboot) to start using Hyprland"
echo "  3. Update your monitor configuration in .config/hypr/hyprland.lua if needed"
echo "  4. Customize theme colors in .config/hypr/themes/themes.toml (preview: .config/hypr/scripts/palette.py --preview)"
echo "  5. Cycle themes with Super+Alt+T (forward) or Super+Shift+T (backward)"
echo ""
print_info "After a Hyprland minor update, check out the matching split-monitor-workspaces release branch (re-run install.sh)"
echo ""
