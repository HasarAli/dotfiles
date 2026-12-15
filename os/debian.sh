# Debian/Ubuntu: apt supplies the system packages. Sourced by install.sh.

# build-essential compiles Neovim's tree-sitter parsers and telescope-fzf-native,
# unzip unpacks Mason's downloads, poppler-utils gives pi's web-fetch pdftotext,
# and less is the PAGER.
install_packages() {
    printf 'Installing system packages via apt...\n'
    $SUDO apt-get update -qq
    $SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -qq -y \
        age bash-completion build-essential curl git jq less poppler-utils stow unzip
}
