# shellcheck shell=bash disable=SC2154
# Sourced by image.sh ($d, $t with the modules, $C, disk): NixOS builds itself, from nixos.nix, in a container of the image distros.sh keeps.
# What was fetched stays in the docker volume lares-distros-nix, so that a second time costs little; `distros.sh clean` leaves it: docker volume rm lares-distros-nix.
docker volume create --label lares-distros=volume lares-distros-nix > /dev/null          # (empty at first: docker fills it with the image's own /nix)
c=$(docker run -d --init --label lares-distros=login --entrypoint "" -v lares-distros-nix:/nix lares-distros:nixos sleep infinity)
docker exec "$c" mkdir -p /lares/tools/shell /lares/tools/dev
docker cp -q nix "$c:/lares/nix"
docker cp -q tools/shell/needs.tsv "$c:/lares/tools/shell/"
docker cp -q tools/dev/login_vm "$c:/lares/tools/dev/"
top=$(docker exec "$c" nix-build --no-out-link /lares/tools/dev/login_vm/nixos.nix)
echo "$top/init" > "$C/$d.init"
# the disk: the closure, the modules, and the folders a system starts with
docker exec -i "$c" sh -s "$top" <<'I'
set -e
mkdir -p /disk/nix/store /disk/nix/var/nix/profiles /disk/etc /disk/proc /disk/sys /disk/dev /disk/run /disk/tmp /disk/root /disk/home /disk/var /disk/sbin
ln -sfn "$1" /disk/nix/var/nix/profiles/system
ln -sfn "$1/init" /disk/sbin/init
touch /disk/etc/NIXOS
nix-store -qR "$1" > /closure
I
docker cp -q "$t/usr" "$c:/disk/"
docker exec "$c" sh -c 'cat /closure | sed s,^/,, > /list; tar -C / -cf - -T /list' > "$t/store.tar"
docker exec "$c" tar -C /disk -cf - . > "$t/root.tar"
bsdtar -cf - --format=pax "@$t/root.tar" "@$t/store.tar" | disk
