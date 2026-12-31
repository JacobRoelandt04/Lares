# Lares on NixOS: the programs it uses, and what only the system can give it. In your configuration.nix, then `sudo nixos-rebuild switch`:
#
#     imports = [ /home/you/.config/quickshell/nix ];
#     programs.lares.enable = true;
#
# With flakes: this repository as an input with `flake = false`, and "${inputs.lares}/nix" among your modules.
#
# Lares itself stays the clone in your home folder: it is a configuration that you may change, `lares deploy` runs a copy of it, and
# `git pull` updates it. This file has no list of its own: the packages are the NixOS column of tools/shell/needs.tsv, the list `lares doctor`
# reads on every distribution. tools/dev/nix_module.nix has its checks (tools/dev/distros.sh asks them on NixOS).
{ config, lib, pkgs, ... }:
let
  cfg = config.programs.lares;
  rows = map (lib.splitString "\t") (lib.filter (l: l != "" && !lib.hasPrefix "#" l) (lib.splitString "\n" (builtins.readFile ../tools/shell/needs.tsv)));
  parts = lib.unique (map builtins.head rows);
  # "-": NixOS has no package of it; "in.<program>": it comes inside that program's
  names = lib.unique (lib.filter (n: n != "-" && !lib.hasPrefix "in." n)
    (lib.concatMap (r: lib.splitString " " (builtins.elemAt r 6)) (lib.filter (r: !builtins.elem (builtins.head r) cfg.without) rows)));
  of = set: name: lib.getAttrFromPath (lib.splitString "." name) set;
  under = prefix: set: map (n: of set (lib.removePrefix prefix n)) (lib.filter (lib.hasPrefix prefix) names);
  plain = lib.filter (n: n != "python3" && n != "power-profiles-daemon" && !lib.hasPrefix "py." n && !lib.hasPrefix "font." n) names;
in
{
  options.programs.lares = {
    enable = lib.mkEnableOption "what the Lares desktop shell needs";
    without = lib.mkOption {
      type = lib.types.listOf (lib.types.enum (lib.remove "programs" parts));
      default = [ ];
      example = [ "chat and wiki" "bridge" ];
      description = "Parts whose programs stay away. Lares works without them, only the feature is absent (`lares doctor` says which).";
    };
  };

  config = lib.mkIf cfg.enable {
    programs.hyprland.enable = lib.mkDefault true;
    environment.systemPackages = map (of pkgs) plain ++ [ (pkgs.python3.withPackages (under "py.")) ];
    fonts.packages = under "font." pkgs;
    # Quickshell is built without Qt's multimedia module, which draws the phone's screen
    environment.variables = lib.mkIf (builtins.elem "qt6.qtmultimedia" names) {
      NIXPKGS_QT6_QML_IMPORT_PATH = "${pkgs.qt6.qtmultimedia}/${pkgs.qt6.qtbase.qtQmlPrefix}";
    };
    environment.localBinInPath = lib.mkDefault true;          # ~/.local/bin/lares
    # the lock's password service and that of Lares' helpers (steps R2 and R6 of `lares setup`, which a NixOS has no use for): the password alone, and no lockout
    security.pam.services.lares-lock.enableGnomeKeyring = lib.mkDefault config.services.gnome.gnome-keyring.enable;
    security.pam.services.lares-password = { };
    security.pam.services.hyprlock = { };                     # the lock's last resort
    services.udisks2.enable = lib.mkDefault true;             # the USB drive card
    # Quiet, Balanced and Performance. Two keepers of one profile undo each other, so not beside another one
    services.power-profiles-daemon.enable = lib.mkIf (builtins.elem "power-profiles-daemon" names)
      (lib.mkDefault (!(config.services.tlp.enable || config.services.tuned.enable || config.services.auto-cpufreq.enable)));
    services.upower.enable = lib.mkDefault true;              # the batteries of a mouse and a headset, the charge's history
  };
}
