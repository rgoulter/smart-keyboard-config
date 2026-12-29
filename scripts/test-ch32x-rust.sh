#!/usr/bin/env bash
# Exercise the Rust catalog recipes without building or flashing firmware.
set -euo pipefail

cd "$(dirname "$0")/.."
root="$PWD"
tmp="$(mktemp -d)"
tmp="$(cd "$tmp" && pwd -P)"
trap 'rm -rf "$tmp"' EXIT

# assemble: a config checkout and stand-ins for the two pinned repositories.
cd "$tmp"
firmware="$tmp/submodules/ch32x-keyboard-firmware"
keymap_engine="$firmware/submodules/smart-keymap"
mkdir -p "$keymap_engine" bin keymaps/{ortho-4x12,ortho-4x12-basic,split_3x5+3}
touch keymaps/{ortho-4x12,ortho-4x12-basic,split_3x5+3}/keymap.ncl
git init -q "$firmware"
git init -q "$keymap_engine"
commit() {
    git -C "$1" -c user.name=Test -c user.email=test@example.invalid \
        commit -qm "$2" --allow-empty
}
commit "$firmware" initial
commit "$keymap_engine" initial

# The stand-in writes the artifact in the published firmware's layout.
cat > bin/devenv <<'FAKE'
#!/usr/bin/env bash
set -euo pipefail
[[ "$*" == "shell -- just build $5 $6" && "$6" == /* ]]
board_id="${5//\//-}"
keymap_id="$(basename "$(dirname "$6")")"
mkdir -p target/flash
printf '%s %s\n' "$5" "$6" > "target/flash/$board_id-$keymap_id-hid.elf"
printf '%s %s\n' "$5" "$6" >> "$BUILD_LOG"
FAKE

# Verify the conversion request, not the objcopy implementation itself.
cat > bin/rust-objcopy <<'FAKE'
#!/usr/bin/env bash
set -euo pipefail
[[ "$1" == "-O" && "$2" == "ihex" ]]
printf 'converted\n' >> "$CONVERSION_LOG"
cp "$3" "$4"
FAKE

chmod +x bin/*
export BUILD_LOG="$tmp/build.log" CONVERSION_LOG="$tmp/conversion.log" PATH="$tmp/bin:$PATH"
build_artifact() {
    make -s -f "$root/Makefile" "$@"
}

# act: build the three catalog variants with their real Makefile mappings.
expected="ch32x-48 $tmp/keymaps/ortho-4x12/keymap.ncl
ch32x-48/rev2025.2 $tmp/keymaps/ortho-4x12/keymap.ncl
ch32x-48 $tmp/keymaps/ortho-4x12-basic/keymap.ncl"
printf '%s\n' "$expected" > expected.log

rev1=firmware-ch32x_48-rgoulter.hex
rev2=firmware-ch32x_48-rev2025_2-rgoulter.hex
basic=firmware-ch32x_48-basic.hex
build_artifact "$rev1" "$rev2" "$basic"

# assert: correct boards, absolute keymap paths, and HEX conversion request.
cat "$rev1" "$rev2" "$basic" > actual.log
cmp expected.log actual.log
cmp expected.log "$BUILD_LOG"
test "$(wc -l < "$CONVERSION_LOG")" -eq 3

# Unchanged pins do not rebuild. Advancing either pin invalidates the artifact.
sleep 1
build_artifact "$rev1" "$rev2" "$basic"
test "$(wc -l < "$BUILD_LOG")" -eq 3
commit "$firmware" next
build_artifact "$rev1"
test "$(wc -l < "$BUILD_LOG")" -eq 4

sleep 1
commit "$keymap_engine" next
build_artifact "$rev1"
test "$(wc -l < "$BUILD_LOG")" -eq 5

# An imported keymap is also a prerequisite, and force-rebuild still works.
sleep 1
touch keymaps/split_3x5+3/keymap.ncl
build_artifact "$rev1"
test "$(wc -l < "$BUILD_LOG")" -eq 6
build_artifact -B "$rev1"
test "$(wc -l < "$BUILD_LOG")" -eq 7

echo "PASS: Rust CH32X catalog builds and tracks keymap and firmware changes"
