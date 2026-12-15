# Fedora, including atomic variants (Bazzite, Silverblue, Kinoite).
# Sourced by install.sh.

# Same set as Debian's: a C toolchain for Neovim's tree-sitter parsers and
# telescope-fzf-native, unzip for Mason, poppler-utils for pi's pdftotext, and
# less as the PAGER.
readonly FEDORA_PACKAGES=(age bash-completion curl gcc git jq less make poppler-utils stow unzip)

install_packages() {
    # An atomic image's /usr is read-only, and layering with rpm-ostree needs a
    # reboot and slows every update, so take what the image lacks from the
    # Homebrew it ships under /home/linuxbrew. That needs no root.
    if [[ -e /run/ostree-booted ]]; then
        install_packages_brew
        return
    fi

    printf 'Installing system packages via dnf...\n'
    $SUDO dnf install -y -q "${FEDORA_PACKAGES[@]}"
}

install_packages_brew() {
    local brew=/home/linuxbrew/.linuxbrew/bin/brew
    local missing=() pkg cmd

    if [[ ! -x "$brew" ]]; then
        printf 'Error: atomic Fedora without Homebrew at %s; install it first.\n' "$brew" >&2
        return 1
    fi

    # Check by command, since the image already has most of these. A package
    # with no single command to test (bash-completion, the toolchain) counts as
    # present when its file is there.
    for pkg in "${FEDORA_PACKAGES[@]}"; do
        case "$pkg" in
            bash-completion) [[ -f /usr/share/bash-completion/bash_completion ]] && continue ;;
            poppler-utils) cmd=pdftotext ;;
            *) cmd=$pkg ;;
        esac
        command -v "$cmd" >/dev/null 2>&1 || missing+=("$pkg")
    done

    if [[ ${#missing[@]} -eq 0 ]]; then
        printf 'System packages already present.\n'
        return 0
    fi

    # Brew's names differ for these two; the rest match.
    missing=("${missing[@]/#poppler-utils/poppler}")
    missing=("${missing[@]/#bash-completion/bash-completion@2}")

    printf 'Installing missing packages via Homebrew: %s\n' "${missing[*]}"
    "$brew" install "${missing[@]}"

    # Bazzite puts brew at the end of PATH, so stow is not visible to this
    # script yet when it was just installed.
    PATH="$PATH:${brew%/brew}"
}
