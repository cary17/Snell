#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
version=v6.0.0
arches=(amd64 i386 aarch64 armv7l)

# Keep the payload intact: only the stored CRC fields are corrupted.
python3 -I - "$tmp" "$version" <<'PY'
import pathlib
import shutil
import struct
import sys
import zipfile
import zlib

root = pathlib.Path(sys.argv[1])
version = sys.argv[2]
arches = ("amd64", "i386", "aarch64", "armv7l")
payload = pathlib.Path("/bin/true").read_bytes()
actual_crc = zlib.crc32(payload)
assert payload.startswith(b"\x7fELF")

for variant in ("valid", "existing"):
    directory = root / variant
    directory.mkdir()
    for arch in arches:
        info = zipfile.ZipInfo("snell-server")
        info.compress_type = zipfile.ZIP_STORED
        info.create_system = 3
        info.external_attr = 0o100755 << 16
        path = directory / f"snell-server-{version}-linux-{arch}.zip"
        with zipfile.ZipFile(path, "w") as archive:
            archive.writestr(info, payload)
            if variant == "existing":
                archive.comment = b"existing archive must remain unchanged"

directory = root / "bad-armv7l"
shutil.copytree(root / "valid", directory)
path = directory / f"snell-server-{version}-linux-armv7l.zip"
data = bytearray(path.read_bytes())
central_offset = data.index(b"PK\x01\x02")
struct.pack_into("<I", data, 14, actual_crc ^ 1)
struct.pack_into("<I", data, central_offset + 16, actual_crc ^ 1)
path.write_bytes(data)

shutil.copytree(root / "valid", root / "missing")
(root / "missing" / f"snell-server-{version}-linux-armv7l.zip").unlink()
(root / "releases.md").write_text("\n".join(
    [f"snell-server-{version}-linux-{arch}.zip" for arch in arches]
    + ["snell-server-v6.0.0rc2-linux-amd64.zip"]) + "\n")
(root / "three-arches.md").write_text("\n".join(
    f"snell-server-{version}-linux-{arch}.zip" for arch in arches if arch != "armv7l") + "\n")
PY

# Validate real ELF headers before substituting the architecture fields.
READELF_BIN=$(command -v readelf)
export READELF_BIN
readelf() {
    "$READELF_BIN" "$@" >/dev/null || return 1
    case "$*" in
        *extract-amd64*) printf '  Class: ELF64\n  Machine: Advanced Micro Devices X86-64\n' ;;
        *extract-i386*) printf '  Class: ELF32\n  Machine: Intel 80386\n' ;;
        *extract-aarch64*) printf '  Class: ELF64\n  Machine: AArch64\n' ;;
        *extract-armv7l*) printf '  Class: ELF32\n  Machine: ARM\n' ;;
        *) return 1 ;;
    esac
}
export -f readelf

run_sync() {
    local source=$1 repository=$2 expected=$3 notes=${4:-releases.md}
    local output="$tmp/sync.log" github_output="$tmp/github-output" status=0
    : > "$github_output"
    SNELL_SYNC_ROOT="$repository" \
    SNELL_RELEASE_NOTES_URL="file://$tmp/$notes" \
    SNELL_DOWNLOAD_BASE_URL="file://$tmp/$source" \
    GITHUB_OUTPUT="$github_output" \
        bash "$root/scripts/sync-official-archives.sh" >"$output" 2>&1 || status=$?
    if [[ "$expected" == failure ]]; then
        [[ "$status" == 1 && ! -s "$github_output" ]]
        grep -Eq 'Failed to (download expected official archive|validate archive): .*armv7l\.zip' "$output"
    else
        if [[ "$status" != 0 ]]; then cat "$output" >&2; return 1; fi
        [[ "$(< "$github_output")" == "changed=$expected" ]]
    fi
    [[ ! -e "$repository/Version/v6.0.0rc2" ]]
}

# Missing or invalid downloads must not leave a partial new version.
for scenario in bad-armv7l missing; do
    repository="$tmp/repo-$scenario-new"
    mkdir -p "$repository"
    run_sync "$scenario" "$repository" failure
    [[ ! -e "$repository/Version/$version" ]]
    [[ -z "$(find "$repository/Version" -type f -print -quit)" ]]
done

repository="$tmp/repo-fallback"
destination="$repository/Version/$version"
arm_archive="snell-server-${version}-linux-armv7l.zip"
mkdir -p "$destination"
cp "$tmp/existing/"*.zip "$destination/"

# A corrupt successful download must not fall back, and a corrupt fallback must not pass.
run_sync bad-armv7l "$repository" failure
cmp "$tmp/existing/$arm_archive" "$destination/$arm_archive"
cp "$tmp/bad-armv7l/$arm_archive" "$destination/"
run_sync missing "$repository" failure
cmp "$tmp/bad-armv7l/$arm_archive" "$destination/$arm_archive"
for arch in amd64 i386 aarch64; do
    file="snell-server-${version}-linux-${arch}.zip"
    cmp "$tmp/existing/$file" "$destination/$file"
done

cp "$tmp/existing/$arm_archive" "$destination/"
run_sync missing "$repository" 1
for arch in amd64 i386 aarch64; do
    file="snell-server-${version}-linux-${arch}.zip"
    cmp "$tmp/valid/$file" "$destination/$file"
done
cmp "$tmp/existing/$arm_archive" "$destination/$arm_archive"

# An unlisted repository archive must stay untouched even if its URL serves a ZIP.
run_sync valid "$repository" 0 three-arches.md
cmp "$tmp/existing/$arm_archive" "$destination/$arm_archive"
[[ "$(find "$repository/Version" -type f | wc -l)" -eq 4 ]]

repository="$tmp/repo-valid"
mkdir -p "$repository/Version/$version"
cp "$tmp/existing/"*.zip "$repository/Version/$version/"
run_sync valid "$repository" 1
for arch in "${arches[@]}"; do
    file="snell-server-${version}-linux-${arch}.zip"
    cmp "$tmp/valid/$file" "$repository/Version/$version/$file"
done
run_sync valid "$repository" 0

repository="$tmp/repo-three-arches"
mkdir -p "$repository"
run_sync missing "$repository" 1 three-arches.md
[[ $(find "$repository/Version/$version" -type f | wc -l) -eq 3 ]]
for arch in amd64 i386 aarch64; do
    file="snell-server-${version}-linux-${arch}.zip"
    cmp "$tmp/missing/$file" "$repository/Version/$version/$file"
done
run_sync missing "$repository" 0 three-arches.md

printf 'Archive validation tests passed (CRC rejection, repository fallback, no partial update, three- and four-architecture sync).\n'
