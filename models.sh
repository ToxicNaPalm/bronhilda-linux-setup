#!/usr/bin/env bash
# Downloads public AI models, straight from their publisher's page.
#
#   ./models.sh                   list the models and where they come from
#   ./models.sh glimmer           download one
#   DRY_RUN=1 ./models.sh glimmer show the links and checksums, download nothing
#
# Rules for this file:
#   - Only public models that anyone can download without an account.
#   - Each link is pinned to one exact version, so it cannot change later.
#   - Each file must match the SHA256 its publisher shows on the same page.
#   - Nothing comes from the Windows drive, and no personal files, LoRAs or
#     private links belong here.
#
# To check a checksum yourself: open the publisher's page, click the file, and
# compare the SHA256 shown there.
set -euo pipefail

DRY_RUN="${DRY_RUN:-0}"
MODEL_DIR="${MODEL_DIR:-$HOME/models}"

die() { printf '\nSTOPPED: %s\n' "$*" >&2; exit 1; }

# One line per file: repository | exact version | file | bytes | SHA256
files_for() {
  case "$1" in
    glimmer) cat <<'LIST'
unsloth/Muse-Glimmer-1.5-30B-GGUF|3fd47b689ebdc2e160b537717cae869a85e1811a|Muse-Glimmer-1.5-30B-UD-Q4_K_XL.gguf|15686273120|638bff03d01a73b9a6efb869f8044e629f42664e947d1fc41956cdc192d584fa
unsloth/Muse-Glimmer-1.5-30B-GGUF|3fd47b689ebdc2e160b537717cae869a85e1811a|dflash-Muse-Glimmer-1.5-30B-Q4_K_M.gguf|1883987232|06617fd223cfaaa9ced6eb06d926a63e28b91f3ddfe9601de39933203f0e4be9
unsloth/Muse-Glimmer-1.5-30B-GGUF|3fd47b689ebdc2e160b537717cae869a85e1811a|mmproj-Muse-Glimmer-1.5-30B-Q8_0.gguf|2055298080|c4710bf65bd1434e801932207a8912944b0b00153c748949fd76b266f7e5eb48
LIST
      ;;
    qwen4) cat <<'LIST'
unsloth/Qwen4-35B-A3B-GGUF|e1bd2361e113c6445bcacb4f1f9c8b99e46a2dda|UD-Q3_K_XL/Qwen4-35B-A3B-UD-Q3_K_XL-00001-of-00002.gguf|19360743520|00a6fed8ad4548162940ba7e112ab9150f416fd452da5b78394bfc043aa9b5be
unsloth/Qwen4-35B-A3B-GGUF|e1bd2361e113c6445bcacb4f1f9c8b99e46a2dda|UD-Q3_K_XL/Qwen4-35B-A3B-UD-Q3_K_XL-00002-of-00002.gguf|11520258240|419b93856e79a6f2338160d98d3b6b75042c57786af92c3010405b7b808dc4b4
unsloth/Qwen4-35B-A3B-GGUF|e1bd2361e113c6445bcacb4f1f9c8b99e46a2dda|mmproj-F16.gguf|899283200|3805de49141d2695d7d399ec67766b9f9d9b5f7b00050c1f3e78b3793be77ac6
LIST
      ;;
    *) die "Unknown model: $1" ;;
  esac
}

matches() { [[ "$(sha256sum "$1" | cut -d' ' -f1)" == "$2" ]]; }

# A file keeps the ending .unchecked until its checksum matches.
fetch() {
  local repo="$1" version="$2" file="$3" sha="$4" dir="$5"
  local url="https://huggingface.co/$repo/resolve/$version/$file"
  local dest
  dest="$dir/$(basename "$file")"
  printf '\n%s\n  from   %s\n  SHA256 %s\n' "$(basename "$file")" "$url" "$sha"
  [[ "$DRY_RUN" != 1 ]] || return 0
  if [[ -e "$dest" ]]; then
    matches "$dest" "$sha" || die "$dest exists but does not match. Not overwriting it."
    echo "  already here, and it matches"
    return 0
  fi
  mkdir -p "$dir"
  curl -fL --proto '=https' --proto-redir '=https' --retry 3 -C - \
    -o "$dest.unchecked" "$url"
  matches "$dest.unchecked" "$sha" \
    || die "Checksum does not match. Do not use or rename $dest.unchecked"
  mv "$dest.unchecked" "$dest"
  echo "  downloaded, and it matches"
}

main() {
  if [[ $# -ne 1 ]]; then
    cat <<'TXT'
  ./models.sh glimmer   Glimmer 1.5 30B with drafter and vision, 19.6 GB
                        https://huggingface.co/unsloth/Muse-Glimmer-1.5-30B-GGUF
  ./models.sh qwen4     Qwen 4 35B with vision, 31.8 GB
                        https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF
TXT
    return 0
  fi
  local list total free reply repo version file size sha
  list="$(files_for "$1")"
  total="$(awk -F'|' '{t+=$4} END{printf "%d", t/1e9+1}' <<< "$list")"
  if [[ "$DRY_RUN" != 1 ]]; then
    free="$(df -P -B1000000000 "$HOME" | awk 'NR==2{print $4}')"
    (( free > total + 20 )) || die "Needs $total GB plus some room. Only $free GB is free."
    read -r -p "Download about $total GB to $MODEL_DIR/$1? Type yes to continue: " reply
    [[ "$reply" == yes ]] || die "Nothing was downloaded."
  fi
  while IFS='|' read -r repo version file size sha; do
    fetch "$repo" "$version" "$file" "$sha" "$MODEL_DIR/$1"
  done <<< "$list"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then main "$@"; fi
