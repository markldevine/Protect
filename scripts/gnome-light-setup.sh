#!/bin/bash
# GNOME Light Mode Appearance Setup
# Run after reboot for clean state

echo "Setting GNOME to full Light mode..."

# Power/suspend
gsettings get org.gnome.settings-daemon.plugins.power sleep-inactive-ac-timeout

# Core light mode
gsettings set org.gnome.desktop.interface color-scheme 'prefer-light'
gsettings set org.gnome.desktop.interface gtk-theme 'Adwaita'
gsettings set org.gnome.desktop.interface icon-theme 'Adwaita'
gsettings set org.gnome.desktop.interface cursor-theme 'Adwaita'

# Background: Solid color (your preferred dark teal)
gsettings set org.gnome.desktop.background picture-uri ''          # Clear any image
gsettings set org.gnome.desktop.background picture-uri-dark ''     # For consistency
gsettings set org.gnome.desktop.background picture-options 'none'
gsettings set org.gnome.desktop.background primary-color '#1b3127'
gsettings set org.gnome.desktop.background color-shading-type 'solid'

# Optional but recommended resets / tweaks
gsettings set org.gnome.desktop.interface font-name 'Cantarell Regular 11'
gsettings set org.gnome.desktop.interface document-font-name 'Cantarell Regular 11'
gsettings set org.gnome.desktop.interface monospace-font-name 'Monospace Regular 11'

echo "Light mode applied!"
echo "Current settings:"
gsettings get org.gnome.desktop.interface color-scheme
gsettings get org.gnome.desktop.background primary-color

# Titlebar buttons: close on right, add min/max
gsettings set org.gnome.desktop.wm.preferences button-layout ':minimize,maximize,close'

# Clipboard behavior (Xterm-style)
gsettings set org.gnome.desktop.interface gtk-enable-primary-paste true

# Terminal shortcuts (adapt if needed for your exact terminal app)
if command -v gsettings &> /dev/null; then
    # GNOME Terminal example
    gsettings set org.gnome.Terminal.Legacy.Keybindings copy '<Control>c' 2>/dev/null || true
    gsettings set org.gnome.Terminal.Legacy.Keybindings paste '<Control>v' 2>/dev/null || true
fi

echo "Clipboard and terminal behavior configured."

gsettings set org.gnome.mutter dynamic-workspaces false
gsettings set org.gnome.desktop.wm.preferences num-workspaces 4

echo "Static workspaces (4) configured."

# Clipboard: GPaste
#
# Purpose:
#   Synchronize PRIMARY selection (mouse highlight) with CLIPBOARD (Ctrl+C/Ctrl+V).
#
# Package:
#   gpaste
#   gnome-shell-extension-gpaste
#
# Settings:
#   Synchronize clipboard with primary selection = true
#   Primary selection affects history = true
#
# Enable daemon:
#   systemctl --user enable org.gnome.GPaste.service
#
#org.gnome.GPaste close-on-select true
#org.gnome.GPaste element-size uint64 60
#org.gnome.GPaste empty-history-confirmation true
#org.gnome.GPaste growing-lines false
#org.gnome.GPaste history-name 'history'
#org.gnome.GPaste images-support false
#org.gnome.GPaste launch-ui '<Ctrl><Alt>G'
#org.gnome.GPaste make-password '<Ctrl><Alt>S'
#org.gnome.GPaste max-displayed-history-size uint64 20
#org.gnome.GPaste max-history-size uint64 100
#org.gnome.GPaste max-memory-usage uint64 30
#org.gnome.GPaste max-text-item-size uint64 1048575
#org.gnome.GPaste min-text-item-size uint64 1
#org.gnome.GPaste open-centered false
#org.gnome.GPaste pop '<Ctrl><Alt>V'
#org.gnome.GPaste primary-to-history true
#org.gnome.GPaste rich-text-support true
#org.gnome.GPaste save-history true
#org.gnome.GPaste show-history '<Ctrl><Alt>H'
#org.gnome.GPaste sync-clipboard-to-primary '<Ctrl><Alt>O'
#org.gnome.GPaste sync-primary-to-clipboard '<Ctrl><Alt>P'
#org.gnome.GPaste synchronize-clipboards true
#org.gnome.GPaste track-changes true
#org.gnome.GPaste track-extension-state false
#org.gnome.GPaste trim-items false
#org.gnome.GPaste upload '<Ctrl><Alt>U'

