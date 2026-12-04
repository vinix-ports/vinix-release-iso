#!/usr/bin/env bash
set -euo pipefail

[[ "$VINIX_ISO_TAG" =~ ^iso-[0-9][a-zA-Z0-9._-]*$ ]]
[[ "${1:-}" == --whats-new=* ]]
reviewed_notes="${1#--whats-new=}"
ports="$GITHUB_WORKSPACE/vinix-ports"
repo="$VINIX_ISO_REPO"
tag="$VINIX_ISO_TAG"
stage="$RUNNER_TEMP/iso-release"
mkdir "$stage"
cd "$stage"

files=()
for pair in x86_64:amd64 aarch64:arm64; do
  arch="${pair%:*}"
  image_arch="${pair#*:}"
  source="$RUNNER_TEMP/iso-download/$arch"
  assets=("vinix-$image_arch.iso" "packages-$image_arch.tsv" "build-$image_arch.txt")
  (cd "$source" && cmp SHA256SUMS <(sha256sum -- "${assets[@]}"))
  grep -Fxq "ports_commit=$VINIX_PORTS_SHA" "$source/build-$image_arch.txt"
  grep -Fxq "assembler_commit=$VINIX_ISO_ASSEMBLER" "$source/build-$image_arch.txt"
  grep -Fxq "profile=$VINIX_ISO_PROFILE" "$source/build-$image_arch.txt"
  for file in "${assets[@]}"; do cp -- "$source/$file" .; done
  files+=("${assets[@]}")
done
for package in "$VINIX_ISO_ROOT_PACKAGE" vinix-desktop vinix-kernel limine; do
  amd64=$(awk -F '\t' -v package="$package" '$1 == package {print $2}' packages-amd64.tsv)
  arm64=$(awk -F '\t' -v package="$package" '$1 == package {print $2}' packages-arm64.tsv)
  [[ -n "$amd64" && "$amd64" == "$arm64" ]]
done

releases() {
  gh api "repos/$repo/releases?per_page=100" --paginate --slurp
}
releases > releases.json
previous=$(jq -r '[.[][] | select(.draft == false and .prerelease == false)] |
  max_by(.published_at) | .tag_name // "iso-2026-11-28"' releases.json)
[[ "$(head -n 1 "$reviewed_notes")" == "## What's new since $previous" ]]
grep -q '^### ' "$reviewed_notes"
previous_sha=$(jq -r --arg previous "$previous" '.[][] | select(.tag_name == $previous) | .body' releases.json |
  sed -n 's/^Ports commit: \([a-f0-9]\{40\}\)$/\1/p')
if [[ -n "$previous_sha" ]]; then
  git -C "$ports" merge-base --is-ancestor "$previous_sha" "$VINIX_PORTS_SHA"
  git -C "$ports" log --oneline "$previous_sha..$VINIX_PORTS_SHA"
fi

{
  cat "$reviewed_notes"
  printf '\n\nPorts commit: %s\nISO assembler commit: %s\n\n' "$VINIX_PORTS_SHA" "$VINIX_ISO_ASSEMBLER"
  if [[ -n "$previous_sha" ]]; then
    printf '[Full source comparison with %s](https://github.com/vinix-ports/vinix-ports/compare/%s...%s)\n' \
      "$previous" "$previous_sha" "$VINIX_PORTS_SHA"
  else
    printf '[Previous Vinix ISO release](https://github.com/vlang/vinix/releases/tag/%s) · [Vinix ports source](https://github.com/vinix-ports/vinix-ports/tree/%s)\n' \
      "$previous" "$VINIX_PORTS_SHA"
  fi
} > release-notes.md

sha256sum -- "${files[@]}" > SHA256SUMS
files+=(SHA256SUMS)
draft() {
  releases | jq -e --arg tag "$tag" '
    [.[][] | select(.tag_name == $tag)] |
    if length <= 1 then .[0] // {} else error("duplicate ISO release") end'
}
draft > current.json
if [[ -n "$(jq -r '.id // empty' current.json)" ]]; then
  jq -e --rawfile notes release-notes.md '
    .draft and (.body | rtrimstr("\n")) == ($notes | rtrimstr("\n"))' current.json >/dev/null
  for file in "${files[@]}"; do
    if jq -e --arg name "$file.sig" 'any(.assets[]; .name == $name)' current.json >/dev/null; then
      gh release download "$tag" -R "$repo" --pattern "$file.sig"
    fi
  done
else
  gh release create "$tag" -R "$repo" --draft --target "$VINIX_ISO_ASSEMBLER" \
    --title "Vinix $tag" --notes-file release-notes.md
  draft > current.json
fi
GITHUB_WORKSPACE="$ports" bash "$ports/.github/workflows/sign-release-assets.sh" "${files[@]}"
payload=("${files[@]}" "${files[@]/%/.sig}")

for file in "${payload[@]}"; do
  digest="sha256:$(sha256sum -- "$file" | cut -d ' ' -f1)"
  remote=$(jq -r --arg name "$file" '.assets[]? | select(.name == $name) | .digest // "missing"' current.json)
  if [[ -z "$remote" ]]; then
    gh release upload "$tag" -R "$repo" "$file"
  else
    [[ "$remote" == "$digest" ]]
  fi
done
draft > current.json
jq -e --argjson count "${#payload[@]}" '.draft and (.assets | length == $count)' current.json >/dev/null
for file in "${payload[@]}"; do
  digest="sha256:$(sha256sum -- "$file" | cut -d ' ' -f1)"
  jq -e --arg name "$file" --arg digest "$digest" \
    'any(.assets[]; .name == $name and .state == "uploaded" and .digest == $digest)' current.json >/dev/null
done
if ! gh api "repos/$repo/git/matching-refs/tags/$tag" |
  jq -e --arg ref "refs/tags/$tag" 'any(.[]; .ref == $ref)' >/dev/null; then
  gh api --method POST "repos/$repo/git/refs" -f ref="refs/tags/$tag" -f sha="$VINIX_ISO_ASSEMBLER" >/dev/null
fi
[[ "$(gh api "repos/$repo/commits/$tag" --jq .sha)" == "$VINIX_ISO_ASSEMBLER" ]]
gh release edit "$tag" -R "$repo" --draft=false --latest=true
