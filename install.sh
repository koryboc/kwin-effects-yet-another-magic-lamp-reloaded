#!/usr/bin/env bash
# Builds and installs kwin-effects-yet-another-magic-lamp-reloaded from source.
#
# Usage: Run this script from the root of the repository.
#   ./install.sh
#
# Supported distributions:
#   Arch Linux  (pacman)  — CachyOS, EndeavourOS, Garuda Linux, Manjaro
#   Debian      (apt)     — KDE neon, Kubuntu, MX Linux, Nitrux
#   Fedora      (dnf)     — Bazzite, Kinoite, Nobara
#   NixOS       (nix)     — user-level install into the nix profile
#   openSUSE    (zypper)  — Tumbleweed
#
# Requires Plasma 6.6 or later.

set -euo pipefail

# ── Colors ────────────────────────────────────────────────────────────────────

nc='\033[0m'
red='\033[0;31m'
green='\033[0;32m'
yellow='\033[1;33m'
white='\033[1;37m'
ol='\033[53m'
ul='\033[4m'

# ── Config ────────────────────────────────────────────────────────────────────

base="$(cd "$(dirname "$0")" && pwd)"
repo=kwin-effects-yet-another-magic-lamp-reloaded

SUDO=$([[ $EUID -eq 0 ]] || echo sudo)

os_name=$(. /etc/os-release 2>/dev/null && echo "${PRETTY_NAME:-$NAME}" || echo "unknown")
echo -e "${ul}${white}System${nc}"
echo -e "  ${green}[OS]${nc}    $os_name"
user_mode=${SUDO:+will use sudo}
echo -e "  ${green}[USER]${nc}  $(id -un) (${user_mode:-root})"

# ── Plasma version check ──────────────────────────────────────────────────────

if command -v plasmashell &>/dev/null; then
    plasma_ver=$(plasmashell --version 2>/dev/null | grep -oP '\d+\.\d+(\.\d+)?' | head -1)
    plasma_major=$(echo "$plasma_ver" | cut -d. -f1)
    plasma_minor=$(echo "$plasma_ver" | cut -d. -f2)
    if [[ "$plasma_major" -lt 6 ]] || { [[ "$plasma_major" -eq 6 ]] && [[ "$plasma_minor" -lt 6 ]]; }; then
        echo -e "${red}[ERROR]${nc} This effect requires Plasma 6.6 or later."
        exit 1
    else
        echo -e "${green}[OK]${nc} Plasma $plasma_ver detected."
    fi
fi

# ── NixOS ─────────────────────────────────────────────────────────────────────

if [[ -f /etc/NIXOS ]] || grep -qi 'ID=nixos' /etc/os-release 2>/dev/null; then
    echo -e "\n${ul}${white}NixOS detected — building via nix${nc}\n"

    for cmd in nix nix-build nix-instantiate; do
        if ! command -v "$cmd" &>/dev/null; then
            echo -e "${red}[ERROR]${nc} '$cmd' not found."
            exit 1
        fi
    done

    nixx() { nix --extra-experimental-features 'nix-command flakes' "$@"; }
    store_name() { local n=${1##*/}; echo "${n#*-}"; }

    # KWin silently rejects effects built against another KWin version, so build
    # with the nixpkgs that provides the running system's kwin.
    running_kwin=$(readlink -f "$(command -v kwin_wayland 2>/dev/null || echo /run/current-system/sw/bin/kwin_wayland)" 2>/dev/null || true)
    running_kwin=${running_kwin%/bin/*}
    [[ "$running_kwin" == /nix/store/*-kwin-* ]] || running_kwin=""
    echo -e "  ${green}[KWIN]${nc}  ${running_kwin:+$(store_name "$running_kwin")}${running_kwin:-not found}"

    candidates=()
    if p=$(nix-instantiate --find-file nixpkgs 2>/dev/null); then candidates+=("$p"); fi
    if p=$(nixx eval --raw nixpkgs#path 2>/dev/null); then candidates+=("$p"); fi

    nixpkgs=""
    fallback=""
    for c in "${candidates[@]}"; do
        kwin_out=$(nixx eval --impure --raw \
            --expr "(import (/. + \"$c\") { }).kdePackages.kwin.outPath" 2>/dev/null) || continue
        echo -e "  ${green}[NIXPKGS]${nc} $c ($(store_name "$kwin_out"))"
        if [[ -z "$running_kwin" || "$kwin_out" == "$running_kwin" ]]; then
            nixpkgs=$c
            break
        fi
        if [[ -z "$fallback" && "$(store_name "$kwin_out")" == "$(store_name "$running_kwin")" ]]; then
            fallback=$c
        fi
    done

    if [[ -z "$nixpkgs" && -n "$fallback" ]]; then
        nixpkgs=$fallback
    elif [[ -z "$nixpkgs" ]]; then
        echo -e "${red}[ERROR]${nc} No nixpkgs found that provides the running $(store_name "$running_kwin")."
        echo -e "        Update the 'nixpkgs' channel or flake registry to match your system."
        exit 1
    fi

    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT

    cat > "$tmp/default.nix" <<'EOF'
{ nixpkgs, src }:
let
  pkgs = import (/. + nixpkgs) { };
in
pkgs.stdenv.mkDerivation {
  pname = "kwin-effects-yet-another-magic-lamp-reloaded";
  version = "0-unstable";
  src = builtins.path {
    path = /. + src;
    name = "source";
    filter = path: type: !(builtins.elem (baseNameOf path) [ ".git" "build" "result" ]);
  };
  dontWrapQtApps = true;
  nativeBuildInputs = with pkgs; [
    cmake ninja pkg-config
    kdePackages.extra-cmake-modules
  ];
  buildInputs = with pkgs; [
    qt6.qtbase
    kdePackages.kwin
    kdePackages.kconfig
    kdePackages.kconfigwidgets
    kdePackages.kcoreaddons
    kdePackages.kcmutils
    kdePackages.kwindowsystem
    libdrm
    vulkan-headers
  ];
  cmakeFlags = [ "-DCMAKE_BUILD_TYPE=Release" ];
}
EOF

    echo -e "\n${ul}${white}Building $repo${nc}\n"
    out=$(nix-build "$tmp/default.nix" --no-out-link \
        --argstr nixpkgs "$nixpkgs" \
        --argstr src "$base")

    plugin=$(find "$out" -name 'kwin4_effect_yetanothermagiclamp.so' | head -1)
    plugin_rel=${plugin#"$out"/}

    # NixOS puts the nix profiles on QT_PLUGIN_PATH.
    profile="$HOME/.nix-profile"
    [[ -e "$profile" ]] || profile="${XDG_STATE_HOME:-$HOME/.local/state}/nix/profile"

    old=""
    if [[ -e "$profile/$plugin_rel" ]]; then
        old=$(readlink -f "$profile/$plugin_rel" | cut -d/ -f1-4)
    fi

    echo -e "\n${ul}${white}Installing into nix profile${nc}\n"
    if [[ "$old" == "$out" ]]; then
        echo -e "  ${green}[OK]${nc} $out already installed"
    elif [[ -f "$profile/manifest.nix" ]]; then
        nix-env -i "$out"
    else
        if [[ -n "$old" ]]; then
            nixx profile remove "$old"
        fi
        if nixx profile add --help &>/dev/null; then
            nixx profile add "$out"
        else
            nixx profile install "$out"
        fi
    fi

    find "$HOME/.local/lib/qt-6/plugins/kwin/effects" \
        -name '*yetanothermagiclamp*.so' -delete 2>/dev/null || true

    echo -e "\n${green}${ol}$(basename "$0")${white}${ol} done!${nc}"
    echo -e "${yellow}Log out and back in${nc} to load the effect."
    echo -e "${yellow}Re-run this script${nc} after system updates that change KWin.\n"
    exit 0
fi

# ── Dependencies ──────────────────────────────────────────────────────────────

if command -v pacman &>/dev/null; then
    pm=pacman; pm_label="Arch Linux (pacman)"
    pkgs=(base-devel cmake extra-cmake-modules kwin
          kconfig kconfigwidgets kcmutils kcoreaddons kwindowsystem
          qt6-base libdrm vulkan-headers)
    is_installed() { pacman -Qq "$1" &>/dev/null; }
    do_install()   { $SUDO pacman -S --needed --noconfirm "${missing[@]}"; }
elif command -v dnf &>/dev/null; then
    pm=dnf; pm_label="Fedora (dnf)"
    pkgs=(cmake extra-cmake-modules kwin-devel
          kf6-kconfig-devel kf6-kconfigwidgets-devel kf6-kcmutils-devel
          kf6-kcoreaddons-devel kf6-kwindowsystem-devel
          qt6-qtbase-devel libdrm-devel libepoxy-devel vulkan-headers)
    is_installed() { rpm -q "$1" &>/dev/null; }
    do_install()   { $SUDO dnf install -y "${missing[@]}"; }
elif command -v zypper &>/dev/null; then
    pm=zypper; pm_label="openSUSE (zypper)"
    pkgs=(gcc-c++ cmake kf6-extra-cmake-modules kwin6-devel
          kf6-kconfig-devel kf6-kconfigwidgets-devel kf6-kcmutils-devel
          kf6-kcoreaddons-devel kf6-kwindowsystem-devel
          qt6-base-devel qt6-declarative-devel libdrm-devel libepoxy-devel
          vulkan-headers)
    is_installed() { rpm -q "$1" &>/dev/null; }
    do_install()   { $SUDO zypper --non-interactive install "${missing[@]}"; }
elif command -v apt &>/dev/null; then
    pm=apt; pm_label="Debian/Ubuntu (apt)"
    pkgs=(build-essential cmake extra-cmake-modules kwin-dev
          libkf6config-dev libkf6configwidgets-dev libkf6coreaddons-dev
          libkf6kcmutils-dev libkf6windowsystem-dev
          qt6-base-dev libdrm-dev libvulkan-dev)
    is_installed() { dpkg -s "$1" &>/dev/null 2>&1; }
    do_install()   { $SUDO apt install -y "${missing[@]}"; }
else
    echo -e "${red}[ERROR]${nc} No supported package manager found (pacman, dnf, zypper, apt)."
    exit 1
fi

echo -e "\n${green}[PM]${nc}    $pm_label"
echo -e "\n${ul}${white}Checking dependencies${nc}\n"

missing=()
for pkg in "${pkgs[@]}"; do
    if is_installed "$pkg"; then
        echo -e "  ${green}[OK]${nc} $pkg"
    else
        echo -e "  ${yellow}[MISSING]${nc} $pkg"
        missing+=("$pkg")
    fi
done

if [[ "${#missing[@]}" -gt 0 ]]; then
    echo -e "\n${yellow}Installing missing packages...${nc}\n"
    do_install
fi

# ── Build ─────────────────────────────────────────────────────────────────────

echo -e "\n${ul}${white}Building $repo${nc}\n"

rm -rf "$base/build"
cmake -S "$base" -B "$base/build" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX=/usr
cmake --build "$base/build" --parallel "$(nproc)"

$SUDO cmake --install "$base/build"

echo -e "\n${green}${ol}$(basename "$0")${white}${ol} done!${nc}\n"
