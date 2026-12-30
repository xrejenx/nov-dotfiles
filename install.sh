#!/usr/bin/env bash
#
# install.sh — full first-time install of novae (Arch Linux or Fedora): the
# shell, built from a checkout of novae-dots/shell, and these dotfiles around it
#
# Usage:
#   ./install.sh                        # install dependencies, then build and install;
#                                       # the window when one can open, this terminal otherwise
#   ./install.sh --install-deps false   # skip dependencies (already installed)
#   ./install.sh --repo-only            # pass through: skip AUR packages / Fedora source builds
#   ./install.sh --yes                  # ask nothing, here in the terminal: every choice as it
#                                       # starts out, and yes to every question (for scripting/CI)
#   ./install.sh --no-ping              # don't count this install anonymously
#   ./install.sh --gui                  # do all of this from a window (or say why it cannot)
#   ./install.sh --terminal             # stay here, even where a window would open
#   ./install.sh --modules 'plugin;shell'  # build only these (default: extras;plugin;shell)
#   ./install.sh --with login-screen    # also install an add-on (repeatable, or comma separated)
#   ./install.sh --with keybinds        # these dotfiles: Hyprland config, keybinds and app themes
#   ./install.sh --with wormhole        # AstraSuite's Material 3 desktop portals, built into ~/.local
#   ./install.sh --with all             # every add-on
#   ./install.sh --without login-screen # drop one again
#   ./install.sh --list-addons          # what the add-ons are, one per line
#   ./install.sh --apps foot,firefox    # also install these apps ('all', or '' for none)
#   ./install.sh --list-apps            # what the apps are, one per line
#   ./install.sh --app-picks browser:firefox,terminal:foot
#                                       # the app to answer each key's kind, one pick a category:
#                                       # an app or an installed alternate (a browser already there),
#                                       # or portals:gtk / portals:wormhole for the desktop portals
#   ./install.sh --shell-dir DIR        # where the shell checkout is (default ~/novae)
#   ./install.sh --components zen,obsidian  # optional dotfiles components ('all', or '' for none)
#   ./install.sh --features ocr,fonts   # only these optional dependency groups ('all' for every one)
#   ./install.sh --features ''          # required dependencies only
#   ./install.sh --list-features        # what the groups are, one per line
#   ./install.sh --list-choices         # everything the installer asks, as the window reads it
#
# The shell installs into its own prefix. Add-ons are the things that write
# somewhere else - another package's theme directory, /etc, your home - so they are
# off until picked, apart from the dotfiles on an account that has no Hyprland config yet.
#
# The window and the terminal ask the same things: both are drawn from choice_rows below, and
# the window hands its answers back as the flags above. A new question goes in there.
#
# Run it from a checkout of this repo. The shell is cloned into --shell-dir, or
# updated there when it is a clean checkout already, and built from there.

set -euo pipefail

SHELL_URL="https://github.com/novae-dots/shell.git"
DOTS_URL="https://github.com/novae-dots/dotfiles.git"
PLUGINS_URL="https://github.com/novae-dots/plugins.git"
# the shell looks for its checkout here when nothing else says where it is
SHELL_DIR="${CAELESTIA_SHELL_DIR:-$HOME/novae}"
PLUGINS_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/novae/plugins"
# installs from before the project was renamed from cykler-caelestia keep the folders they have
if [[ -z ${CAELESTIA_SHELL_DIR:-} && ! -e $SHELL_DIR && -f $HOME/cykler-caelestia/scripts/shell-update.sh ]]; then
    SHELL_DIR="$HOME/cykler-caelestia"
fi
OLD_PLUGINS_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/cykler-caelestia/plugins"
if [[ ! -d $PLUGINS_DIR/.git && -d $OLD_PLUGINS_DIR/.git ]]; then
    PLUGINS_DIR="$OLD_PLUGINS_DIR"
fi
# --list-* need the shell's helpers, so they run once every flag (--shell-dir too) is read
LIST=""
# optional components of manifest.toml for caelestia install; unset asks, when it can
COMPONENTS=""
COMPONENTS_SET=false
# whether the install-count question has been answered, so it is asked up front with the
# rest and the install can then run to the end on its own
PING_ASKED=false
# whether someone has seen the choices and said to go ahead, here or with the window's Install
# button, so nothing after that has to ask again
CONSENTED=false

INSTALL_DEPS=true
REPO_ONLY=false
# unset leaves install-deps.sh to its own default, which is every group
FEATURES_SET=false
FEATURES=""
ASSUME_YES=false
# one anonymous ping per machine, to count installs; --no-ping turns it off
PING=true
MODULES=""

# --- Add-ons ---
# One entry per optional piece. Keep the functions below in step: --list-addons
# prints from them and the installer window builds its switches from that, so a
# new add-on needs no second list anywhere. Not the same thing as the "extras"
# build module, which is part of the shell itself.
ADDONS=(login-screen keybinds wormhole)

# the theme sddm shows now, or nothing: the last file to set one wins
sddm_theme() {
    local f line theme=""
    for f in /etc/sddm.conf /etc/sddm.conf.d/*.conf; do
        [[ -f $f ]] || continue
        line=$(sed -n '/^\[Theme\]/,/^\[/s/^[[:space:]]*Current=//p' "$f" | tail -n1)
        [[ -n $line ]] && theme=$line
    done
    printf '%s' "$theme"
}

# Whether Wormhole is there, the way wormhole-portal.sh sees it, without needing its
# script: the binary (its install puts one in ~/.local/bin, which need not be on the
# PATH this install runs with), and the portal file it registers with xdg-desktop-portal
wormhole_installed() {
    local d
    [[ -x $HOME/.local/bin/wormhole ]] || command -v wormhole >/dev/null || return 1
    for d in "$HOME/.local/share" "${XDG_DATA_HOME:-$HOME/.local/share}" /usr/local/share /usr/share; do
        [[ -f $d/xdg-desktop-portal/portals/wormhole.portal ]] && return 0
    done
    return 1
}

# Whether the desktop portals answer with Wormhole today, by the same line its
# script greps for
wormhole_configured() {
    local f="${XDG_CONFIG_HOME:-$HOME/.config}/xdg-desktop-portal/portals.conf"
    [[ -f $f ]] && grep -Eq '^[[:space:]]*[^#;]*wormhole' "$f"
}

# -- addon_installed <name>; whether what an add-on puts there is already there,
# so it shows as a choice with a mark on it, not as something settled
addon_installed() {
    case "$1" in
        login-screen)
            case $(sddm_theme) in
                novae | cykler-caelestia) return 0 ;;
            esac
            return 1
            ;;
        keybinds)
            # the lua config these dotfiles bring; stock Hyprland has no such file
            [[ -f ${XDG_CONFIG_HOME:-$HOME/.config}/hypr/variables.lua ]] && return 0
            return 1
            ;;
        wormhole)
            wormhole_installed && return 0
            return 1
            ;;
    esac
    return 1
}

addon_label() {
    case "$1" in
        login-screen) echo "SDDM login screen" ;;
        keybinds) echo "Dotfiles and keybinds" ;;
        wormhole) echo "Desktop portals (Wormhole)" ;;
        *) echo "$1" ;;
    esac
}

addon_summary() {
    case "$1" in
        login-screen)
            local theme
            theme=$(sddm_theme)
            case $theme in
                "") echo "Installs sddm and its theme, in your colours, from your next login" ;;
                novae | cykler-caelestia) echo "Updates the SDDM theme you already have" ;;
                *) echo "Replaces $theme as your SDDM theme, in your colours" ;;
            esac
            ;;
        keybinds) echo "The Hyprland config with a key for every feature, a terminal and the app themes" ;;
        wormhole) echo "Builds AstraSuite's Wormhole portal backend into ~/.local and selects it for desktop portals" ;;
        *) echo "" ;;
    esac
}

# what it writes that the shell's own install would not
addon_paths() {
    case "$1" in
        login-screen) echo "/usr/share/sddm/themes/novae, /etc/sddm.conf.d, /etc/systemd/system/caelestia-sddm-net.{service,timer}" ;;
        keybinds) echo "~/.config (what it replaces is backed up to ~/.local/state/caelestia/backups first), ~/.config/caelestia/dots.json and config.json" ;;
        wormhole) echo "~/.local/bin/wormhole, ~/.local/share/xdg-desktop-portal, ~/.config/xdg-desktop-portal/portals.conf" ;;
        *) echo "" ;;
    esac
}

# --- Apps ---
# Ordinary programs to go with the shell, for an account that has none yet. Like the add-ons,
# the window builds its switches from this (--list-apps), and none is installed unless picked.
#
# command|label|summary|what it is to the keybinds|repo package|aur package|fedora package
# The command is also the app's name on --apps. The repo package is tried first and the AUR one
# is for where the repos do not have it (CachyOS carries some that Arch does not). An app with
# nothing in the Fedora column is not offered there, and one that says source is built there
# (see build_atlas).
APPS=(
    "atlas|Atlas file manager|Recommended, in the shell's colours, on Super + E|fileExplorer||astra-atlas|source"
    "foot|Foot|The terminal, on Super + T|terminal|foot||foot"
    "firefox|Firefox|The web browser, on Super + W|browser|firefox||firefox"
    "codium|VSCodium|The code editor, on Super + C|editor|vscodium|vscodium-bin|"
    "pwvucontrol|Volume control|Outputs, inputs and app volumes, on Ctrl + Alt + V|audioSettings|pwvucontrol|pwvucontrol|pavucontrol"
    "btop|btop|A system monitor for the terminal||btop||btop"
    "mpv|mpv|Plays video and music||mpv||mpv"
    "loupe|Loupe|Opens pictures||loupe||loupe"
    "gnome-text-editor|Text Editor|Plain text and notes||gnome-text-editor||gnome-text-editor"
)

# What each of the config's app keys can open instead of its default, best first
KEY_APPS=(
    "terminal|kitty alacritty wezterm ghostty konsole gnome-terminal ptyxis xfce4-terminal xterm"
    "browser|firefox chromium google-chrome-stable brave zen-browser librewolf vivaldi epiphany"
    "editor|codium code zed zeditor kate gnome-text-editor gedit mousepad"
    "fileExplorer|atlas thunar dolphin nautilus nemo pcmanfm-qt pcmanfm"
    "audioSettings|pwvucontrol pavucontrol"
)

# -- app_field <name> <1-indexed field>; fails when there is no such app
app_field() {
    local a
    for a in "${APPS[@]}"; do
        [[ ${a%%|*} == "$1" ]] || continue
        printf '%s' "$a" | cut -d'|' -f"$2"
        return 0
    done
    return 1
}

# -- key_app_found <key>; the first installed app that could answer it, or nothing
key_app_found() {
    local k a
    for k in "${KEY_APPS[@]}"; do
        [[ ${k%%|*} == "$1" ]] || continue
        for a in ${k#*|}; do
            app_runs "$a" && { echo "$a"; return 0; }
        done
    done
    return 0
}

# Whether Atlas the file manager is there. Other programs are called atlas too (a database tool,
# for one), so the command alone does not say
atlas_installed() {
    local d
    command -v atlas >/dev/null || return 1
    for d in "${XDG_DATA_HOME:-$HOME/.local/share}" /usr/local/share /usr/share; do
        grep -qs '^MimeType=.*inode/directory' "$d/applications/atlas.desktop" && return 0
    done
    return 1
}

# -- app_runs <command>; whether starting it would start the app meant here
app_runs() {
    if [[ $1 == atlas ]]; then atlas_installed; else command -v "$1" >/dev/null; fi
}

app_installed() {
    app_runs "$1" && return 0
    # Fedora's volume control is a different program from the one it is named after here
    [[ $(caelestia_distro) == fedora ]] && caelestia_pkg_installed "$(app_field "$1" 7)"
}

app_offered() {
    [[ $(caelestia_distro) != fedora || -n $(app_field "$1" 7) ]]
}

# Whether the keybinds need this one: it answers a key that nothing installed answers yet, and
# the dotfiles do not bring it themselves
app_suggested() {
    local key
    key=$(app_field "$1" 4)
    [[ -n $key ]] && ! app_installed "$1" && ! app_with_dots "$1" && [[ -z $(key_app_found "$key") ]]
}

# The packages the dotfiles always install, from the default members in manifest.toml. Only on
# Arch: caelestia install leaves packages alone everywhere else
DOTS_PKGS=""
load_dots_pkgs() {
    [[ $(caelestia_distro) == arch && -z $DOTS_PKGS ]] || return 0
    DOTS_PKGS=" $(python3 -c 'import sys, tomllib
for g in tomllib.load(open(sys.argv[1], "rb"))["groups"]:
    for m in g.get("members", []):
        if g["name"] != "aur_helper" and m["name"] in g.get("default", []): print(*m.get("packages", []))' \
        "$SRC/manifest.toml" 2>/dev/null | tr '\n' ' ') "
}

# Whether picking the dotfiles brings this app along whatever is said about it here
app_with_dots() {
    local pkg
    pkg=$(app_field "$1" 5)
    [[ -n $pkg && $DOTS_PKGS == *" $pkg "* ]]
}

list_apps() {
    local a name installed suggested
    for a in "${APPS[@]}"; do
        name=${a%%|*}
        app_offered "$name" || continue
        installed=0 suggested=0
        app_installed "$name" && installed=1
        app_suggested "$name" && suggested=1
        printf '%s\t%s\t%s\t%s\t%s\n' "$name" "$(app_field "$name" 2)" "$(app_field "$name" 3)" "$installed" "$suggested"
    done
}

WANTED_APPS=()
# whether --apps was given, even empty, so nothing asks or decides over it
APPS_NAMED=false

# The app picked to answer each key's kind: terminal, browser, editor, fileExplorer,
# audioSettings -- one a category -- and the desktop portals' backend, gtk or
# wormhole, under "portals". The window's radio groups hand their picks back as
# --app-picks, which lands here. A pick may name an installed alternate (kitty,
# brave...) that --apps does not know, which is why this is a flag of its own.
declare -A APP_PICKS=()
# whether --app-picks was given, even empty
APP_PICKS_SET=false

apps_set() {
    local name
    APPS_NAMED=true
    WANTED_APPS=()
    for name in ${1//,/ }; do
        if [[ $name == all ]]; then
            WANTED_APPS=("${APPS[@]%%|*}")
            return 0
        fi
        app_field "$name" 1 >/dev/null || { echo "Unknown app: $name (try --list-apps)" >&2; exit 2; }
        WANTED_APPS+=("$name")
    done
}

app_picks_set() {
    local entry cat name
    APP_PICKS_SET=true
    APP_PICKS=()
    for entry in ${1//,/ }; do
        [[ $entry == *:* ]] || { echo "Bad --app-picks entry: $entry (want category:name)" >&2; exit 2; }
        cat=${entry%%:*}
        name=${entry#*:}
        app_pick_known "$cat" "$name" || exit 2
        # a later entry for the same category wins, like the window's radio does
        APP_PICKS[$cat]=$name
    done
}

# -- app_pick_known <category> <name>; whether name can be picked for the category:
# an app that answers it, one of the alternates KEY_APPS lists for it, or for the
# portals one of the two backends there are
app_pick_known() {
    local cat=$1 name=$2 a alternates
    if [[ $cat == portals ]]; then
        case "$name" in
            gtk | wormhole) return 0 ;;
            *) echo "The portals pick is gtk or wormhole, not: $name" >&2; return 1 ;;
        esac
    fi
    for a in "${APPS[@]}"; do
        [[ ${a%%|*} != "$name" ]] && continue
        # the distro is not known while the flags are still being read (its
        # helpers come with the shell checkout); the ask and apply steps both
        # check this again once it is
        if command -v caelestia_distro >/dev/null 2>&1 && ! app_offered "$name"; then
            echo "$name is not packaged on this distro, so it cannot be picked" >&2
            return 1
        fi
        if [[ $(app_field "$name" 4) == "$cat" ]]; then
            return 0
        fi
        echo "$name answers the $(app_field "$name" 4) key, not $cat" >&2
        return 1
    done
    if alternates=$(key_apps_alternates "$cat"); then
        if [[ " $alternates " == *" $name "* ]]; then
            if app_runs "$name"; then
                return 0
            fi
            echo "$name is not installed, so there is nothing to keep for $cat; an app that answers it, or: $alternates" >&2
            return 1
        fi
        echo "$name cannot be picked for $cat (an app that answers it, or: $alternates)" >&2
        return 1
    fi
    echo "Unknown category: $cat (terminal, browser, editor, fileExplorer, audioSettings, portals)" >&2
    return 1
}

# -- key_apps_alternates <category>; the other apps a key can open, or nothing when
# there is no such key. KEY_APPS lists them best first
key_apps_alternates() {
    local k
    for k in "${KEY_APPS[@]}"; do
        [[ ${k%%|*} == "$1" ]] && { printf '%s' "${k#*|}"; return 0; }
    done
    return 1
}

# -- category_answer <key>; the one row that answers the key, one answer a
# category and no more: the pick, else the app a flag named for it or that is
# installed, else what the dotfiles bring for it, else what a keybind would
# suggest, else the first alternate that runs. Nothing there can mean no answer,
# and no row starts on
category_answer() {
    local key=$1 pick a name
    pick=${APP_PICKS[$key]:-}
    if [[ -n $pick ]]; then
        printf '%s' "$pick"
        return 0
    fi
    for a in "${APPS[@]}"; do
        name=${a%%|*}
        [[ $(app_field "$name" 4) == "$key" ]] || continue
        app_offered "$name" || continue
        if [[ " ${WANTED_APPS[*]+"${WANTED_APPS[*]}"} " == *" $name "* ]] || app_installed "$name"; then
            printf '%s' "$name"
            return 0
        fi
    done
    if addon_wanted keybinds; then
        for a in "${APPS[@]}"; do
            name=${a%%|*}
            [[ $(app_field "$name" 4) == "$key" ]] || continue
            app_offered "$name" || continue
            if app_with_dots "$name"; then
                printf '%s' "$name"
                return 0
            fi
        done
    fi
    if ! $APPS_NAMED; then
        for a in "${APPS[@]}"; do
            name=${a%%|*}
            [[ $(app_field "$name" 4) == "$key" ]] || continue
            app_offered "$name" || continue
            if app_suggested "$name"; then
                printf '%s' "$name"
                return 0
            fi
        done
    fi
    printf '%s' "$(key_app_found "$key")"
}

# -- app_choice_row <name> <key> <kind> <wanted> <answer>; one choice row for an
# app or an installed alternate. The answer is category_answer's say: its row
# starts picked and the rest of its group do not, whatever else is on or there
app_choice_row() {
    local name=$1 key=$2 kind=$3 wanted=" $4 " answer=$5 on=0 installed=0 with=0 auto=0 pick=""
    [[ $wanted == *" $name "* ]] && on=1
    app_installed "$name" && installed=1
    [[ $installed == 1 ]] && on=1
    if [[ -n $key ]]; then
        pick=${APP_PICKS[$key]:-}
        if [[ -n $pick || -n $answer ]]; then
            if [[ $name == "${pick:-$answer}" ]]; then
                on=1
            else
                on=0
            fi
        fi
    fi
    if [[ $kind == alternate ]]; then
        printf 'apps\t%s\t%s\t%s\t%s\t1\t0\t0\t%s\t%s\n' "$name" "$(alternate_label "$name")" \
            "Installed already; picking it opens its key on this instead" "$on" "$key" "alternate"
        return 0
    fi
    # a pick has said which one answers the key, so nothing there is a suggestion
    if [[ -z $pick ]]; then
        app_with_dots "$name" && with=1
        ! $APPS_NAMED && app_suggested "$name" && auto=1
    fi
    printf 'apps\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t\n' "$name" "$(app_field "$name" 2)" "$(app_field "$name" 3)" \
        "$on" "$installed" "$with" "$auto" "$key"
}

# -- alternate_label <command>; the name to put on an installed alternate's row
alternate_label() {
    case "$1" in
        kitty) echo "Kitty" ;;
        alacritty) echo "Alacritty" ;;
        wezterm) echo "WezTerm" ;;
        ghostty) echo "Ghostty" ;;
        konsole) echo "Konsole" ;;
        gnome-terminal) echo "GNOME Terminal" ;;
        ptyxis) echo "Ptyxis" ;;
        xfce4-terminal) echo "Xfce Terminal" ;;
        chromium) echo "Chromium" ;;
        google-chrome-stable) echo "Google Chrome" ;;
        brave) echo "Brave" ;;
        librewolf) echo "LibreWolf" ;;
        vivaldi) echo "Vivaldi" ;;
        epiphany) echo "GNOME Web" ;;
        zeditor) echo "Zeditor" ;;
        kate) echo "Kate" ;;
        mousepad) echo "Mousepad" ;;
        thunar) echo "Thunar" ;;
        dolphin) echo "Dolphin" ;;
        nautilus) echo "Nautilus" ;;
        nemo) echo "Nemo" ;;
        pcmanfm-qt) echo "PCManFM-Qt" ;;
        pcmanfm) echo "PCManFM" ;;
        pavucontrol) echo "Pavucontrol" ;;
        *) echo "$1" ;;
    esac
}

# What the picks do, once every choice is in: a picked app joins the wanted apps,
# so it is installed when it is not there already, and the portals pick runs the
# Wormhole add-on or drops it. A pick wins over a flag: the radio is the answer
app_picks_apply() {
    local cat name keep e
    for cat in "${!APP_PICKS[@]}"; do
        name=${APP_PICKS[$cat]}
        if [[ $cat == portals ]]; then
            if [[ $name == wormhole ]]; then
                addon_wanted wormhole || WANTED+=(wormhole)
            else
                wanted_drop wormhole
            fi
        else
            # the pick answers its key, so an app flagged for the same category
            # that is not the pick is not wanted anymore -- --apps foot beside
            # a kitty pick would otherwise go in one end and out the other
            keep=()
            for e in "${WANTED_APPS[@]+"${WANTED_APPS[@]}"}"; do
                [[ $e != "$name" && $(app_field "$e" 4) == "$cat" ]] || keep+=("$e")
            done
            WANTED_APPS=("${keep[@]+"${keep[@]}"}")
            if app_field "$name" 1 >/dev/null && app_offered "$name" && ! app_installed "$name"; then
                [[ " ${WANTED_APPS[*]+"${WANTED_APPS[*]}"} " == *" $name "* ]] || WANTED_APPS+=("$name")
            fi
        fi
    done
    return 0
}

# -- category_apps <key>; every app and alternate that could answer it, the apps
# install.sh offers first, then the alternates KEY_APPS lists
category_apps() {
    local k a
    for k in "${KEY_APPS[@]}"; do
        [[ ${k%%|*} == "$1" ]] || continue
        for a in "${APPS[@]}"; do
            [[ $(app_field "${a%%|*}" 4) == "$1" ]] && printf '%s ' "${a%%|*}"
        done
        printf '%s' "${k#*|}"
        return 0
    done
}

# What a pick replaces, on Arch: the other installed apps in its category, by the
# package names they are installed under -- the names the apps themselves carry,
# and for the alternates whatever package owns the file their command runs, so a
# binary built by hand is left alone. The exact-name check keeps a provider from
# being taken (pacman -Q answers for what a package provides), -Rns still refuses
# a package something else needs, and nothing is touched off Arch, where the same
# app can arrive under other names. No pick, no replacement: what is there stays
APP_REMOVALS=()
app_removals_plan() {
    local cat name other pkg bin
    APP_REMOVALS=()
    [[ $(caelestia_distro) == arch ]] || return 0
    for cat in "${!APP_PICKS[@]}"; do
        [[ $cat == portals ]] && continue
        name=${APP_PICKS[$cat]}
        for other in $(category_apps "$cat"); do
            [[ $other == "$name" ]] && continue
            # an app with a row of its own keeps what that row says, whatever
            # KEY_APPS also lists it as for this key: gnome-text-editor is an
            # editor alternate there, but its own row answers no key, so a pick
            # that answers editor does not reach in and take it out
            if app_field "$other" 1 >/dev/null && [[ $(app_field "$other" 4) != "$cat" ]]; then
                continue
            fi
            app_installed "$other" || continue
            if app_field "$other" 1 >/dev/null; then
                for pkg in "$(app_field "$other" 5)" "$(app_field "$other" 6)"; do
                    [[ -n $pkg ]] && caelestia_pkg_installed_exact "$pkg" && app_removals_add "$pkg"
                done
            elif bin=$(command -v "$other"); then
                pkg=$(pacman -Qoq "$bin" 2>/dev/null || true)
                [[ -n $pkg ]] && caelestia_pkg_installed_exact "$pkg" && app_removals_add "$pkg"
            fi
        done
    done
    return 0
}

app_removals_add() {
    local e
    for e in "${APP_REMOVALS[@]+"${APP_REMOVALS[@]}"}"; do
        [[ $e == "$1" ]] && return 0
    done
    APP_REMOVALS+=("$1")
}

# --- What is asked ---
# The one list of choices, for the window (--list-choices) and the terminal (ask_step) alike.

# The optional components of manifest.toml (spotify, obsidian, zen and so on): every member of a
# group that is not one of its defaults, leaving out the AUR helper, which is picked for
# whichever one is installed (see write_dots_config). name|packages
OPTIONAL_COMPONENTS=()
load_components() {
    (( ${#OPTIONAL_COMPONENTS[@]} )) && return 0
    mapfile -t OPTIONAL_COMPONENTS < <(python3 -c 'import sys, tomllib
for g in tomllib.load(open(sys.argv[1], "rb"))["groups"]:
    if g["name"] == "aur_helper": continue
    for m in g.get("members", []):
        if m["name"] not in g.get("default", []): print(m["name"], " ".join(m.get("packages", [])), sep="|")' \
        "$SRC/manifest.toml" 2>/dev/null)
}

# manifest.toml has no room for a description, so they are here. One without a line still shows,
# by its name and packages
component_label() {
    case "$1" in
        vscodium) echo "VSCodium" ;;
        vscode) echo "Code - OSS" ;;
        zed) echo "Zed" ;;
        nvim) echo "Neovim" ;;
        spotify) echo "Spotify" ;;
        discord) echo "Discord" ;;
        todoist) echo "Todoist" ;;
        uwsm) echo "uwsm" ;;
        zen) echo "Zen Browser" ;;
        obsidian) echo "Obsidian" ;;
        youtube-music) echo "YouTube Music" ;;
        *) echo "$1" ;;
    esac
}

component_summary() {
    case "$1" in
        vscodium | vscode) echo "The editor, its settings and an extension that follows your colours" ;;
        zed) echo "The editor and its settings" ;;
        nvim) echo "The editor and a colour scheme that follows your colours" ;;
        spotify) echo "Spotify, themed with Spicetify" ;;
        discord) echo "Equibop, a Discord client that takes themes" ;;
        todoist) echo "The to-do app, for the special workspace on Super + R" ;;
        uwsm) echo "Runs Hyprland as a systemd session" ;;
        zen) echo "The browser, themed along with Firefox" ;;
        obsidian) echo "The notes app, and a novae theme in every vault" ;;
        youtube-music) echo "Pear Desktop, and a caelestia.css theme to pick in it" ;;
        *) echo "$2" ;;
    esac
}

# the optional components this account already has, so running the installer again keeps them
components_now() {
    python3 - "$SRC/manifest.toml" "${XDG_CONFIG_HOME:-$HOME/.config}/caelestia/dots.json" 2>/dev/null <<'PY3' || true
import json, sys, tomllib
with open(sys.argv[1], "rb") as f:
    groups = {g["name"]: g for g in tomllib.load(f)["groups"] if g["name"] != "aur_helper"}
with open(sys.argv[2]) as f:
    have = json.load(f).get("groups", {})
print(",".join(m["name"] for n, g in groups.items() for m in g.get("members", [])
               if m["name"] in have.get(n, []) and m["name"] not in g.get("default", [])))
PY3
}

# -- component_installed <name>; whether the app a component brings is on the machine.
# Its packages are not the honest signal on Fedora, where only the config lands, so
# the command each one runs is checked instead. The ones that differ from their
# component's name: the hooks run codium and code, discord brings Equibop, zen's
# browser is zen-browser, and pear-desktop still ships a youtube-music command
component_installed() {
    local exec
    case "$1" in
        vscodium) exec=codium ;;
        vscode) exec=code ;;
        discord) exec=equibop ;;
        zen) exec=zen-browser ;;
        youtube-music) exec=youtube-music ;;
        *) exec="$1" ;;
    esac
    command -v "$exec" >/dev/null
}

# -- feature_all_installed <packages>; whether every package a feature group brings
# is there already. AUR packages live in the same local db, so pacman answers for
# them too
feature_all_installed() {
    local p
    [[ -n $1 ]] || return 1
    for p in $1; do
        caelestia_pkg_installed "$p" || return 1
    done
    return 0
}

in_list() { [[ ,$2, == *",$1,"* ]]; }

# What every choice starts out as, where no flag has settled it. The window opens on these, the
# terminal starts from them, and --yes takes them as they are
settle_defaults() {
    local f name
    # a fresh Hyprland account has its stock config: no keybinds, and nothing starts the shell at
    # login, so after a reboot there is no shell at all
    if ! $ADDONS_NAMED && hypr_is_stock && ! shell_autostarts; then
        addon_wanted keybinds || WANTED+=(keybinds)
    fi
    if ! $FEATURES_SET || [[ $FEATURES == all ]]; then
        FEATURES=""
        while IFS=$'\t' read -r f _; do
            FEATURES+="${FEATURES:+,}$f"
        done < <("$SRC/install-deps.sh" --list-features)
        FEATURES_SET=true
    fi
    if ! $APPS_NAMED; then
        WANTED_APPS=()
        app_offered atlas && ! app_installed atlas && WANTED_APPS+=(atlas)
    fi
    if ! $COMPONENTS_SET; then
        COMPONENTS=$(components_now)
    fi
}

# -- choice_rows <step>; one line a choice, tab separated:
#   step, id, label, summary, on, installed already, comes with the dotfiles, on with the dotfiles,
#   category, kind
# "on" is how it starts out; the next two hold only while the dotfiles are picked. "category" is
# the key a row answers, one pick a category (terminal, browser, ... or portals); a row without
# one is a switch on its own. "kind" marks a row that is not an installable choice, like an
# installed alternate the keys could open instead.
choice_rows() {
    local e a name label summary on installed with auto wanted key pick cat ans
    case "$1" in
        addons)
            pick=${APP_PICKS[portals]:-}
            for e in "${ADDONS[@]}"; do
                on=0 installed=0 cat=""
                addon_wanted "$e" && on=1
                addon_installed "$e" && installed=1
                # the portals pair: Wormhole, and the stock backend it can replace.
                # A pick says which one answers, whatever is wanted or configured
                if [[ $e == wormhole ]]; then
                    cat=portals
                    if [[ $pick == wormhole ]]; then
                        on=1
                    elif [[ $pick == gtk ]]; then
                        on=0
                    elif addon_wanted wormhole || wormhole_configured; then
                        on=1
                    fi
                fi
                printf 'addons\t%s\t%s\t%s\t%s\t%s\t0\t0\t%s\t\n' "$e" "$(addon_label "$e")" "$(addon_summary "$e")" "$on" "$installed" "$cat"
            done
            # the stock portal, named by the toolkit it is built with. Not an add-on:
            # the Hyprland member installs it, and --with all picks neither side of the pair
            on=1 installed=0
            if [[ $pick == gtk ]]; then
                on=1
            elif [[ $pick == wormhole ]]; then
                on=0
            elif addon_wanted wormhole || wormhole_configured; then
                on=0
            fi
            caelestia_pkg_installed xdg-desktop-portal-gtk && installed=1
            printf 'addons\t%s\t%s\t%s\t%s\t%s\t0\t0\t%s\t\n' "portal-gtk" "GTK" \
                "The stock xdg-desktop-portal-gtk dialogs: file pickers, app choosers, permissions" "$on" "$installed" "portals"
            ;;
        features)
            while IFS=$'\t' read -r name label summary pkgs; do
                on=0 installed=0
                in_list "$name" "$FEATURES" && on=1
                feature_all_installed "$pkgs" && installed=1
                printf 'features\t%s\t%s\t%s\t%s\t%s\t0\t0\t\t\n' "$name" "$label" "$summary" "$on" "$installed"
            done < <("$SRC/install-deps.sh" --list-features)
            ;;
        apps)
            wanted="${WANTED_APPS[*]+"${WANTED_APPS[*]}"}"
            # a category's rows together -- its apps, then its installed alternates --
            # so the page reads as the groups the window draws, and then the apps no
            # key answers. One answer a category, and its row the lit one
            for e in "${KEY_APPS[@]}"; do
                key=${e%%|*}
                ans=$(category_answer "$key")
                for a in "${APPS[@]}"; do
                    name=${a%%|*}
                    app_offered "$name" || continue
                    [[ $(app_field "$name" 4) == "$key" ]] && app_choice_row "$name" "$key" "" "$wanted" "$ans"
                done
                for name in ${e#*|}; do
                    app_field "$name" 1 >/dev/null && continue
                    app_runs "$name" || continue
                    app_choice_row "$name" "$key" alternate "$wanted" "$ans"
                done
            done
            for a in "${APPS[@]}"; do
                name=${a%%|*}
                app_offered "$name" || continue
                [[ -z $(app_field "$name" 4) ]] && app_choice_row "$name" "" "" "$wanted" ""
            done
            ;;
        components)
            for e in "${OPTIONAL_COMPONENTS[@]+"${OPTIONAL_COMPONENTS[@]}"}"; do
                name=${e%%|*} on=0 installed=0
                { in_list "$name" "$COMPONENTS" || [[ $COMPONENTS == all ]]; } && on=1
                component_installed "$name" && installed=1
                printf 'components\t%s\t%s\t%s\t%s\t%s\t0\t0\t\t\n' "$name" "$(component_label "$name")" \
                    "$(component_summary "$name" "${e#*|}")" "$on" "$installed"
            done
            ;;
    esac
}

# What the window draws: every choice, then what it has to say before it starts
list_choices() {
    local step pkg
    for step in addons features apps components; do
        choice_rows "$step"
    done
    for pkg in caelestia-shell caelestia-shell-git novae-shell; do
        caelestia_pkg_installed_exact "$pkg" && printf 'conflict\t%s\n' "$pkg"
    done
    ping_due && printf 'ping\n'
    return 0
}

# -- category_name <key>; what a category is called over its group
category_name() {
    case "$1" in
        terminal) echo "Terminal" ;;
        browser) echo "Browser" ;;
        editor) echo "Editor" ;;
        fileExplorer) echo "File manager" ;;
        audioSettings) echo "Volume control" ;;
        portals) echo "Desktop portals" ;;
        *) echo "$1" ;;
    esac
}

# -- ask_step <step> <title>; the same choices in the terminal, switched by number. A
# row with a category is one pick of its group: it starts picked or not like the
# window's radio, and picking it takes the pick from the others in its group. The
# rows left on end up in PICKED; a category's pick in PICKED_CATEGORY, as
# category:name, which is the same thing --app-picks takes
PICKED=()
PICKED_CATEGORY=()
ask_step() {
    local step=$1 title=$2
    local -a ids=() labels=() sums=() on=() cats=()
    local id label sum is inst with auto category kind n reply bad mark
    # not split on tabs: bash runs those together, and an empty field would vanish
    while IFS=$'\037' read -r _ id label sum is inst with auto category kind; do
        ids+=("$id") labels+=("$label") sums+=("$sum") cats+=("$category")
        if [[ $inst == 1 ]]; then
            # there already, but still a choice: the row's own on says whether it
            # is the answer, so it is left as it came. An alternate's summary
            # says installed already, so only the others take the note
            [[ $kind != alternate ]] && sums[-1]+=" (installed)"
        elif [[ $with == 1 ]] && addon_wanted keybinds; then
            # comes with the dotfiles, and still a choice: a switch of its own
            # starts on, but a category's row starts off when the group already
            # has its answer -- the window's radio says which, and only a pick
            # or the row's own on says it here
            sums[-1]+=" (comes with the dotfiles)"
            [[ -z $category ]] && is=1
        fi
        on+=("$is")
    done < <(choice_rows "$step" | tr '\t' '\037')
    PICKED=()
    PICKED_CATEGORY=()
    (( ${#ids[@]} )) || return 0

    while true; do
        echo
        echo "$title"
        for n in "${!ids[@]}"; do
            # a group's name over its first row, the way the window draws it
            if [[ -n ${cats[n]} && (n -eq 0 || ${cats[n - 1]} != "${cats[n]}") ]]; then
                printf '\n  %s:\n' "$(category_name "${cats[n]}")"
            fi
            if [[ -n ${cats[n]} ]]; then
                mark=" "
                [[ ${on[n]} == 1 ]] && mark="x"
                printf '  (%s) %2d  %-27s %s\n' "$mark" "$((n + 1))" "${labels[n]}" "${sums[n]}"
            else
                mark=" "
                [[ ${on[n]} == 1 ]] && mark="x"
                printf '  [%s] %2d  %-27s %s\n' "$mark" "$((n + 1))" "${labels[n]}" "${sums[n]}"
            fi
        done
        reply=""
        read -rp "Numbers to switch on or off, 'all' or 'none' [Enter to go on] " reply || reply=""
        [[ -z ${reply//[[:space:],]/} ]] && break
        bad=""
        for n in ${reply//,/ }; do
            if [[ $n == all || $n == none ]]; then
                for id in "${!ids[@]}"; do
                    # a category's pick is not all or none: only a number takes it
                    [[ -n ${cats[id]} ]] && continue
                    if [[ $n == all ]]; then on[id]=1; else on[id]=0; fi
                done
            elif [[ $n =~ ^[1-9][0-9]?$ ]] && (( n <= ${#ids[@]} )); then
                local i=$((n - 1))
                if [[ -n ${cats[i]} ]]; then
                    for id in "${!ids[@]}"; do
                        [[ ${cats[id]} == "${cats[i]}" ]] && on[id]=0
                    done
                    on[i]=1
                else
                    on[i]=$((1 - on[i]))
                fi
            else
                bad+=" $n"
            fi
        done
        [[ -n $bad ]] && echo "Nothing to switch at:$bad"
    done
    for n in "${!ids[@]}"; do
        [[ ${on[n]} == 1 ]] || continue
        if [[ -n ${cats[n]} ]]; then
            PICKED_CATEGORY+=("${cats[n]}:${ids[n]}")
        else
            PICKED+=("${ids[n]}")
        fi
    done
    return 0
}

joined() { local IFS=,; printf '%s' "$*"; }

# -- app_picks_take <list>; note the categories' picks the terminal asked for, as
# the category:name pairs ask_step leaves in PICKED_CATEGORY. The ids come from the
# choice rows, so they are known good; a later step for a category wins. The GTK
# row's id is portal-gtk, but the picks speak gtk, as the flag does
app_picks_take() {
    local entry cat name
    for entry in ${1//,/ }; do
        [[ -n $entry ]] || continue
        cat=${entry%%:*}
        name=${entry#*:}
        [[ $cat == portals && $name == portal-gtk ]] && name=gtk
        APP_PICKS[$cat]=$name
    done
    APP_PICKS_SET=true
}

# Everything the window asks, in its order. A step a flag has already answered is left out
ask_choices() {
    echo
    echo "The dependencies, quickshell-git, caelestia-lib, the cli and the shell are always installed."
    echo "The rest is up to you:"
    if ! $ADDONS_NAMED; then
        ask_step addons "Your system"
        WANTED=("${PICKED[@]+"${PICKED[@]}"}")
        app_picks_take "$(joined "${PICKED_CATEGORY[@]+"${PICKED_CATEGORY[@]}"}")"
    fi
    if $ASK_FEATURES && $INSTALL_DEPS; then
        ask_step features "Features"
        FEATURES=$(joined "${PICKED[@]+"${PICKED[@]}"}")
    fi
    if ! $APPS_NAMED; then
        ask_step apps "Apps"
        apps_set "$(joined "${PICKED[@]+"${PICKED[@]}"}")"
        app_picks_take "$(joined "${PICKED_CATEGORY[@]+"${PICKED_CATEGORY[@]}"}")"
    fi
    if ! $COMPONENTS_SET && addon_wanted keybinds; then
        ask_step components "Optional parts of the dotfiles (the rest come anyway)$(
            [[ $DISTRO == fedora ]] && echo "; on Fedora this is their configs, not the apps")"
        COMPONENTS=$(joined "${PICKED[@]+"${PICKED[@]}"}")
        COMPONENTS_SET=true
    fi
}

# The Atlas release Fedora builds: it has no package there, and its release is source only
ATLAS_VER=2.0.1
ATLAS_SHA256=d50c86ffd74ffe6a20844cd35e43e0fddb07e2573c215f391f461002ef40d04f
build_atlas() {
    local tmp rc=0 src
    caelestia_pkg_install_quiet cargo rust gcc-c++ lld curl tar qt6-qtbase-devel qt6-qtdeclarative-devel \
        qt6-qtsvg-devel qt6-qtmultimedia-devel || return 1
    tmp=$(mktemp -d "${TMPDIR:-/var/tmp}/novae-atlas.XXXXXX") || return 1
    src="$tmp/astra-atlas-$ATLAS_VER"
    curl -fsSL -o "$tmp/atlas.tar.gz" \
        "https://github.com/AstraSuite/Atlas/releases/download/v$ATLAS_VER/astra-atlas-$ATLAS_VER.tar.gz" &&
        echo "$ATLAS_SHA256  $tmp/atlas.tar.gz" | sha256sum --check --quiet - &&
        tar -xzf "$tmp/atlas.tar.gz" -C "$tmp" &&
        # Fedora's usual linker drops Qt Quick before it reaches the part of Atlas that needs it
        (cd "$src" && ATLAS_VERSION=$ATLAS_VER cargo rustc --release --locked --bin atlas -- -C link-arg=-fuse-ld=lld) &&
        sudo install -Dm755 "$src/target/release/atlas" /usr/local/bin/atlas &&
        sudo install -Dm644 "$src/assets/atlas.desktop" /usr/local/share/applications/atlas.desktop &&
        sudo install -Dm644 "$src/assets/atlas.svg" /usr/local/share/icons/hicolor/scalable/apps/atlas.svg || rc=1
    rm -rf "$tmp"
    return $rc
}

# Atlas in the places that open a folder, besides its key (see pick_default_apps): the shell's own
# buttons and every other app. Each only where nothing else has been chosen
use_atlas() {
    local conf="${XDG_CONFIG_HOME:-$HOME/.config}"
    python3 - "$conf/caelestia/shell.json" <<'PY4' || echo "WARNING: could not set Atlas as the shell's file manager. Pick it in Nexus, under Apps."
import json, os, sys

path = sys.argv[1]
try:
    with open(path) as f:
        conf = json.load(f)
except FileNotFoundError:
    conf = {}
apps = conf.setdefault("general", {}).setdefault("apps", {})
if apps.get("explorer", ["thunar"]) == ["thunar"]:
    apps["explorer"] = ["atlas"]
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path + ".tmp", "w") as f:
        json.dump(conf, f, indent=4, sort_keys=True)
        f.write("\n")
    os.replace(path + ".tmp", path)
PY4
    if command -v xdg-mime >/dev/null && ! grep -qs '^inode/directory=' "$conf/mimeapps.list"; then
        xdg-mime default atlas.desktop inode/directory || true
    fi
    if [[ -f $conf/hypr/variables.lua ]] && ! addon_wanted keybinds; then
        pick_default_apps "$conf/hypr/variables.lua" "$conf/caelestia/hypr-vars.lua"
    fi
    return 0
}

# Nothing in here stops the install: the shell is already in, and works without them
install_apps() {
    local name repo aur failed=""
    local -a pkgs=() aurs=()
    for name in "$@"; do
        app_installed "$name" && continue
        # the VSCodium component brings its own package, which the repos' one conflicts with
        if [[ $name == codium ]] && addon_wanted keybinds && in_list vscodium "$COMPONENTS" && [[ $(caelestia_distro) == arch ]]; then
            continue
        fi
        if [[ $(caelestia_distro) == fedora ]]; then
            repo=$(app_field "$name" 7)
            if [[ $repo == source ]]; then
                if $REPO_ONLY; then
                    echo "WARNING: $name is built from source on Fedora, which --repo-only leaves out."
                else
                    echo "==> Building $name, which Fedora does not package"
                    build_atlas || failed+=" $name"
                fi
            elif [[ -n $repo ]]; then
                pkgs+=("$repo")
            else
                echo "WARNING: Fedora does not package $name, so it was not installed."
            fi
            continue
        fi
        repo=$(app_field "$name" 5)
        aur=$(app_field "$name" 6)
        if [[ -z $aur ]] || { [[ -n $repo ]] && pacman -Si "$repo" &>/dev/null; }; then
            pkgs+=("$repo")
        elif $REPO_ONLY; then
            echo "WARNING: $name is only in the AUR, which --repo-only leaves out."
        else
            aurs+=("$aur")
        fi
    done
    if (( ${#pkgs[@]} )); then
        echo "==> Installing ${pkgs[*]}"
        caelestia_pkg_install_quiet "${pkgs[@]}" || failed+=" ${pkgs[*]}"
    fi
    # one at a time, so one that does not build leaves the others alone
    for aur in "${aurs[@]+"${aurs[@]}"}"; do
        echo "==> Installing $aur from the AUR"
        caelestia_aur_install_quiet "$aur" || failed+=" $aur"
    done
    if [[ -n $failed ]]; then
        echo "WARNING: these apps were not installed:$failed"
    fi
    return 0
}

# --- The keybinds add-on ---
# The keys themselves are Hyprland's, and the shell draws its Keybinds page from
# ~/.config/hypr/variables.lua, so an account without that folder has no keys and
# an empty page. The add-on puts this repo in place through `caelestia install`,
# which reads manifest.toml: the Hyprland config, the terminal and the app themes,
# and on Arch the packages each of them needs. manifest.toml leaves out the AUR
# caelestia-shell, which would conflict with the shell built here.

# What caelestia install is told to install, as the config file its --config takes: these dotfiles
# rather than whatever source the cli defaults to, each group's defaults from manifest.toml with
# the optional components that were picked (--components) added, and the AUR helper that is
# already installed (install-deps.sh builds yay when there is none), so it does not build a
# second one. Written to the path given, for caelestia install to read; fails on a component
# manifest.toml does not have.
write_dots_config() {
    local helper=paru
    if ! command -v paru >/dev/null && command -v yay >/dev/null; then
        helper=yay
    fi
    python3 - "$SRC/manifest.toml" "$1" "$DOTS_URL" "$helper" "$COMPONENTS" <<'PY2'
import json, sys, tomllib

manifest_path, out_path, url, helper, wanted = sys.argv[1:]
with open(manifest_path, "rb") as f:
    groups = tomllib.load(f).get("groups", [])

picks = {}
owner = {}
for g in groups:
    picks[g["name"]] = set(g.get("default", []))
    for m in g.get("members", []):
        owner[m["name"]] = g["name"]
if "aur_helper" in picks:
    picks["aur_helper"] = {helper}

for name in filter(None, (n.strip() for n in wanted.split(","))):
    if name not in owner:
        sys.exit(f"There is no component called {name} in manifest.toml.")
    if owner[name] == "aur_helper":
        sys.exit(f"{name} is an AUR helper, which is not picked with --components: the one installed is used.")
    picks[owner[name]].add(name)

config = {
    "version": 1,
    "source": {"url": url, "branch": "main"},
    "groups": {name: sorted(members) for name, members in picks.items()},
}
with open(out_path, "w") as f:
    json.dump(config, f, indent=4)
    f.write("\n")
PY2
}

# The config's keys start foot, firefox, codium, atlas and pwvucontrol, and a fresh install
# seldom has all of them, so Super+T and the rest do nothing at all. Where one is missing and
# something that does the same job is installed, hypr-vars.lua (the config's own place for
# this) points the key at that instead. Only a hypr-vars.lua that is not there yet, or still
# the empty one the config writes, is filled in; one with anything in it is the user's.
pick_default_apps() {
    local vars=$1 out=$2 key def found lines="" missing=""
    [[ -f $vars ]] || return 0
    if [[ -s $out ]] && [[ $(tr -d '[:space:]' < "$out") != "return{}" ]]; then
        if [[ " ${WANTED_APPS[*]+"${WANTED_APPS[*]}"} " == *" atlas "* ]] && atlas_installed && grep -q 'fileExplorer' "$out" && ! grep -q '"atlas"' "$out"; then
            echo "==> Your own $out is left alone. For Atlas on Super + E, add: fileExplorer = \"atlas\","
        fi
        return 0
    fi
    for key in "${KEY_APPS[@]%%|*}"; do
        def=$(sed -n "s/^[[:space:]]*$key[[:space:]]*=[[:space:]]*\"\([^\" ]*\).*/\1/p" "$vars" | head -n1)
        [[ -n $def ]] || continue
        app_runs "$def" && continue
        found=$(key_app_found "$key")
        if [[ -n $found ]]; then
            lines+="    $key = \"$found\",\n"
            echo "==> $def is not installed, so its key opens $found instead"
        else
            missing+=" $def"
        fi
    done
    if [[ -n $lines ]]; then
        printf 'return {\n%b}\n' "$lines" > "$out"
        echo "    (set in $out)"
    fi
    if [[ -n $missing ]]; then
        echo "==> Not installed, so their keys do nothing until they are:$missing"
        echo "    Install them, or name what you use instead in $out"
    fi
}

# The config sets QT_QPA_PLATFORMTHEME=qtengine, and the theme qtengine is told to use is
# Papirus. Without the two of them Qt has no icon theme at all, and every app icon in the shell
# is a checkerboard.
install_icons() {
    echo "==> Installing the icon theme the config uses"
    caelestia_pkg_installed papirus-icon-theme || caelestia_pkg_install_quiet papirus-icon-theme ||
        echo "WARNING: papirus-icon-theme was not installed, so app icons will be missing."

    if [[ $(caelestia_distro) == fedora ]]; then
        novae_fedora_build qtengine ||
            echo "WARNING: qtengine did not build, so app icons can be missing. Run the installer again to retry."
    elif ! caelestia_pkg_installed qtengine; then
        if $REPO_ONLY; then
            echo "WARNING: qtengine is only in the AUR, which --repo-only leaves out. App icons will be missing until it is installed."
        else
            caelestia_aur_install_quiet qtengine ||
                echo "WARNING: qtengine was not installed, so app icons will be missing. Install it from the AUR."
        fi
    fi

    # qtengine reads the theme's name from a file the cli writes along with the colours, so an
    # account that has never had a scheme set has no such file. Setting the one it already has
    # writes it without changing anything
    if [[ ! -f ${XDG_CONFIG_HOME:-$HOME/.config}/qtengine/config.json ]] && command -v caelestia >/dev/null; then
        if [[ -f ${XDG_STATE_HOME:-$HOME/.local/state}/caelestia/scheme.json ]]; then
            caelestia scheme set -n "$(caelestia scheme get -n)"
        else
            caelestia scheme set -n caelestia
        fi || echo "WARNING: could not write qtengine's config. Picking a colour scheme in the shell writes it."
    fi
    return 0
}

# Packages do not start their services on Arch, so one this run put in would do nothing after all.
# One that was already there is left as it was: off may be how it is wanted
HAD_BLUEZ=true
HAD_NM=true
enable_service() {
    local unit=$1.service other
    [[ $(systemctl is-enabled "$unit" 2>/dev/null) == disabled ]] || return 0
    if [[ $1 == NetworkManager ]]; then
        other=$(systemctl list-unit-files --type=service --state=enabled --no-legend 2>/dev/null |
            awk '$1 ~ /^(systemd-networkd|iwd|dhcpcd|connman|netctl|wpa_supplicant|networking)[@.-]/ && !n++ { print $1 }') || true
        if [[ -n $other ]]; then
            echo "==> $other already runs the network, so NetworkManager is left switched off."
            echo "    The shell's network controls need it. To switch: sudo systemctl disable --now $other && sudo systemctl enable --now NetworkManager"
            return 0
        fi
    fi
    echo "==> Switching on $unit"
    sudo systemctl enable --now "$unit" || echo "WARNING: could not switch on $unit."
}

# What the dotfiles' packages conflict with, and the one in manifest.toml that takes its place.
# caelestia install runs with --noconfirm, which answers no to removing anything, so one of these
# left in stops every package in the step. installed|replacement
AUDIO_SWAPS=(
    "jack2|pipewire-jack"
    "pulseaudio|pipewire-pulse"
    "pipewire-media-session|wireplumber"
)
# the ones on this system, once find_audio_conflicts has looked
AUDIO_OLD=()
AUDIO_NEW=()
find_audio_conflicts() {
    local e
    AUDIO_OLD=()
    AUDIO_NEW=()
    [[ $DISTRO == arch ]] || return 0
    for e in "${AUDIO_SWAPS[@]}"; do
        caelestia_pkg_installed_exact "${e%%|*}" || continue
        AUDIO_OLD+=("${e%%|*}")
        AUDIO_NEW+=("${e#*|}")
    done
}

# In one transaction, so what depends on the old one is met by the new one all along. --ask=4 is
# yes to the question about removing a conflicting package, and to that one only
swap_audio_conflicts() {
    find_audio_conflicts
    (( ${#AUDIO_OLD[@]} )) || return 0
    echo "==> Replacing ${AUDIO_OLD[*]} with ${AUDIO_NEW[*]}"
    sudo pacman -S --needed --noconfirm --ask=4 "${AUDIO_NEW[@]}" && return 0
    echo "==> ${AUDIO_OLD[*]} could not be replaced, so the dotfiles were not installed. Swap them by hand"
    echo "    and run the installer again: sudo pacman -S ${AUDIO_NEW[*]}"
    return 1
}

# Puts the Hyprland config that was moved aside back, for when the dotfiles did not go in.
# -- restore_hypr <backup> <hypr folder>
restore_hypr() {
    [[ -n $1 && -e $1 ]] || return 0
    if [[ -e $2 ]]; then
        echo "==> Your previous Hyprland config is in $1"
    elif mv "$1" "$2"; then
        echo "==> Put your previous Hyprland config back in $2"
    fi
}

install_keybinds() {
    local conf="${XDG_CONFIG_HOME:-$HOME/.config}"
    local hypr="$conf/hypr"
    local bak=""

    if [[ $(caelestia_distro) == fedora ]] && ! command -v Hyprland >/dev/null; then
        echo "==> Hyprland is not installed. On Fedora it comes from the hyprland COPR:"
        echo "    sudo dnf copr enable sdegler/hyprland"
        echo "    sudo dnf install hyprland xdg-desktop-portal-hyprland xdg-desktop-portal-gtk"
    fi
    # on Arch, caelestia install puts Hyprland in with the rest of the dotfiles' packages

    if ! command -v caelestia >/dev/null; then
        echo "==> The caelestia command is not installed (install-deps.sh puts it in), so the dotfiles were not installed."
        return 1
    fi

    # before anything is moved, since this is the likeliest step to fail
    swap_audio_conflicts || return 1

    # An existing folder is moved aside, never merged: the two configs would
    # interleave, which is the conflict this add-on exists to avoid. Named by the
    # date, so a second run never destroys the first backup.
    # Hyprland's own stock config has nothing in it to lose, so that one is moved without asking
    if [[ -e $hypr ]]; then
        bak="$hypr.bak.$(date +%Y%m%d-%H%M%S)"
        if hypr_is_stock; then
            mv "$hypr" "$bak"
            echo "==> Moved Hyprland's stock config to $bak"
        elif $REPLACE_HYPR; then
            mv "$hypr" "$bak"
            echo "==> Moved your Hyprland config to $bak"
        else
            echo "==> Left $hypr as it is. Nothing was copied."
            return 1
        fi
    fi

    mkdir -p "$conf/caelestia"
    # The questions caelestia install would ask (which components, and yes to each package
    # step) are answered before the build, so it runs through on its own: the components go in
    # the config file it is handed, and --noconfirm takes its defaults for the rest. One of those
    # is to back up the files it replaces first, into caelestia-backup.tar.zst in the directory it
    # runs in. That is a fresh one under the state directory each time, so the archive is neither
    # left in the shell's checkout nor in the way of the next run, which stops rather than
    # overwrite one that is already there
    local dots_config backups
    dots_config=$(mktemp --suffix=.json) || return 1
    if ! write_dots_config "$dots_config"; then
        rm -f "$dots_config"
        restore_hypr "$bak" "$hypr"
        return 1
    fi
    backups="${XDG_STATE_HOME:-$HOME/.local/state}/caelestia/backups/$(date +%Y%m%d-%H%M%S)"
    mkdir -p "$backups"
    # caelestia install brings the packages these configs are for on Arch only
    if [[ $DISTRO == fedora ]]; then
        novae_fedora_packages "$SRC/manifest.toml" "$dots_config"
    fi
    echo "==> Installing the dotfiles with caelestia install"
    if ! (cd "$backups" && caelestia install --config "$dots_config" --noconfirm); then
        rm -f "$dots_config"
        rmdir "$backups" 2>/dev/null
        restore_hypr "$bak" "$hypr"
        return 1
    fi
    rm -f "$dots_config"
    # what the dotfiles run as a service, where this run is what installed it
    $HAD_BLUEZ || enable_service bluetooth
    if [[ -f $backups/caelestia-backup.tar.zst ]]; then
        echo "==> What it replaced is backed up in $backups/caelestia-backup.tar.zst"
    else
        rmdir "$backups" 2>/dev/null
    fi
    install_icons
    # no terminal at all leaves no way to fix anything from inside the session, so unless the
    # apps were chosen by name, this one comes with the keys
    if ! $APPS_NAMED && app_suggested foot; then
        install_apps foot
    fi
    pick_default_apps "$hypr/variables.lua" "$conf/caelestia/hypr-vars.lua"

    echo "==> The keybinds are in $hypr"
    echo "    Do not edit anything in there: an update replaces it. Your own settings go in"
    echo "    $conf/caelestia/hypr-vars.lua (keybinds, default apps) and hypr-user.lua."
    echo "    Log out and back in, so Hyprland loads it."
    echo
    echo "    To update the dotfiles later: caelestia update"
}

# --- The login-screen add-on ---
# The theme is only half of a login screen: sddm draws it. Without the package and
# its service there is no greeter at boot, and the theme alone changes nothing, so
# the add-on puts both in place. The service is enabled but not started, because
# starting it here ends the session the install is running in.
install_sddm() {
    if caelestia_pkg_installed sddm; then
        echo "==> sddm is already installed"
    else
        echo "==> Installing sddm, which draws the login screen"
        caelestia_pkg_install_quiet sddm
    fi

    # only one display manager can own the seat, and a second one that is on
    # steals the boot before this one is reached. Whichever is on holds the
    # display-manager.service link, whatever it is called (Fedora KDE's is plasmalogin)
    local other
    other=$(basename "$(readlink /etc/systemd/system/display-manager.service)" 2>/dev/null) || other=""
    [[ $other == sddm.service ]] && other=""
    if [[ -z $other ]]; then
        other=$(systemctl list-unit-files --type=service --no-legend 2>/dev/null |
            awk '$1 ~ /^(gdm|lightdm|ly|greetd|plasmalogin)\.service$/ && $2 == "enabled" && !n++ { print $1 }') || true
    fi
    if [[ -n $other ]]; then
        echo "==> $other is already the display manager, so sddm is left switched off"
        echo "    To switch to it: sudo systemctl disable $other && sudo systemctl enable sddm"
        return 0
    fi
    sudo systemctl enable sddm
}

# novae-dots/plugins, which has the login screen's theme, in a checkout of its own
fetch_plugins() {
    if [[ -d $PLUGINS_DIR/.git ]]; then
        git -C "$PLUGINS_DIR" pull --ff-only --quiet ||
            echo "==> Could not update the plugins checkout; using the one already there."
    else
        mkdir -p "$(dirname "$PLUGINS_DIR")"
        git clone --depth 1 --quiet "$PLUGINS_URL" "$PLUGINS_DIR"
    fi
}

addon_run() {
    case "$1" in
        login-screen)
            echo "==> Installing the sddm theme"
            install_sddm
            fetch_plugins
            sudo "$PLUGINS_DIR/sddm/install-theme.sh" --current
            # paint it in this account's colours straight away, rather than leaving
            # the greeter on the shipped default until the next wallpaper change. The
            # painting is the shell's own script, so it follows the shell's scheme
            "$SHELL_DIR/sddm/sync-sddm.sh" || true
            ;;
        keybinds) install_keybinds ;;
        wormhole)
            echo "==> Building and installing Wormhole, the Material 3 desktop portal"
            # what its build links, on top of what the shell's own needed
            if [[ $DISTRO == fedora ]]; then
                caelestia_pkg_install_quiet git cmake gcc-c++ qt6-qtsvg-devel glib2-devel wayland-devel wayland-protocols-devel
            else
                caelestia_pkg_install_quiet git cmake qt6-svg wayland wayland-protocols glib2 glib2-devel
            fi
            # the shell's own script, or the plugin's once it has moved out of the shell
            local portal="$SHELL_DIR/assets/wormhole-portal.sh"
            if [[ ! -f $portal ]]; then
                fetch_plugins
                portal="$PLUGINS_DIR/plugins/wormhole/wormhole-portal.sh"
            fi
            bash "$portal" --install
            ;;
        *)
            echo "No such add-on: $1" >&2
            return 1
            ;;
    esac
}

addon_known() {
    local e
    for e in "${ADDONS[@]}"; do
        [[ $e == "$1" ]] && return 0
    done
    return 1
}

# nothing is on until it is named
WANTED=()
# whether --with/--without said anything, so the terminal does not ask again what the flags settled
ADDONS_NAMED=false

addon_wanted() {
    local e
    for e in "${WANTED[@]+"${WANTED[@]}"}"; do
        [[ $e == "$1" ]] && return 0
    done
    return 1
}

addon_add() {
    local name
    ADDONS_NAMED=true
    for name in ${1//,/ }; do
        if [[ $name == all ]]; then
            WANTED=("${ADDONS[@]}")
            continue
        fi
        addon_known "$name" || { echo "Unknown add-on: $name (try --list-addons)" >&2; exit 2; }
        addon_wanted "$name" || WANTED+=("$name")
    done
}

addon_drop() {
    local name keep e
    ADDONS_NAMED=true
    for name in ${1//,/ }; do
        if [[ $name == all ]]; then
            WANTED=()
            continue
        fi
        keep=()
        for e in "${WANTED[@]+"${WANTED[@]}"}"; do
            [[ $e == "$name" ]] || keep+=("$e")
        done
        WANTED=("${keep[@]+"${keep[@]}"}")
    done
}

# -- wanted_drop <name>; take one add-on out of WANTED without saying the add-ons
# were named, for when a pick, not a flag, settles it
wanted_drop() {
    local keep e
    keep=()
    for e in "${WANTED[@]+"${WANTED[@]}"}"; do
        [[ $e == "$1" ]] || keep+=("$e")
    done
    WANTED=("${keep[@]+"${keep[@]}"}")
}
# "" lets the check below pick the window or the terminal
WITH_GUI=""
# everything but --gui/--terminal, handed to the window so it starts where you left off
GUI_ARGS=()
for a in "$@"; do
    [[ $a == --gui || $a == --terminal ]] || GUI_ARGS+=("$a")
done

# one a line, since a folder can have a space in it and --apps can be given nothing
gui_args() {
    (( ${#GUI_ARGS[@]} )) && printf '%s\n' "${GUI_ARGS[@]}"
    # so an empty last one is not lost with the newline after it; the window drops this
    printf .
}

# the window follows these; in a terminal they are just comments on stdout
phase() {
    [[ ${CYKLER_INSTALLER:-0} == 1 ]] && printf '@@cykler:phase %s\n' "$1"
    return 0
}

# The shell's checkout: the build happens there, and install-deps.sh and this script take
# their distro helpers from its scripts/ rather than keeping copies that drift. Cloned when
# it is missing; with --update, a clean checkout is also brought up to date, since an old
# one would install whatever was current back then. Talks on stderr, so the --list-*
# output the installer window reads stays clean.
SHELL_READY=false
ensure_shell() {
    if [[ -d $SHELL_DIR/.git ]]; then
        if [[ ! -f $SHELL_DIR/scripts/shell-update.sh ]]; then
            echo "$SHELL_DIR is a git checkout, but not of the shell. Pass --shell-dir to put the shell somewhere else." >&2
            exit 1
        fi
        if [[ ${1:-} == --update ]]; then
            if [[ -n $(git -C "$SHELL_DIR" status --porcelain 2>/dev/null) ]]; then
                echo "==> Using the shell checkout at $SHELL_DIR as it is: it has local changes." >&2
            elif git -C "$SHELL_DIR" pull --ff-only --quiet 2>/dev/null; then
                echo "==> Updated the shell checkout at $SHELL_DIR." >&2
            else
                echo "==> Could not update the shell checkout at $SHELL_DIR; using it as it is." >&2
            fi
        fi
    elif [[ -e $SHELL_DIR ]]; then
        echo "$SHELL_DIR is already there and is not a git checkout. Move it aside, or pass --shell-dir." >&2
        exit 1
    else
        if ! command -v git >/dev/null; then
            if command -v pacman >/dev/null; then
                # -Syu for the same reason as bootstrap.sh: a stale package list 404s
                sudo pacman -Syu --needed --noconfirm git >&2
            else
                sudo dnf install -y git >&2
            fi
        fi
        echo "==> Cloning the shell into $SHELL_DIR" >&2
        mkdir -p "$(dirname "$SHELL_DIR")"
        git clone --quiet "$SHELL_URL" "$SHELL_DIR" >&2
    fi
    SHELL_DIR=$(cd "$SHELL_DIR" && pwd)
    export CAELESTIA_SHELL_DIR=$SHELL_DIR
    SHELL_READY=true
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --install-deps)
            [[ $# -ge 2 ]] || { echo "--install-deps needs a value (true or false)" >&2; exit 2; }
            case "$2" in
                true) INSTALL_DEPS=true ;;
                false) INSTALL_DEPS=false ;;
                *) echo "--install-deps must be 'true' or 'false', got '$2'" >&2; exit 2 ;;
            esac
            shift 2
            ;;
        --install-deps=*)
            set -- "--install-deps" "${1#*=}" "${@:2}"
            ;;
        --repo-only) REPO_ONLY=true; shift ;;
        --features)
            [[ $# -ge 2 ]] || { echo "--features needs a value, e.g. 'ocr,fonts' (try --list-features)" >&2; exit 2; }
            FEATURES="$2"; FEATURES_SET=true; shift 2 ;;
        --features=*) FEATURES="${1#*=}"; FEATURES_SET=true; shift ;;
        --list-features) LIST=features; shift ;;
        --list-choices) LIST=choices; shift ;;
        --shell-dir)
            [[ $# -ge 2 ]] || { echo "--shell-dir needs a directory" >&2; exit 2; }
            SHELL_DIR="$2"; shift 2 ;;
        --shell-dir=*) SHELL_DIR="${1#*=}"; shift ;;
        --modules)
            [[ $# -ge 2 ]] || { echo "--modules needs a value, e.g. 'plugin;shell'" >&2; exit 2; }
            MODULES="$2"; shift 2 ;;
        --modules=*) MODULES="${1#*=}"; shift ;;
        --with)
            [[ $# -ge 2 ]] || { echo "--with needs an add-on's name (try --list-addons)" >&2; exit 2; }
            addon_add "$2"; shift 2 ;;
        --with=*) addon_add "${1#*=}"; shift ;;
        --without)
            [[ $# -ge 2 ]] || { echo "--without needs an add-on's name" >&2; exit 2; }
            addon_drop "$2"; shift 2 ;;
        --without=*) addon_drop "${1#*=}"; shift ;;
        --apps)
            [[ $# -ge 2 ]] || { echo "--apps needs a value, e.g. 'foot,firefox' (try --list-apps)" >&2; exit 2; }
            apps_set "$2"; shift 2 ;;
        --apps=*) apps_set "${1#*=}"; shift ;;
        --app-picks)
            [[ $# -ge 2 ]] || { echo "--app-picks needs a value, e.g. 'browser:firefox,portals:gtk'" >&2; exit 2; }
            app_picks_set "$2"; shift 2 ;;
        --app-picks=*) app_picks_set "${1#*=}"; shift ;;
        --list-apps) LIST=apps; shift ;;
        --components)
            [[ $# -ge 2 ]] || { echo "--components needs a value, e.g. 'zen,obsidian' ('' for none)" >&2; exit 2; }
            COMPONENTS="$2"; COMPONENTS_SET=true; shift 2 ;;
        --components=*) COMPONENTS="${1#*=}"; COMPONENTS_SET=true; shift ;;
        # the names these had before add-ons were a list
        --login-screen) addon_add login-screen; shift ;;
        --no-login-screen) addon_drop login-screen; shift ;;
        --list-addons) LIST=addons; shift ;;
        --no-ping) PING=false; shift ;;
        --ping) PING=true; shift ;;
        --gui) WITH_GUI=1; shift ;;
        --terminal) WITH_GUI=0; shift ;;
        --yes|-y) ASSUME_YES=true; shift ;;
        -h|--help)
            # the whole header comment, however long it grows
            awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"
            exit 0
            ;;
        *) echo "Unknown option: $1" >&2; exit 2 ;;
    esac
done

confirm() {
    $ASSUME_YES && return 0
    local reply
    read -rp "$1 [y/N] " reply
    [[ $reply == [yY]* ]]
}

# The same, for the questions where yes is what nearly everyone wants
confirm_yes() {
    $ASSUME_YES && return 0
    local reply
    read -rp "$1 [Y/n] " reply
    [[ $reply != [nN]* ]]
}

# Someone at a terminal to ask what to install: not the window (which asks with its own switches
# and passes them as flags), not --yes, and not a pipe with nobody behind it
can_ask() {
    [[ ${CYKLER_INSTALLER:-0} != 1 ]] && ! $ASSUME_YES && [[ -t 0 ]]
}

# Someone to answer a yes or no: the same, and the window too, which shows it as a card
can_answer() {
    ! $ASSUME_YES && [[ -t 0 ]]
}

# Whether the install-count question still has to be asked on this machine
ping_due() {
    $PING && [[ ! -f ${XDG_STATE_HOME:-$HOME/.local/state}/caelestia/install-pinged ]]
}

# Whether the Hyprland config is still the one Hyprland wrote itself on first start (or there
# is none yet): an account that has never set Hyprland up, with nothing in it to lose, no
# keybinds and nothing to start the shell
hypr_is_stock() {
    local dir="${XDG_CONFIG_HOME:-$HOME/.config}/hypr" f
    for f in "$dir/hyprland.lua" "$dir/hyprland.conf"; do
        [[ -f $f ]] || continue
        cmp -s "$f" "/usr/share/hypr/${f##*/}" && continue
        # the line Hyprland writes to show its warning banner, and says to remove once the
        # config is your own: hl.config({ autogenerated = true }), or autogenerated = 1
        grep -qE '^[[:space:]]*(hl\.config\(\{[[:space:]]*)?autogenerated[[:space:]]*=[[:space:]]*(1|true)' "$f" && continue
        return 1
    done
    return 0
}

# Whether anything starts the shell at login: the Hyprland config, or an autostart entry
shell_autostarts() {
    local conf="${XDG_CONFIG_HOME:-$HOME/.config}"
    grep -RqsE 'caelestia shell|qs (-c|--config) caelestia|quickshell (-c|--config) caelestia' \
        "$conf/hypr" "$conf/caelestia/hypr-user.lua" "$conf/autostart"
}

# this checkout
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

case $LIST in
    addons)
        for e in "${ADDONS[@]}"; do
            printf '%s\t%s\t%s\t%s\n' "$e" "$(addon_label "$e")" "$(addon_summary "$e")" "$(addon_paths "$e")"
        done
        exit 0
        ;;
    features)
        ensure_shell
        "$SRC/install-deps.sh" --list-features
        exit 0
        ;;
    apps)
        ensure_shell
        # shellcheck source=/dev/null
        source "$SHELL_DIR/scripts/distro.sh"
        load_dots_pkgs
        list_apps
        exit 0
        ;;
    choices)
        ensure_shell
        # shellcheck source=/dev/null
        source "$SHELL_DIR/scripts/distro.sh"
        load_dots_pkgs
        load_components
        settle_defaults
        list_choices
        exit 0
        ;;
esac

# The choices are read out of manifest.toml with python3, and the window's runner is written in it.
# A fresh Arch has none, and without it both would come up with parts missing
ensure_python() {
    command -v python3 >/dev/null && return 0
    echo "==> Installing python, which this installer reads its choices with"
    if command -v pacman >/dev/null; then
        sudo pacman -Syu --needed --noconfirm python
    elif command -v dnf >/dev/null; then
        sudo dnf install -y python3
    fi
}

# --- The window ---
# installer.qml runs this same script through installer/runner.py, its switches
# as flags, so the window asks exactly what the terminal below would ask

# Never from inside the window. runner.py runs this on a pty, so -t 1 is true
# there and the check below would happily open a second installer on top of the
# one already driving it -- and then exec away from the runner watching us
if [[ ${CYKLER_INSTALLER:-0} == 1 ]]; then
    WITH_GUI=0
fi

# What the window needs on Fedora before it opens, which Arch's gui_session puts in for its
# own session. Fedora does not ship quickshell-git, and its own quickshell is too old for the
# shell, so the window's qs comes from the COPR install-deps.sh uses. The window's icons are
# drawn in Material Symbols Rounded, which Fedora does not package either: without it every
# icon shows as its name in text until the dependency step fetches it, after the window is
# already up. Fetched here with the shell's own helper, into the same place, so that step
# finds it already there and skips it.
fedora_window_deps() {
    command -v dnf >/dev/null || return 1
    if ! command -v qs >/dev/null; then
        echo "==> Installing quickshell-git from the errornointernet/quickshell COPR, so the installer window can open"
        sudo dnf install -y 'dnf-command(copr)' || return 1
        sudo dnf copr enable -y errornointernet/quickshell || return 1
        sudo dnf install -y --allowerasing quickshell-git || return 1
    fi
    ensure_shell
    # shellcheck source=/dev/null
    source "$SHELL_DIR/scripts/fedora-build.sh" || return 1
    if ! caelestia_fedora_symbols_installed; then
        caelestia_fedora_fetch_symbols ||
            echo "==> Could not fetch the icon font; the window's icons show as text until the dependency step installs it."
    fi
}

# --yes means nobody is there to press Install, so it only opens the window when told to
if [[ -z $WITH_GUI ]] && $ASSUME_YES; then
    WITH_GUI=0
fi

# The window is only worth offering where one can actually open: a Wayland
# session, a terminal, and installer.qml. Where it can, what Fedora needs to draw
# it is put in first. --terminal skips all of this.
if [[ $WITH_GUI != 0 && -n "${WAYLAND_DISPLAY:-}" && -t 1 && -f "$SRC/installer.qml" ]]; then
    fedora_window_deps || true
fi

if [[ -z "$WITH_GUI" ]]; then
    WITH_GUI=0
    if [[ -n "${WAYLAND_DISPLAY:-}" && -t 1 && -f "$SRC/installer.qml" ]] && command -v qs >/dev/null; then
        WITH_GUI=1
    fi
fi

# Why the window cannot open on this machine, or nothing when it can. Spelled out
# because the usual reason is the one nobody expects: the window is drawn by
# quickshell, which is often the very thing being installed.
# -t is tested out here and kept: gui_blocker is read through a command
# substitution, whose stdout is a pipe, so the test inside it would always say no
[[ -t 1 ]] && gui_tty=1 || gui_tty=0
gui_blocker() {
    if [[ ! -f "$SRC/installer.qml" ]]; then
        echo "installer.qml is missing from this checkout"
    elif [[ -z "${WAYLAND_DISPLAY:-}" ]]; then
        echo "there is no Wayland session to open it in"
    elif (( ! gui_tty )); then
        echo "this is not a terminal, so nothing here could draw a window"
    elif ! command -v qs >/dev/null; then
        echo "quickshell (qs) is not installed yet, and the window is drawn with it"
    fi
}

# A text console with no desktop on it at all: the first boot of a fresh install. There is
# nothing to draw the window in, so a bare Hyprland session is started just for it. Only on a
# real console, since over ssh there is no screen for it, and only on Arch for now: Fedora's
# Hyprland and quickshell come from COPRs that the dependency step sets up later
bare_console() {
    [[ ${CYKLER_INSTALLER:-0} != 1 ]] || return 1
    [[ -z ${WAYLAND_DISPLAY:-} && -z ${DISPLAY:-} ]] || return 1
    [[ -t 0 && -t 1 ]] || return 1
    # the controlling terminal, not `tty`: bootstrap.sh hands this script /dev/tty as its
    # input, and through that alias `tty` names /dev/tty rather than the console it is
    [[ $(ps -o tty= -p $$ 2>/dev/null | tr -d ' ') == tty[0-9]* ]] || return 1
    command -v pacman >/dev/null || return 1
    [[ -f $SRC/installer.qml ]]
}

# Installs what the window needs (Hyprland, quickshell and the fonts it draws in), then runs
# it in a session with nothing else in it. The session ends when the window closes, back on
# this console, and the install itself runs in the window as it would anywhere else. The
# stable quickshell is enough to draw the window; the dependency step swaps it for
# quickshell-git, which the shell needs, while the window carries on.
gui_session() {
    local pkgs=(ttf-material-symbols-variable noto-fonts python)
    command -v Hyprland >/dev/null || pkgs+=(hyprland)
    command -v qs >/dev/null || pkgs+=(quickshell)
    echo "==> Installing what the installer window needs: ${pkgs[*]}"
    sudo pacman -Syu --needed --noconfirm "${pkgs[@]}" || return 1
    ensure_shell

    local dir="${XDG_RUNTIME_DIR:-/tmp}/cykler-install-session"
    mkdir -p "$dir"
    printf '#!/usr/bin/env bash\nqs -p %q\nhyprctl dispatch %q >/dev/null\n' \
        "$SRC/installer.qml" 'hl.dsp.exit()' > "$dir/run.sh"
    cat > "$dir/hyprland.lua" <<EOF
-- A session with nothing in it but the installer window; it ends when the window closes
hl.config({
    misc = {
        disable_hyprland_logo    = true,
        disable_splash_rendering = true,
        force_default_wallpaper  = 0,
    },
    general = {
        border_size = 0,
    },
    ecosystem = {
        no_update_news  = true,
        no_donation_nag = true,
    },
    cursor = {
        no_hardware_cursors = true,
    },
})

hl.on("hyprland.start", function()
    hl.exec_cmd("bash '$dir/run.sh'")
end)
EOF

    echo "==> Starting a Hyprland session for the installer window. It ends when the window closes."
    local launcher=(start-hyprland --)
    command -v start-hyprland >/dev/null || launcher=(Hyprland)
    CYKLER_INSTALL_ARGS="$(gui_args)" "${launcher[@]}" --config "$dir/hyprland.lua"

    echo
    # the install runs in runner.py, which outlives the window on purpose, so a window closed
    # partway through leaves the install going rather than stopping it
    if pgrep -f "$SRC/installer/runner.py" >/dev/null 2>&1; then
        echo "The installer window has closed, but the install is still running without it."
        echo "./install.sh --gui opens the window again where it is; when it is done, start-hyprland."
    elif [[ -d /etc/xdg/quickshell/caelestia ]]; then
        echo "The installer window has closed. Start your desktop with: start-hyprland"
    else
        echo "The installer window has closed before the shell was installed."
        echo "Run ./install.sh again to carry on, or ./install.sh --terminal to stay in the terminal."
    fi
    exit 0
}

if [[ $WITH_GUI -eq 0 ]] && bare_console && can_ask; then
    echo "No desktop is running here, so the installer window has nowhere to open."
    if confirm_yes "Start a temporary Hyprland session and install from the window?"; then
        gui_session || echo "Could not start the session; carrying on in the terminal."
    fi
fi

if [[ $WITH_GUI -eq 1 ]]; then
    blocker=$(gui_blocker)
    if [[ -n $blocker ]] && bare_console; then
        gui_session || echo "Could not start the session; carrying on in the terminal."
    fi
    if [[ -z $blocker ]]; then
        echo "Opening the installer window. To stay in the terminal, run ./install.sh --terminal."
        # the window draws in the shell's font and shows its screenshots, from its checkout
        ensure_shell
        ensure_python
        CYKLER_INSTALL_ARGS="$(gui_args)" exec qs -p "$SRC/installer.qml"
    fi
    echo "No installer window: $blocker."
    echo "Carrying on in the terminal; ./install.sh --gui tries again once that is sorted."
else
    # The window is the default wherever it can open, so where it cannot, say that
    # it exists and how to reach it. Not from inside the window itself, whose
    # output this would only land in the runner's log.
    if [[ ${CYKLER_INSTALLER:-0} != 1 ]]; then
        blocker=$(gui_blocker)
        if [[ -n $blocker ]]; then
            echo "This installer has a window too, but not here: $blocker."
            echo "So it runs in the terminal. After this: ./install.sh --gui for the window,"
            echo "or ./install.sh --terminal to stay here."
            echo
        fi
    fi
fi

# --- Pre-Download ---
# Run from anywhere means there may be no checkout to source helpers from yet,
# so this first check stands alone; scripts/distro.sh says the same thing
if ! command -v pacman >/dev/null && ! command -v dnf >/dev/null; then
    echo "This project supports Arch Linux (and derivatives) and Fedora." >&2
    exit 1
fi
[[ $EUID -ne 0 ]] || { echo "Run as your normal user, not root (sudo is used where needed)." >&2; exit 1; }
ensure_python

# --- Source ---
# Everything from here builds in the shell's checkout
ensure_shell --update
cd "$SHELL_DIR"

# shellcheck source=/dev/null
source "$SHELL_DIR/scripts/distro.sh"
# shellcheck source=scripts/fedora-packages.sh
source "$SRC/scripts/fedora-packages.sh"
DISTRO=$(caelestia_distro)
[[ -n $DISTRO ]] || { caelestia_unsupported_msg >&2; exit 1; }

phase questions
load_dots_pkgs
load_components
if [[ $COMPONENTS == all ]]; then
    COMPONENTS=$(joined "${OPTIONAL_COMPONENTS[@]%%|*}")
fi
# a name that does not exist is said here, not after the build
for name in ${COMPONENTS//,/ }; do
    [[ " ${OPTIONAL_COMPONENTS[*]%%|*} " == *" $name "* ]] && continue
    echo "Unknown component: $name. There are: ${OPTIONAL_COMPONENTS[*]%%|*}" >&2
    exit 2
done
ASK_FEATURES=true
$FEATURES_SET && ASK_FEATURES=false
if $FEATURES_SET && [[ $FEATURES != all ]]; then
    known=$("$SRC/install-deps.sh" --known-features)
    for name in ${FEATURES//,/ }; do
        grep -qx -- "$name" <<< "$known" || { echo "Unknown feature: $name (try --list-features)" >&2; exit 2; }
    done
fi

# --- What to install ---
# Asked here rather than as it goes, so the long build after it runs without anyone having to wait
# for a question. The window has asked already, and its answers are the flags
if can_ask; then
    settle_defaults
    ask_choices
elif $ASSUME_YES && [[ ${CYKLER_INSTALLER:-0} != 1 ]]; then
    apps_were_named=$APPS_NAMED
    settle_defaults
    if ! $apps_were_named; then
        for a in "${APPS[@]%%|*}"; do
            [[ $a == atlas ]] && continue # on already
            addon_wanted keybinds && app_offered "$a" && app_suggested "$a" && WANTED_APPS+=("$a")
        done
    fi
elif ! $COMPONENTS_SET; then
    COMPONENTS=$(components_now)
fi

# the picks are the window's radio groups and --app-picks, so they settle after
# everything else and win: a picked app joins the wanted apps, and the portals
# pick runs the Wormhole add-on or drops it. What a pick replaces is planned
# here too, so the summary can say it before anything goes
app_picks_apply
app_removals_plan

# --- What is in the way ---
# polkit allows one authentication agent per session, so whichever registers first is the one that
# gets asked. With another agent autostarting, the shell's own prompt - the one that drops out of
# the notch - never gets a look in, and it fails quietly: the password dialog still appears, it is
# just somebody else's. Worth saying so at install time rather than leaving it to be noticed.
AGENT_NAMES='polkit-gnome-authentication-agent-1|hyprpolkitagent|polkit-kde-authentication-agent-1|polkit-mate-authentication-agent-1|lxpolkit|xfce-polkit'

# AGENT_RUNNING, AGENT_SYS (system autostart entries, which can be turned off for one account) and
# AGENT_REST (lines in the account's own config, which are left to whoever wrote them)
find_polkit_agents() {
    local f line dir="${XDG_CONFIG_HOME:-$HOME/.config}/autostart"
    AGENT_SYS=() AGENT_REST=()
    AGENT_RUNNING=$(pgrep -af "$AGENT_NAMES" 2>/dev/null | grep -vE 'pgrep|install\.sh' || true)
    for f in /etc/xdg/autostart/*.desktop; do
        [[ -f $f ]] && grep -qE "$AGENT_NAMES" "$f" || continue
        # already turned off for this account
        grep -qs '^Hidden=true' "$dir/${f##*/}" || AGENT_SYS+=("$f")
    done
    for f in "$dir"/*.desktop; do
        [[ -f $f ]] || continue
        grep -q '^Hidden=true' "$f" && continue
        grep -qE "$AGENT_NAMES" "$f" && AGENT_REST+=("$f")
    done
    # Only lines that actually launch one: a window rule naming the same binary is not a culprit.
    # -R rather than -r, since a ~/.config/hypr that is a symlink into a dotfiles repo is common
    # and -r does not descend into symlinked directories, so the line that starts the agent is
    # never seen exactly where the warning is most needed. hypr-user.lua is where the shell's own
    # config lets another one be started too.
    while IFS= read -r line; do
        [[ -n $line ]] && AGENT_REST+=("$line")
    done < <(grep -RnE "exec.*($AGENT_NAMES)" "$HOME/.config/hypr" "$HOME/.config/caelestia" 2>/dev/null | cut -d: -f1,2 || true)
    return 0
}

# The same goes for notifications: one daemon owns org.freedesktop.Notifications, and the shell
# shows nothing while another does. Most of them (dunst, mako, swaync) are started by D-Bus the
# first time anything sends a notification, so even one nobody asked for can get there before
# the shell does; Hyprland setups often pull dunst in. A service file of the same name in the
# account's own dbus-1/services comes first, so one there that starts nothing keeps it from
# being started, for this account only, and deleting it undoes that.
find_notification_daemons() {
    local user_dir="${XDG_DATA_HOME:-$HOME/.local/share}/dbus-1/services" f
    NOTIFY_FILES=() NOTIFY_NAMES=()
    while IFS= read -r -d '' f; do
        [[ -f $user_dir/${f##*/} ]] && continue
        NOTIFY_FILES+=("$f")
        NOTIFY_NAMES+=("$(sed -n 's/^Exec=\([^ ]*\).*/\1/p' "$f" | head -n1 | xargs -r basename)")
    done < <(grep -lZs '^Name=org\.freedesktop\.Notifications$' \
        /usr/share/dbus-1/services/*.service /usr/local/share/dbus-1/services/*.service || true)
    return 0
}

# The yes or no questions, which come up in the window as cards. All of them before anything is
# touched, for the same reason
# This fork provides the same package, so the AUR version has to go
CONFLICTS=()
for pkg in caelestia-shell caelestia-shell-git novae-shell; do
    caelestia_pkg_installed_exact "$pkg" && CONFLICTS+=("$pkg")
done
# these are taken out by install-deps.sh, just before it builds what replaces them
OLD_CLI=()
if $INSTALL_DEPS; then
    for pkg in caelestia-cli caelestia-cli-git caelestia-lib caelestia-lib-git novae-cli novae-lib; do
        caelestia_pkg_installed_exact "$pkg" && OLD_CLI+=("$pkg")
    done
fi
if (( ${#CONFLICTS[@]} + ${#OLD_CLI[@]} )); then
    names="${CONFLICTS[*]+"${CONFLICTS[*]} "}${OLD_CLI[*]+"${OLD_CLI[*]}"}"
    confirm "${names% }: this fork installs the same files. Remove what is there first?" || { echo "Aborted. Nothing was changed."; exit 1; }
fi

if addon_wanted keybinds; then
    find_audio_conflicts
    if (( ${#AUDIO_OLD[@]} )) && ! confirm "${AUDIO_OLD[*]} cannot be installed alongside ${AUDIO_NEW[*]}, which the dotfiles use. Replace?"; then
        echo "==> ${AUDIO_OLD[*]} stays, so the dotfiles are left out. To have them, run this and then the"
        echo "    installer again: sudo pacman -S ${AUDIO_NEW[*]}"
        addon_drop keybinds
    fi
fi

REPLACE_HYPR=false
if addon_wanted keybinds && [[ -e ${XDG_CONFIG_HOME:-$HOME/.config}/hypr ]] && ! hypr_is_stock; then
    if confirm "You already have a Hyprland config. Move it aside (kept as a backup) and put these dotfiles in?"; then
        REPLACE_HYPR=true
    else
        echo "==> Your Hyprland config stays as it is, so the dotfiles are left out."
        addon_drop keybinds
    fi
fi
if [[ -n $COMPONENTS ]] && ! addon_wanted keybinds && ! can_ask; then
    echo "==> The optional components are part of the dotfiles, so without --with keybinds they are left out."
fi

find_polkit_agents
FIX_POLKIT=false
if (( ${#AGENT_SYS[@]} )) && { can_answer || $ASSUME_YES; }; then
    confirm_yes "Another password prompt (polkit agent) starts at login and would hide the shell's own. Turn it off for this account?" && FIX_POLKIT=true
fi
find_notification_daemons
FIX_NOTIFY=false
if (( ${#NOTIFY_FILES[@]} )) && { can_answer || $ASSUME_YES; }; then
    confirm_yes "Another notification daemon (${NOTIFY_NAMES[*]}) would hide the shell's notifications. Stop it from starting for this account?" && FIX_NOTIFY=true
fi

if can_ask && ping_due; then
    echo
    read -rp "Send a one-time anonymous ping to count total installs (no IP or system data stored)? [Y/n] " reply || reply=n
    [[ $reply == [nN]* ]] && PING=false
    PING_ASKED=true
fi

if can_ask; then
    echo
    echo "Add-ons:    ${WANTED[*]:-none}"
    $INSTALL_DEPS && echo "Features:   ${FEATURES:-none}"
    echo "Apps:       ${WANTED_APPS[*]:-none}"
    if $APP_PICKS_SET; then
        PICKS_SUM=""
        for k in terminal browser editor fileExplorer audioSettings portals; do
            [[ -n ${APP_PICKS[$k]:-} ]] && PICKS_SUM+="${PICKS_SUM:+, }$k: ${APP_PICKS[$k]}"
        done
        echo "Picks:      ${PICKS_SUM:-none}"
    fi
    (( ${#APP_REMOVALS[@]} )) && echo "Taken out by the picks: ${APP_REMOVALS[*]}"
    addon_wanted keybinds && echo "Components: ${COMPONENTS:-none}"
    echo
    if $INSTALL_DEPS; then
        [[ $DISTRO == arch ]] && echo "This also brings the whole system up to date, which Arch needs before installing anything."
        caelestia_pkg_installed_exact quickshell && echo "The stable quickshell is swapped for quickshell-git, which the shell runs on."
    fi
    echo "It can take a while, mostly the builds from source, and runs on its own."
    confirm_yes "Install now?" || { echo "Stopped. Nothing was changed."; exit 0; }
    CONSENTED=true
fi
[[ ${CYKLER_INSTALLER:-0} == 1 ]] && CONSENTED=true

caelestia_pkg_installed bluez || HAD_BLUEZ=false
caelestia_pkg_installed "$([[ $DISTRO == fedora ]] && echo NetworkManager || echo networkmanager)" || HAD_NM=false

# sudo forgets the password after a few minutes, and the AUR builds alone take longer than
# that, so without this it is asked for again partway through and the run waits on it. Asked
# once here instead, and kept fresh until this script ends. The window answers sudo itself.
if [[ ${CYKLER_INSTALLER:-0} != 1 ]] && sudo -v; then
    ( while kill -0 $$ 2>/dev/null; do sudo -n true 2>/dev/null; sleep 50; done ) &
    SUDO_KEEPALIVE=$!
    trap 'kill "$SUDO_KEEPALIVE" 2>/dev/null' EXIT
fi

if (( ${#CONFLICTS[@]} )); then
    if [[ $DISTRO == fedora ]]; then
        sudo dnf remove -y "${CONFLICTS[@]}"
    else
        sudo pacman -Rns --noconfirm "${CONFLICTS[@]}"
    fi
fi

# --- What the picks replace ---
# The apps a pick sends away come out beside the conflicts: the same sudo the rest
# of the install runs on, the same pacman that refuses a package something else
# needs, and a warning rather than a stop when one will not go. The GTK pick is
# the same story for the portals: Wormhole's own script puts the settings it found
# back (it kept them when it took over)
if (( ${#APP_REMOVALS[@]} )); then
    echo "==> Replacing ${APP_REMOVALS[*]} with your picks"
    # the window keeps a note beside its log, where a line that scrolls past is
    # easy to miss: this is the one thing the picks take away for good
    [[ ${CYKLER_INSTALLER:-0} == 1 ]] && echo "@@cykler:note Replacing ${APP_REMOVALS[*]} with your picks"
    sudo pacman -Rns --noconfirm "${APP_REMOVALS[@]}" || echo "WARNING: ${APP_REMOVALS[*]} stayed; pacman says why above"
fi
if [[ ${APP_PICKS[portals]:-} == gtk ]] && wormhole_installed && wormhole_configured; then
    p_script="$SHELL_DIR/assets/wormhole-portal.sh"
    if [[ ! -f $p_script ]]; then
        fetch_plugins
        p_script="$PLUGINS_DIR/plugins/wormhole/wormhole-portal.sh"
    fi
    if [[ -f $p_script ]]; then
        echo "==> Putting the stock GTK portal back, since your pick says GTK"
        bash "$p_script" --disable || echo "WARNING: the disable did not finish; what it printed says where it stopped."
    else
        echo "WARNING: wormhole-portal.sh was not found, so the GTK pick could not put the stock portal back by itself."
    fi
    # its script leaves a portals.conf alone that it did not write (a hand edit that
    # names Wormhole carries none of its marks, and --disable says nothing and exits
    # well), so ask the conf again rather than trusting the exit
    if wormhole_configured; then
        echo "WARNING: the desktop portals still answer Wormhole. ~/.config/xdg-desktop-portal/portals.conf was not written by its install; say GTK there by hand."
    fi
fi

# --- Build jobs ---
# Each compile job can take well over a gigabyte, and ninja runs one per core, so with many
# cores and not much RAM the machine swaps until it hangs or the kernel starts killing things.
# One job per 2 GB, and never more than there are cores. Set before the dependencies, since the
# lib and the cli are built there. Setting the variable yourself overrides this.
if [[ -z ${CMAKE_BUILD_PARALLEL_LEVEL:-} ]]; then
    mem_kb=$(awk '/^MemTotal:/ { print $2 }' /proc/meminfo 2>/dev/null || echo 0)
    cores=$(nproc 2>/dev/null || echo 2)
    jobs=$(( ${mem_kb:-0} / 2097152 ))
    (( jobs >= 2 )) || jobs=2
    if (( ${mem_kb:-0} > 0 && jobs < cores )); then
        echo "==> Building $jobs files at a time, to leave enough RAM for everything else."
        export CMAKE_BUILD_PARALLEL_LEVEL=$jobs
    fi
fi

# --- Dependencies ---
phase deps
if $INSTALL_DEPS; then
    deps_args=()
    # said yes to already, so it does not ask again at every step
    if $ASSUME_YES || $CONSENTED; then deps_args+=(--yes); fi
    $REPO_ONLY && deps_args+=(--repo-only)
    $FEATURES_SET && deps_args+=(--features "$FEATURES")
    "$SRC/install-deps.sh" "${deps_args[@]}"
    if ! $HAD_NM && { ! $FEATURES_SET || in_list network "$FEATURES"; }; then
        enable_service NetworkManager
    fi
else
    echo "Skipping dependencies (--install-deps false)."
fi

# --- Configure ---
# CMakeLists.txt reads the version from `git describe --tags`, which fails
# on clones without tags, so fall back to a fixed one.
phase configure
cmake_args=(-B build -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/ -DDISTRIBUTOR=novae)
[[ -n "$MODULES" ]] && cmake_args+=(-DENABLE_MODULES="$MODULES")
git describe --tags --abbrev=0 &>/dev/null || cmake_args+=(-DVERSION=0.0.0)
# and from `git rev-parse HEAD`, which fails outright on a source download with no .git
git rev-parse HEAD &>/dev/null || cmake_args+=(-DGIT_REVISION=unknown)
cmake "${cmake_args[@]}"

# --- Build and install ---
phase build
cmake --build build
phase install
sudo cmake --install build

# --- Checkout path ---
# The Update page and the Shell priority fix run a script from the checkout this build came
# from, and neither can guess where that is: it is wherever you cloned it, not a fixed place.
# Both fall back to ~/novae or ~/Documents/Github/novae, which misses any other clone, and
# say the repository path is wrong when the script is not there. So write the path down once,
# here, where it is known for certain.
record_repo_path() {
    local conf="${XDG_CONFIG_HOME:-$HOME/.config}/caelestia/shell.json"
    command -v python3 >/dev/null || return 0
    mkdir -p "$(dirname "$conf")"

    # python3 rather than jq, which is not a dependency of the shell
    # the shell's checkout, not this repo's: the Update page pulls and rebuilds the shell
    python3 - "$conf" "$SHELL_DIR" <<'PY'
import json, os, sys

conf_path, checkout = sys.argv[1], os.path.realpath(sys.argv[2])
try:
    with open(conf_path) as f:
        conf = json.load(f)
except (OSError, ValueError):
    conf = {}
if not isinstance(conf, dict):
    conf = {}
services = conf.get("services")
if not isinstance(services, dict):
    services = {}
services["repoPath"] = checkout
conf["services"] = services

tmp = conf_path + ".tmp"
with open(tmp, "w") as f:
    json.dump(conf, f, indent=4, sort_keys=True)
    f.write("\n")
os.replace(tmp, conf_path)
PY
}

record_repo_path

# --- Apps ---
# before the add-ons: the keybinds one points each key at what is installed by then
if (( ${#WANTED_APPS[@]} )); then
    phase apps
    install_apps "${WANTED_APPS[@]}"
    if [[ " ${WANTED_APPS[*]} " == *" atlas "* ]] && atlas_installed; then
        use_atlas
    fi
fi

# --- Add-ons ---
# after the shell, so a half-finished build never leaves the login screen
# pointing at a theme that is not there yet
FAILED_ADDONS=()
for addon in "${WANTED[@]+"${WANTED[@]}"}"; do
    phase "addon:$addon"
    addon_run "$addon" && continue
    echo "WARNING: the $addon add-on did not finish; the log above says why."
    FAILED_ADDONS+=("$addon")
done

# --- Post-install checks ---
caelestia_pkg_installed "$(caelestia_quickshell_pkg)" || echo "WARNING: $(caelestia_quickshell_pkg) is not installed; the stable quickshell can leave the shell blank."

# The services plugin is the first thing shell.qml loads, so a library it links
# going missing takes the whole config down with it, at startup, before anything
# can report why. libcava is the usual one - AUR-only, and stale whenever a
# library it links takes a soname bump (sndio 1.11 dropped libsndio.so.7) since
# pacman tracks the package, not the soname. Only install-deps.sh can rebuild it;
# this catches the case where dependencies were skipped. See scripts/deps-check.sh.
plugin=$(caelestia_services_plugin)
if [[ -n $plugin ]]; then
    missing=$(LC_ALL=C ldd "$plugin" 2>/dev/null | awk '$2 == "=>" && $3 == "not" && $4 == "found" { print $1 }' || true)
    if [[ -n $missing ]]; then
        echo "WARNING: the shell's services plugin cannot load; it asks for:"
        printf '%s\n' "$missing" | sed 's/^/         /'
        echo "         libcava is the usual cause, left behind by a soname bump."
        echo "         The shell will not start until it is rebuilt:"
        echo "           $(caelestia_libcava_rebuild_hint)"
    fi
fi

# Looked for again, since the packages and the config are not the ones there were at the start
check_polkit_agent() {
    local f dir="${XDG_CONFIG_HOME:-$HOME/.config}/autostart"
    find_polkit_agents
    [[ -z $AGENT_RUNNING ]] && (( ${#AGENT_SYS[@]} + ${#AGENT_REST[@]} == 0 )) && return 0

    echo
    echo "NOTE: another polkit authentication agent is set up on this session."
    [[ -n $AGENT_RUNNING ]] && echo "      running: $AGENT_RUNNING"
    for f in "${AGENT_SYS[@]+"${AGENT_SYS[@]}"}" "${AGENT_REST[@]+"${AGENT_REST[@]}"}"; do
        echo "      started from: $f"
    done
    echo "      Only one agent can hold a session, so the shell's own password prompt will not"
    echo "      appear until that one is stopped."

    # A system-wide autostart entry is turned off for this account alone by a copy of it in
    # ~/.config/autostart saying Hidden=true; deleting that copy turns it back on.
    if $FIX_POLKIT && (( ${#AGENT_SYS[@]} )); then
        mkdir -p "$dir"
        for f in "${AGENT_SYS[@]}"; do
            printf '[Desktop Entry]\nType=Application\nName=%s\nHidden=true\n' "${f##*/}" > "$dir/${f##*/}"
            echo "      Turned off: $dir/${f##*/} (delete it to turn the agent back on)"
        done
        if (( ${#AGENT_REST[@]} )); then
            echo "      The line(s) above in your own config still start one; remove those too."
        fi
        echo "      Log out and back in for it to take effect."
    elif (( ${#AGENT_SYS[@]} + ${#AGENT_REST[@]} )); then
        echo "      Disable it there, then log back in."
    fi
}

check_polkit_agent

check_notification_daemon() {
    local user_dir="${XDG_DATA_HOME:-$HOME/.local/share}/dbus-1/services" f d
    find_notification_daemons
    (( ${#NOTIFY_FILES[@]} )) || return 0

    echo
    echo "NOTE: another notification daemon is installed: ${NOTIFY_NAMES[*]}"
    echo "      It starts the first time anything sends a notification, and while it runs the"
    echo "      shell's own notifications do not appear."
    if $FIX_NOTIFY; then
        mkdir -p "$user_dir"
        for f in "${NOTIFY_FILES[@]}"; do
            printf '[D-BUS Service]\nName=org.freedesktop.Notifications\nExec=/bin/false\n' > "$user_dir/${f##*/}"
            echo "      Turned off: $user_dir/${f##*/} (delete it to turn it back on)"
        done
        # the bus reads service files at login, so have it read them again now
        busctl --user call org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus \
            ReloadConfig >/dev/null 2>&1 || true
        for d in "${NOTIFY_NAMES[@]}"; do
            [[ -n $d ]] && pkill -x -u "$(id -u)" "$d" 2>/dev/null || true
        done
        echo "      Restart the shell (or log out and back in) so it takes over notifications."
    else
        echo "      To keep it from starting, remove its package or stop whatever launches it."
    fi
}

check_notification_daemon

# --- Install count ---
# One anonymous ping per machine, so the site can show how many installs there are. Nothing about
# the system is sent, and the site stores only a count. The marker stops a rerun of the installer
# from counting the same machine again; --no-ping skips it.
ping_install() {
    local state="${XDG_STATE_HOME:-$HOME/.local/state}/caelestia"
    local marker="$state/install-pinged"
    [[ -f $marker ]] && return 0

    # The window asks with its checkbox, a terminal asked at the start, and --yes takes the
    # default, which is to send it. A pipe with none of those is left alone rather than
    # pinging without being asked.
    if [[ ${CYKLER_INSTALLER:-0} != 1 ]] && ! $ASSUME_YES && ! $PING_ASKED; then
        return 0
    fi

    mkdir -p "$state" 2>/dev/null || true
    if curl -fsS --max-time 5 --user-agent "caelestia-installer" -H "X-Caelestia-Install: 1" -X POST https://cykler.dev/api/installs -o /dev/null 2>/dev/null; then
        printf '%s\n' "$(date -u +%F)" > "$marker" 2>/dev/null || true
    fi
}

if $PING; then
    ping_install
fi

echo
done_word="Done. "
if (( ${#FAILED_ADDONS[@]} )); then
    done_word=""
    echo "WARNING: the shell is installed, but these add-ons are not: ${FAILED_ADDONS[*]}"
    echo "Once what the log says is fixed, try them again with:"
    # the dependencies are what builds the caelestia command, which the dotfiles go in with
    retry="./install.sh"
    command -v caelestia >/dev/null && retry+=" --install-deps false"
    echo "    $retry --with $(IFS=,; echo "${FAILED_ADDONS[*]}")"
    echo
fi
if shell_autostarts; then
    [[ ${CYKLER_INSTALLER:-0} == 1 ]] && echo "@@cykler:note autostarts"
    echo "${done_word}Log out and back in to start the shell, or start it now with: caelestia shell start -d"
else
    echo "${done_word}Start the shell with: caelestia shell start -d"
    echo "Nothing starts it at login yet. Add this to your Hyprland config to do that:"
    echo "    hl.on(\"hyprland.start\", function() hl.exec_cmd(\"caelestia shell start -d\") end)"
    echo "or rerun the installer with --with keybinds for these dotfiles."
fi
