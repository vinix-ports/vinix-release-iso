#!/usr/bin/env bash
set -euo pipefail

arch="$1"
assembler="$2"
case "$arch" in
  x86_64) image_arch=amd64; firmware=BOOTX64.EFI ;;
  aarch64) image_arch=arm64; firmware=BOOTAA64.EFI ;;
  *) exit 2 ;;
esac
[[ "$(uname -m)" == "$arch" ]]
[[ "$VINIX_ISO_TAG" =~ ^iso-[0-9][a-zA-Z0-9._-]*$ ]]

work="$RUNNER_TEMP/iso-build"
out="$RUNNER_TEMP/iso-assets"
client="$work/client"
repo="$work/repo/$arch"
mkdir -p "$work/bin" "$repo" "$out"
tar --zstd -C "$work" -xf "$RUNNER_TEMP/host-tools/vinix-host-tools-ubuntu-24.04-$arch.tar.zst"
export PATH="$work/bin:$work/v:$PATH"
export VFLAGS='-gc none' V="$work/v/v"
v -cc gcc -o "$work/bin/feed" tests/feed.v
v -cc gcc -o "$work/bin/installed-root" tests/installed-root.v
v -cc gcc -o "$work/bin/stage-image" tools/stage-image.v

base="https://vinix.divio.city"
pin=43AAC57E329A02F244CCF5183EA5049413CA8DCE
feed trust "$work/trust" ports/vinix-keyring/vinix-release.asc "$pin"
download() {
  curl -fsSL --proto '=https' --proto-redir '=https' --retry 3 --max-time 120 \
    -o "$repo/$1" "$base/$arch/$1"
}
for file in vinix.db vinix.db.sig vinix.files vinix.files.sig; do download "$file"; done
feed install-https "$work/trust" "$base" "$arch" "$client" --fakeroot vinix-release-desktop
cmp "$repo/vinix.db" "$client/db/sync/vinix.db" ||
  { echo 'The live feed changed during installation. Re-run with a consistent index.' >&2; exit 1; }

for package in vinix-release-desktop vinix-desktop vinix-kernel limine; do
  version=$(awk -F '\t' -v package="$package" '$1 == package {print $3}' index.tsv)
  [[ -n "$version" && -s "$client/db/local/$package-$version/desc" ]]
  if [[ "$package" == vinix-kernel || "$package" == limine ]]; then
    file="$package-$version-$arch.pkg.tar.zst"
    cp -- "$client/cache/$file" "$repo/$file"
    download "$file.sig"
  fi
done
[[ ! -e "$client/root/usr/bin/gcc" ]]
if compgen -G "$client/db/local/gcc-[0-9]*" >/dev/null ||
   compgen -G "$client/db/local/build-base-*" >/dev/null; then
  echo 'The default desktop profile pulled in GCC.' >&2
  exit 1
fi

stage-image "$arch" "$client" "$work/repo" "$work/prepared" "$(command -v installed-root)" "$pin" \
  --packaged-boot --online-only --initramfs-only --release "$VINIX_ISO_TAG"
tar -tf "$work/prepared/initramfs.tar" > "$work/initramfs.list"
if grep -E '^\./var/lib/vinix/repository/|\.pkg\.tar\.(zst|xz|gz)$' "$work/initramfs.list"; then
  echo 'The default desktop image contains offline package archives.' >&2
  exit 1
fi
boot="$client/root/usr/lib/vinix/boot"
[[ -x "$client/root/usr/libexec/vinix-boot-update" &&
   -f "$client/root/usr/share/libalpm/hooks/90-vinix-boot-update.hook" ]] ||
  { echo 'The selected kernel package has no installed-disk updater.' >&2; exit 1; }
iso="$out/vinix-$image_arch.iso"
export VINIX_LIMINE_DIR="$boot/limine"
if [[ "$arch" == x86_64 ]]; then
  VINIX_AMD64_ISO_BUILD_DIR="$work/assemble" VINIX_AMD64_KERNEL="$boot/vinix" \
    VINIX_AMD64_INITRAMFS="$work/prepared/initramfs.tar" VINIX_AMD64_ISO="$iso" \
    "$assembler/build-support/build-amd64-iso.sh"
else
  VINIX_AARCH64_ISO_BUILD_DIR="$work/assemble" VINIX_AARCH64_KERNEL="$boot/vinix" \
    VINIX_AARCH64_INITRAMFS="$work/prepared/initramfs.tar" VINIX_AARCH64_ISO="$iso" \
    "$assembler/build-support/build-aarch64-iso.sh"
fi
xorriso -osirrox on -indev "$iso" \
  -extract /boot/vinix "$work/iso-kernel" -extract "/EFI/BOOT/$firmware" "$work/iso-loader" \
  -extract /boot/install-disk.gz "$work/install-disk.gz"
cmp "$work/iso-kernel" "$boot/vinix"
cmp "$work/iso-loader" "$boot/limine/$firmware"

gzip -dc -- "$work/install-disk.gz" > "$work/install-disk.raw"
esp="$work/install-disk.raw@@2097152"
mtype -i "$esp" ::/limine.conf > "$work/installed-limine.conf"
grep -Fxq '# Vinix boot slots v1' "$work/installed-limine.conf"
grep -Fxq 'default_entry: 1' "$work/installed-limine.conf"
mcopy -i "$esp" ::/boot/vinix-a "$work/installed-kernel"
cmp -n "$(stat -c '%s' "$boot/vinix")" "$boot/vinix" "$work/installed-kernel"

{
  printf 'package\tversion\n'
  awk '/^%NAME%$/ {getline; name=$0} /^%VERSION%$/ {getline; print name "\t" $0}' \
    "$client"/db/local/*/desc | LC_ALL=C sort
} > "$out/packages-$image_arch.tsv"
printf 'ports_commit=%s\nassembler_commit=%s\nindex_sha256=%s\n' \
  "$(git rev-parse HEAD)" "$(git -C "$assembler" rev-parse HEAD)" "$(sha256sum "$repo/vinix.db" | cut -d ' ' -f1)" \
  > "$out/build-$image_arch.txt"
(cd "$out" && sha256sum -- "vinix-$image_arch.iso" "packages-$image_arch.tsv" "build-$image_arch.txt" > SHA256SUMS)
