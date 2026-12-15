#!/usr/bin/env bash

set -euo pipefail

readonly DOTFILES_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MISE_BIN=""

# Escalation is per-command: the system packages need root, the stow tree, mise,
# and the agent config under $HOME must not have it.
SUDO=""

validate_not_sourced() {
    if [[ "${BASH_SOURCE[0]}" != "$0" ]]; then
        printf 'Error: This script must be executed, not sourced.\n' >&2
        return 1
    fi
}

# Root is a legitimate main user (dev containers); being root *via sudo* is not,
# because the dotfiles would land in root's home instead of the invoker's.
configure_privilege() {
    if [[ "$(id -u)" -eq 0 ]]; then
        if [[ -n "${SUDO_USER:-}" ]]; then
            printf 'Error: Do not run this under sudo; run it as %s and let it escalate per command.\n' \
                "$SUDO_USER" >&2
            return 1
        fi

        SUDO=""
        return 0
    fi

    if ! command -v sudo >/dev/null 2>&1; then
        printf 'Error: sudo not found; it is needed to install system packages.\n' >&2
        return 1
    fi

    SUDO="sudo"
}

# Names the file under os/ that installs this machine's system packages.
detect_os() {
    case "$(uname -s)" in
        Darwin) printf 'macos\n' ;;
        Linux)
            if [[ -f /etc/debian_version ]]; then
                printf 'debian\n'
            elif [[ -f /etc/fedora-release ]] ||
                grep -qsE '^ID(_LIKE)?=.*fedora' /etc/os-release; then
                printf 'fedora\n'
            else
                printf 'Error: Unsupported Linux distribution. Only Debian/Ubuntu and Fedora supported.\n' >&2
                return 1
            fi
            ;;
        *)
            printf 'Error: Unsupported OS: %s\n' "$(uname -s)" >&2
            return 1
            ;;
    esac
}

# Stow refuses to replace a plain file, such as the .bashrc a new account gets
# from /etc/skel, so each one it would conflict with moves aside first. Stow 2.3
# and 2.4 word the conflict differently.
move_conflicts_aside() {
    local target backup

    while read -r target; do
        [[ -z "$target" ]] && continue
        backup="$HOME/$target.pre-dotfiles"
        [[ -e "$backup" ]] && backup="$backup.$(date +%s)"
        printf 'Moving ~/%s aside to %s\n' "$target" "$backup"
        mv "$HOME/$target" "$backup"
    done < <(stow -n -R --dotfiles -t "$HOME" -d "$DOTFILES_DIR" . 2>&1 |
        sed -n \
            -e 's/.*over existing target \(.*\) since neither a link nor a directory.*/\1/p' \
            -e 's/.*existing target is neither a link nor a directory: \(.*\)$/\1/p')
}

link_dotfiles() {
    # A real ~/.claude makes stow link its contents one by one; otherwise stow
    # links the whole folder and Claude Code writes its credentials and history
    # into this repo.
    mkdir -p "$HOME/.claude"
    move_conflicts_aside

    printf 'Stowing dotfiles into %s...\n' "$HOME"
    stow -R --dotfiles -t "$HOME" -d "$DOTFILES_DIR" .
}

# Runs after stowing, so mise reads the global config this repo just linked into
# ~/.config/mise/config.toml.
install_runtimes() {
    MISE_BIN=$(command -v mise || true)

    if [[ -z "$MISE_BIN" ]]; then
        if [[ ! -x "$HOME/.local/bin/mise" ]]; then
            printf 'Installing mise...\n'
            curl --fail --location --silent --show-error https://mise.run | sh
        fi
        MISE_BIN="$HOME/.local/bin/mise"
    fi

    # Same rule as .bash_env, which a fresh machine has not loaded yet: a Node
    # already on PATH means mise installs none.
    if type -ap node 2>/dev/null | grep -qv '/mise/'; then
        printf 'Using the Node already on PATH; mise skips Node.\n'
        case ",${MISE_DISABLE_TOOLS:-}," in
            *,node,*) ;;
            *) export MISE_DISABLE_TOOLS="${MISE_DISABLE_TOOLS:+$MISE_DISABLE_TOOLS,}node" ;;
        esac
        export MISE_IDIOMATIC_VERSION_FILE_ENABLE_TOOLS=
    fi

    printf 'Installing runtimes and tools via mise...\n'
    "$MISE_BIN" install

    # This script is not the interactive shell, so pick up the shims by hand for
    # the npm and herdr steps below.
    export PATH="$("$MISE_BIN" bin-paths | tr '\n' ':')$PATH"
}

install_agent_deps() {
    printf 'Installing pi extension dependencies...\n'
    npm install --prefix "${DOTFILES_DIR}/dot-pi/agent/npm" --silent

    install_herdr_plugins
}

# herdr resolves plugins to absolute paths at install time, so the registry it
# writes (plugins.json) is per-machine. plugins.list is the portable half.
install_herdr_plugins() {
    local list="${DOTFILES_DIR}/dot-config/herdr/plugins.list"
    local repo id root

    printf 'Installing herdr plugins...\n'

    # An entry carried over from another machine points at a path that does not
    # exist here. herdr keeps it registered but cannot load it, so drop it and
    # let the install below re-resolve against this filesystem.
    while IFS=$'\t' read -r id root; do
        [[ -z "$id" || -d "$root" ]] && continue
        printf 'Dropping stale plugin registration: %s\n' "$id"
        herdr plugin uninstall "$id" >/dev/null 2>&1 || true
    done < <(herdr plugin list --json 2>/dev/null |
        jq -r '.result.plugins[] | "\(.plugin_id)\t\(.plugin_root)"' 2>/dev/null || true)

    while read -r repo; do
        [[ -z "$repo" || "$repo" == \#* ]] && continue
        herdr plugin install "$repo" --yes
    done <"$list"
}

main() {
    if [[ $# -gt 0 ]]; then
        printf 'Error: Unknown argument: %s\n' "$1" >&2
        printf 'Usage: %s\n' "$0" >&2
        return 1
    fi

    validate_not_sourced
    configure_privilege

    local os
    os=$(detect_os) || return 1

    # Each os/<name>.sh defines install_packages, and may define after_link
    # for work that needs the stowed tree.
    # shellcheck source=/dev/null
    . "${DOTFILES_DIR}/os/${os}.sh"

    install_packages
    link_dotfiles

    if declare -F after_link >/dev/null; then
        after_link
    fi

    install_runtimes
    install_agent_deps

    printf '\nAll dependencies installed.\n'
    printf 'If ~/.config/age/keys.txt was missing, copy it over and rerun this script.\n'
}

main "$@"
