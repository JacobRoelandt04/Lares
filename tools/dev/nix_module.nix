# nix/default.nix evaluated in a small NixOS: `nix-instantiate --eval --strict --json tools/dev/nix_module.nix`. It downloads and builds nothing.
# tools/dev/distros.sh asks it on its NixOS. An error is the FAIL: a package that is not there any more, or a check below that is not so.
let
  system = configuration: (import <nixpkgs/nixos> { configuration = { imports = [ ../../nix configuration ]; fileSystems."/" = { device = "/dev/vda"; fsType = "ext4"; };
    boot.loader.grub.enable = false; system.stateVersion = "26.11"; }; }).config;
  names = c: map (p: p.pname or p.name) c.environment.systemPackages;
  has = c: n: builtins.any (p: builtins.substring 0 (builtins.stringLength n) p == n) (names c);
  all = system { programs.lares.enable = true; };
  less = system { programs.lares.enable = true; programs.lares.without = [ "bridge" ]; services.gnome.gnome-keyring.enable = true; };
  tlp = system { programs.lares.enable = true; services.tlp.enable = true; };
  none = system { };
  want = what: ok: if ok then true else throw "nix_module: ${what}";
in
{
  drv = builtins.all (p: builtins.isString p.drvPath) all.environment.systemPackages;
  programs = want "a program is not there" (builtins.all (has all) [ "quickshell" "hyprland" "hypridle" "hyprlock" "scrcpy" ]);
  python = want "python has not its modules" (builtins.any (n: builtins.match "python3-.*-env" n != null) (names all));
  multimedia = want "Qt's multimedia module is not where Quickshell looks" (all.environment.variables ? NIXPKGS_QT6_QML_IMPORT_PATH);
  lock = want "the lock has no password service" (all.security.pam.services ? lares-lock && all.security.pam.services.lares-lock.unixAuth);
  keyring = want "the keyring is not opened by the lock" (less.security.pam.services.lares-lock.enableGnomeKeyring && !all.security.pam.services.lares-lock.enableGnomeKeyring);
  without = want "a part that is left out is there" (!(has less "scrcpy") && !(less.environment.variables ? NIXPKGS_QT6_QML_IMPORT_PATH) && has less "quickshell");
  profiles = want "nobody keeps the power profiles, or two do" (all.services.power-profiles-daemon.enable && !tlp.services.power-profiles-daemon.enable);
  off = want "it does something when it is not enabled" (!(has none "quickshell") && !(none.security.pam.services ? lares-lock));
}
