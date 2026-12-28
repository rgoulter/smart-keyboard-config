#!/usr/bin/env bash
# Verify that advancing a dependency branch invalidates its firmware stamp,
# while an unchanged revision leaves dependents untouched.
set -euo pipefail

cd "$(dirname "$0")/.."

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

dependency="$tmp/smart-keymap"
build="$tmp/build"
stamp="$build/smart-keymap.rev"
artifact="$tmp/artifact"
build_log="$tmp/build.log"

git init -q --separate-git-dir "$tmp/smart-keymap.git" "$dependency"
commit() {
    git -C "$dependency" -c user.name=Test -c user.email=test@example.invalid \
        commit -qm "$1" --allow-empty
}
commit initial

# Use the real stamp rule, with a lightweight stand-in for a firmware build.
cat > "$tmp/fixture.mk" <<'MAKE'
$(TEST_ARTIFACT): $(SMART_KEYMAP_REV)
	@cp "$<" "$@"
	@echo built >> "$(TEST_BUILD_LOG)"
MAKE
build_artifact() {
    make -s -f Makefile -f "$tmp/fixture.mk" \
        SMART_KEYMAP="$dependency" BUILD_DIR="$build" \
        TEST_ARTIFACT="$artifact" TEST_BUILD_LOG="$build_log" "$artifact"
}
fail() { echo "FAIL: $1" >&2; exit 1; }

build_artifact
first_revision="$(git -C "$dependency" rev-parse HEAD)"
[ "$(cat "$artifact")" = "$first_revision" ] || fail "initial revision not built"

# Wait past the filesystem timestamp resolution before checking for a no-op.
cp -p "$stamp" "$tmp/stamp-before"
sleep 1
build_artifact
[ ! "$stamp" -nt "$tmp/stamp-before" ] || fail "stamp changed without pin move"
[ "$(wc -l < "$build_log")" -eq 1 ] || fail "unchanged revision rebuilt artifact"

# HEAD remains a symbolic ref; moving the branch must still rebuild.
commit next
next_revision="$(git -C "$dependency" rev-parse HEAD)"
build_artifact
[ "$(cat "$stamp")" = "$next_revision" ] || fail "stamp missed branch advance"
[ "$(cat "$artifact")" = "$next_revision" ] || fail "artifact missed branch advance"
[ "$(wc -l < "$build_log")" -eq 2 ] || fail "expected exactly one rebuild"

echo "PASS: smart-keymap revision stamp tracks branch advances and avoids redundant rebuilds"
