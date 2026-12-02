# Vinix ISOs

Download signed x86_64 and AArch64 install images from this repository's releases.
The [vinix-iso workflow](https://github.com/vinix-ports/vinix-release-iso/actions/workflows/vinix-iso.yml)
installs the binary desktop profile from the signed Vinix ports feed.
Each release includes checksums, detached signatures, and both installed
package lists.

The assembly sources here come from Vinix revision
`b62f6117e65312e709f53c4edff77992937735a7`, with the installed boot-slot
template from `f9f50c8b6842aaa7bbc91b05f441aad3768c75e2`. Both builders use
the same ports revision and assemble from the installed kernel and Limine
packages.

## Run a build

Open **Actions → vinix-iso → Run workflow** on `main`. Enter a tag such as
`iso-2026-12-02`. A build with **publish** off uploads both ISOs as workflow
artifacts.

For publishing, save the reviewed Markdown to `whats-new.md`. Start with
`## What's new since <previous tag>`, then group the changes under `###`
headings. For the first release here, use the upstream baseline
`iso-2026-11-28`.

```sh
gh workflow run vinix-iso.yml -R vinix-ports/vinix-release-iso --ref main \
  -f tag=iso-2026-12-02 -F publish=true -F whats_new=@whats-new.md
```

The publish job uses the `release-signing` environment and verifies every
release asset before making the draft public.
