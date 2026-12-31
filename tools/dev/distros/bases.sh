# shellcheck shell=bash
# Sourced by tools/dev/distros.sh. Per distribution: the image, and what is on the machine BEFORE Lares: Hyprland and git, which a newcomer has.
# The line marked "the test's own" is for drawing without a screen; nothing Lares needs may be added there, or a missing package stays unseen.
# shellcheck disable=SC2034
declare -A BASE_IMAGE=(
    [arch]=archlinux:latest
    [debian]=debian:forky-slim
    [ubuntu]=ubuntu:27.04
    [fedora]=fedora:44
    [tumbleweed]=opensuse/tumbleweed:latest
    [nixos]=nixos/nix:latest
)
declare -A BASE_SHELL=()

base_arch() {
    fetch pacman -Syu --noconfirm --needed hyprland git
    fetch pacman -S --noconfirm --needed xorg-server-xvfb mesa rsync          # the test's own
}
base_debian() {
    export DEBIAN_FRONTEND=noninteractive
    fetch apt-get update --error-on=any
    fetch apt-get install -y hyprland git ca-certificates
    fetch apt-get install -y xvfb libgl1-mesa-dri libegl1 rsync               # the test's own
}
base_ubuntu() {
    export DEBIAN_FRONTEND=noninteractive
    fetch apt-get update --error-on=any
    fetch apt-get install -y hyprland git ca-certificates
    fetch apt-get install -y xvfb libgl1-mesa-dri libegl1 rsync               # the test's own
}
base_fedora() {
    fetch dnf install -y dnf5-plugins
    fetch dnf copr enable -y lionheartp/Hyprland
    fetch dnf install -y hyprland git
    fetch dnf install -y xorg-x11-server-Xvfb mesa-dri-drivers rsync          # the test's own
}
base_tumbleweed() {
    fetch zypper --non-interactive refresh
    fetch zypper --non-interactive install --force-resolution gawk            # the image has busybox's in its place
    fetch zypper --non-interactive install hyprland git
    fetch zypper --non-interactive install xorg-x11-server-Xvfb Mesa-dri rsync   # the test's own
    printf 'KEYMAP=us\nXKBLAYOUT=us\n' > /etc/vconsole.conf             # an installed system has its keyboard there; sway's package reads it
}
base_nixos() {
    printf 'ID=nixos\nNAME=NixOS\nPRETTY_NAME="NixOS (nixpkgs on its own)"\n' > /etc/os-release       # the image of nix alone has none
    fetch nix-channel --update
    # what every NixOS has and the image of nix alone has not (nixpkgs, nixos/modules/config/system-path.nix)
    fetch nix-env -iA nixpkgs.util-linux nixpkgs.procps nixpkgs.gnused nixpkgs.gawk nixpkgs.diffutils nixpkgs.getent
    fetch nix-env -iA nixpkgs.hyprland nixpkgs.gitMinimal
    fetch nix-env -iA nixpkgs.xorg.xorgserver nixpkgs.mesa nixpkgs.rsync      # the test's own
    # a NixOS with a desktop has its graphics driver here (hardware.graphics) and a font configuration (fonts.fontconfig)
    fetch nix-build --no-out-link '<nixpkgs>' -A mesa -A fontconfig.out -A tzdata.out
    mkdir -p /run && ln -sfn "$(nix-build --no-out-link '<nixpkgs>' -A mesa)" /run/opengl-driver
    ln -sfn "$(nix-build --no-out-link '<nixpkgs>' -A fontconfig.out)/etc/fonts" /etc/fonts
    ln -sfn "$(nix-build --no-out-link '<nixpkgs>' -A tzdata.out)/share/zoneinfo" /etc/zoneinfo       # nixos/modules/config/locale.nix
}
base_user() {
    if id -nu 1000 > /dev/null 2>&1; then userdel -r "$(id -nu 1000)"; fi       # Ubuntu's image has a user of its own
    if command -v useradd > /dev/null; then useradd -m -u 1000 newcomer
    else
        echo 'newcomer:x:1000:1000::/home/newcomer:/bin/sh' >> /etc/passwd
        echo 'newcomer:x:1000:' >> /etc/group
        mkdir -p /home/newcomer
    fi
    mkdir -p /run/user/1000 /out
    chown 1000:1000 /home/newcomer /run/user/1000 /out
    chmod 700 /run/user/1000
}
