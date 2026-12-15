# macOS: Homebrew supplies the system packages; launchd runs the herdr server.
# Sourced by install.sh.

# An install this script just made is not on PATH yet; brew's own shellenv
# reports the prefix, which differs between Apple silicon and Intel.
activate_homebrew() {
    local candidate

    for candidate in /opt/homebrew/bin/brew /usr/local/bin/brew; do
        if [[ -x "$candidate" ]]; then
            eval "$("$candidate" shellenv)"
            return 0
        fi
    done

    return 1
}

install_homebrew() {
    if command -v brew >/dev/null 2>&1 || activate_homebrew; then
        return 0
    fi

    # Homebrew refuses to run as root and would scatter an admin-owned prefix.
    if [[ "$(id -u)" -eq 0 ]]; then
        printf 'Error: Homebrew cannot be installed as root. Run this as an admin user.\n' >&2
        return 1
    fi

    printf 'Homebrew not found. Installing it...\n'
    printf 'It will prompt for your password to create /opt/homebrew.\n'

    NONINTERACTIVE=1 /bin/bash -c \
        "$(curl --fail --location --silent --show-error \
            https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"

    if ! activate_homebrew; then
        printf 'Error: Homebrew install finished but brew is still not on PATH.\n' >&2
        return 1
    fi
}

# Only what mise cannot supply: the C-library-level tools and herdr, which
# publishes no Darwin release asset.
install_packages() {
    install_homebrew

    printf 'Installing system packages via Homebrew...\n'
    # bash-completion@2 is the Bash 4+ series; the unversioned formula targets
    # Bash 3.2 and conflicts with it. .bashrc sources the @2 profile.d script.
    brew install age bash-completion@2 git herdr jq poppler stow
}

after_link() {
    install_herdr_agent
}

# launchd owns the herdr server so it lives in the Aqua login session and keeps
# login-keychain access; see the plist for what breaks otherwise. Runs after
# stowing, which links the plist into ~/.config/herdr.
install_herdr_agent() {
    local target=$HOME/Library/LaunchAgents/local.herdr-server.plist
    local template=$DOTFILES_DIR/macos/herdr-server.plist.in
    local herdr shell_bin path

    # macos/ is gitignored, so a fresh clone has no template.
    if [[ ! -f "$template" ]]; then
        printf 'Skipping the herdr LaunchAgent: %s is missing.\n' "$template" >&2
        return 0
    fi

    herdr=$(command -v herdr) || {
        printf 'Skipping the herdr LaunchAgent: herdr is not on PATH.\n' >&2
        return 0
    }
    shell_bin=$(command -v bash)
    path="$HOME/.local/share/mise/shims:$HOME/.local/bin:$(dirname "$herdr"):/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

    printf 'Registering the herdr server LaunchAgent...\n'
    mkdir -p "$HOME/Library/LaunchAgents" "$HOME/.config/herdr"
    sed -e "s|@HOME@|$HOME|g" \
        -e "s|@HERDR@|$herdr|g" \
        -e "s|@SHELL@|$shell_bin|g" \
        -e "s|@PATH@|$path|g" \
        "$template" >"$target"

    launchctl bootout "gui/$UID/local.herdr-server" 2>/dev/null || true
    launchctl bootstrap "gui/$UID" "$target"
}
