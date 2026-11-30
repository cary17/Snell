#!/usr/bin/env bash
set -euo pipefail

root=${SNELL_SYNC_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}
notes_url=${SNELL_RELEASE_NOTES_URL:-https://kb.nssurge.com/surge-knowledge-base/release-notes/snell.md}
base_url=${SNELL_DOWNLOAD_BASE_URL:-https://dl.nssurge.com/snell}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

cd "$root"
mkdir -p Version

notes="$tmp/releases.md"
curl -fsSL --connect-timeout 15 --max-time 90 --retry 3 --retry-delay 5 "$notes_url" -o "$notes"

pairs="$tmp/version-arches"
if ! grep -oE 'snell-server-v[0-9]+\.[0-9]+\.[0-9]+-linux-(amd64|i386|aarch64|armv7l)\.zip' "$notes" > "$tmp/official-files"; then
    echo "No stable Linux archives found in the official release notes." >&2
    exit 1
fi
{
    sed -E 's/^snell-server-(v[0-9.]+)-linux-([^.]+)\.zip$/\1 \2/' "$tmp/official-files"
    find Version -mindepth 2 -maxdepth 2 -type f -printf '%P\n' \
        | sed -nE 's#^(v[0-9]+\.[0-9]+\.[0-9]+)/snell-server-\1-linux-(amd64|i386|aarch64|armv7l)\.zip$#\1 \2#p'
} | sort -u > "$pairs"

validate_archive() {
    local archive=$1 arch=$2 file=$3 extract_dir entries machine class
    entries=$(unzip -Z1 "$archive") || return 1
    [ "$entries" = snell-server ] || { echo "Unexpected ZIP contents: $file" >&2; return 1; }
    extract_dir="$tmp/extract-$arch"
    rm -rf "$extract_dir" || return 1
    mkdir -p "$extract_dir" || return 1
    unzip -q "$archive" -d "$extract_dir" || return 1
    [ -x "$extract_dir/snell-server" ] || { echo "Non-executable binary: $file" >&2; return 1; }
    machine=$(LC_ALL=C readelf -h "$extract_dir/snell-server" | awk -F: '/Machine:/ {sub(/^[[:space:]]+/, "", $2); print $2}') || return 1
    class=$(LC_ALL=C readelf -h "$extract_dir/snell-server" | awk -F: '/Class:/ {sub(/^[[:space:]]+/, "", $2); print $2}') || return 1
    case "$arch:$class:$machine" in
        amd64:ELF64:*X86-64*|i386:ELF32:*Intel*80386*|aarch64:ELF64:*AArch64*|armv7l:ELF32:*ARM*) ;;
        *) echo "Architecture mismatch for $file: $class $machine" >&2; return 1 ;;
    esac
}

changed=0
while IFS= read -r version; do
    mapfile -t arches < <(awk -v version="$version" '$1 == version {print $2}' "$pairs")
    version_tmp="$tmp/$version"
    mkdir -p "$version_tmp"

    for arch in "${arches[@]}"; do
        file="snell-server-${version}-linux-${arch}.zip"
        archive="$version_tmp/$file"
        destination="Version/$version/$file"
        if ! grep -Fxq -- "$file" "$tmp/official-files"; then
            archive="$destination"
        elif ! curl -fsSL --connect-timeout 15 --max-time 120 --retry 3 --retry-delay 5 \
            "$base_url/$file" -o "$archive"; then
            if [ ! -f "$destination" ]; then
                echo "Failed to download expected official archive: $file" >&2
                exit 1
            fi
            rm -f "$archive"
            echo "Official download failed; using repository archive: $file" >&2
            archive="$destination"
        fi
        if ! validate_archive "$archive" "$arch" "$file"; then
            echo "Failed to validate archive: $archive" >&2
            exit 1
        fi
    done

    mkdir -p "Version/${version}"
    for arch in "${arches[@]}"; do
        file="snell-server-${version}-linux-${arch}.zip"
        archive="$version_tmp/$file"
        [ -f "$archive" ] || continue
        destination="Version/$version/$file"
        if cmp -s "$archive" "$destination"; then continue; fi
        official_sha=$(sha256sum "$archive" | cut -d' ' -f1)
        staging="$destination.tmp.$$"
        install -m 0644 "$archive" "$staging"
        mv -f "$staging" "$destination"
        echo "Updated: $destination ($official_sha)"
        changed=1
    done
done < <(cut -d' ' -f1 "$pairs" | sort -Vu)

printf 'changed=%s\n' "$changed"
if [ -n "${GITHUB_OUTPUT:-}" ]; then
    printf 'changed=%s\n' "$changed" >> "$GITHUB_OUTPUT"
fi
