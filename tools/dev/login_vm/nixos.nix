# The NixOS of tools/dev/login_vm.sh: the module Lares ships (nix/), a login screen, a user. What the test does not look at stays away: it is a gigabyte.
(import <nixpkgs/nixos> { configuration = { lib, pkgs, ... }: {
  imports = [ ../../../nix ];
  programs.lares.enable = true;
  programs.lares.without = [ "bridge" "chat and wiki" "casting to a TV" "player" "screenshots" "network" "sound" "icons" "weather" "picker" "wallpaper" "clipboard" "brightness" "folders" ];
  services.displayManager.sddm.enable = true;
  services.xserver.enable = true;
  hardware.graphics.enable = true;
  users.users.newcomer = { isNormalUser = true; uid = 1000; password = "lares-test"; extraGroups = [ "wheel" ]; };

  # the disk, the kernel and the first steps of the start are the runner's (image.sh)
  fileSystems."/" = { device = "/dev/vda"; fsType = "ext4"; };
  boot.kernel.enable = false; boot.initrd.enable = false; boot.loader.grub.enable = false; boot.modprobeConfig.enable = true;
  system.systemBuilderCommands = "ln -s /usr $out/kernel-modules";       # (the runner lays them in /usr/lib/modules)
  systemd.services.test-ear = {      # the test's own: a root shell on the serial line
    wantedBy = [ "multi-user.target" ]; after = [ "systemd-user-sessions.service" ];
    environment = { PS1 = ""; HOME = "/root"; TERM = "dumb"; };
    path = [ "/run/current-system/sw" ];
    serviceConfig = { ExecStart = "${pkgs.bash}/bin/bash --norc --noprofile"; StandardInput = "tty"; StandardOutput = "tty"; StandardError = "tty"; TTYPath = "/dev/ttyS0"; Restart = "always"; };
  };
  systemd.services."serial-getty@ttyS0".enable = false;
  networking.hostName = "lares-login-vm"; networking.useDHCP = false; networking.firewall.enable = false;
  fonts.packages = lib.mkForce [ pkgs.dejavu_fonts ];
  services.speechd.enable = false; services.udisks2.enable = false; documentation.enable = false; programs.nano.enable = false; boot.bcache.enable = false;
  environment.defaultPackages = [ ]; xdg.portal.enable = lib.mkForce false;
  system.stateVersion = "26.11";
}; }).config.system.build.toplevel
