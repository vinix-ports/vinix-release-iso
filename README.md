# Vinix ISOs

Download signed x86_64 and AArch64 install images from this repository's releases.
The `vinix-iso` workflow in [vinix-ports](https://github.com/vinix-ports/vinix-ports)
assembles the images from the signed desktop packages. Each release includes
checksums, detached signatures, and both installed package lists.

The assembly sources here come from Vinix revision
`b62f6117e65312e709f53c4edff77992937735a7`. The workflow pins this checkout
and supplies the installed kernel and Limine files to the architecture-specific
assemblers.
