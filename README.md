# Vinix ISOs

Download `vinix-amd64.iso` for x86_64 or `vinix-arm64.iso` for AArch64.
Published releases include signatures, checksums, and package manifests.
Preview images are under **Artifacts** in successful workflow runs. Choose
`vinix-iso-x86_64` or `vinix-iso-aarch64` and extract the ZIP.
[Releases](https://github.com/vinix-ports/vinix-release-iso/releases) ·
[Preview builds](https://github.com/vinix-ports/vinix-release-iso/actions/workflows/vinix-iso.yml?query=is%3Asuccess)

## Verify a download

For a published ISO, download its matching `.sig` and the Vinix release
certificate. Run these commands in the download directory and set `iso` to
the file you chose. Compare the certificate fingerprint with
`43AAC57E329A02F244CCF5183EA5049413CA8DCE` before verifying the image.
[Vinix release certificate](https://github.com/vinix-ports/vinix-ports/blob/main/ports/vinix-keyring/vinix-release.asc)

```sh
iso=vinix-amd64.iso
gpg --show-keys --fingerprint vinix-release.asc
gpg --dearmor --output vinix-release.gpg vinix-release.asc
gpgv --keyring ./vinix-release.gpg "$iso.sig" "$iso"
```

For a preview, run `sha256sum -c SHA256SUMS` in the extracted artifact
directory.
