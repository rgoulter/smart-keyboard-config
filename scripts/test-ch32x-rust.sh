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
mkdir -p "$keymap_engine" bin keymaps/{ortho-4x12,ortho-4x12-basic,split_3x5+3,ansi-66-rgoulter,ansi-66-extend,ortho-5x15,ortho-5x12}
touch keymaps/{ortho-4x12,ortho-4x12-basic,split_3x5+3,ansi-66-rgoulter,ansi-66-extend,ortho-5x15,ortho-5x12}/keymap.ncl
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

# act: build the six catalog variants with their real Makefile mappings.
expected="ch32x-48 $tmp/keymaps/ortho-4x12/keymap.ncl
ch32x-48/rev2025.2 $tmp/keymaps/ortho-4x12/keymap.ncl
ch32x-48 $tmp/keymaps/ortho-4x12-basic/keymap.ncl
ch32x-60-improved $tmp/keymaps/ansi-66-rgoulter/keymap.ncl
ch32x-60-improved $tmp/keymaps/ansi-66-extend/keymap.ncl
ch32x-75 $tmp/keymaps/ortho-5x15/keymap.ncl"
printf '%s\n' "$expected" > expected.log

rev1=firmware-ch32x_48-rgoulter.hex
rev2=firmware-ch32x_48-rev2025_2-rgoulter.hex
basic=firmware-ch32x_48-basic.hex
ansi=firmware-ch32x_60_improved-rgoulter.hex
extend=firmware-ch32x_60_improved-extend.hex
ortho=firmware-ch32x_75-rgoulter.hex
artifacts=("$rev1" "$rev2" "$basic" "$ansi" "$extend" "$ortho")
build_artifact "${artifacts[@]}"

# assert: correct boards, absolute keymap paths, and HEX conversion request.
cat "${artifacts[@]}" > actual.log
cmp expected.log actual.log
cmp expected.log "$BUILD_LOG"
test "$(wc -l < "$CONVERSION_LOG")" -eq 6

# Unchanged pins do not rebuild. Advancing either pin invalidates the artifact.
sleep 1
build_artifact "${artifacts[@]}"
test "$(wc -l < "$BUILD_LOG")" -eq 6
commit "$firmware" next
build_artifact "$rev1"
test "$(wc -l < "$BUILD_LOG")" -eq 7

sleep 1
commit "$keymap_engine" next
build_artifact "$rev1"
test "$(wc -l < "$BUILD_LOG")" -eq 8

# An imported keymap is also a prerequisite, and force-rebuild still works.
sleep 1
touch keymaps/split_3x5+3/keymap.ncl
build_artifact "$rev1"
test "$(wc -l < "$BUILD_LOG")" -eq 9
build_artifact -B "$rev1"
test "$(wc -l < "$BUILD_LOG")" -eq 10

build_artifact "$ortho"
test "$(wc -l < "$BUILD_LOG")" -eq 11
sleep 1
touch keymaps/ortho-5x12/keymap.ncl
build_artifact "$ortho"
test "$(wc -l < "$BUILD_LOG")" -eq 12

echo "PASS: Rust CH32X catalog builds and tracks keymap and firmware changes"
