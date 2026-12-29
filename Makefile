SMART_KEYMAP ?= $(abspath $(CURDIR)/submodules/smart-keymap)

FIRMWARE_CH32X ?= $(SMART_KEYMAP)/firmware/ch32x035-usb-device-compositekm-c
FIRMWARE_CH32X_RUST ?= $(abspath $(CURDIR)/submodules/ch32x-keyboard-firmware)
FIRMWARE_CH58X ?= $(SMART_KEYMAP)/firmware/ch58x-ble-hid-keyboard-c

BUILD_DIR := .build

# Track the smart-keymap submodule commit so firmware rebuilds after
# `git submodule update` (or a commit/checkout inside the submodule).
#
# Uncommitted edits inside the submodule are *not* tracked by this stamp —
# after local smart-keymap development, force a rebuild with `make -B <target>`
# or `just rebuild <name>`.
#
# Depending on the submodule directory itself is a bad idea: directory mtimes
# move for unrelated reasons (cd, git status, editor junk). Depending on git
# metadata files is no better: with the submodule on a branch, HEAD is a
# symref whose mtime never moves when the branch advances, so pin moves would
# go unnoticed. Instead the recipe runs on every invocation (via the .PHONY
# prerequisite) and the cmp below only touches the stamp when the recorded
# commit actually changed — so dependents rebuild solely on real pin moves,
# at the cost of one `git rev-parse` per make run.
SMART_KEYMAP_REV := $(BUILD_DIR)/smart-keymap.rev

$(SMART_KEYMAP_REV): force-smart-keymap-rev
	@mkdir -p $(dir $@)
	@git -C $(SMART_KEYMAP) rev-parse HEAD > $@.tmp
	@if ! cmp -s $@ $@.tmp 2>/dev/null; then mv $@.tmp $@; else rm -f $@.tmp; fi

.PHONY: force-smart-keymap-rev
force-smart-keymap-rev:

# Track both commits used by the Rust firmware build. Its own Smart Keymap
# pin is independent of the pin used by the C and RP2040 firmware.
CH32X_RUST_REV := $(BUILD_DIR)/ch32x-keyboard-firmware.rev

$(CH32X_RUST_REV): force-ch32x-rust-rev
	@mkdir -p $(dir $@)
	@test -e "$(FIRMWARE_CH32X_RUST)/.git" && test -e "$(FIRMWARE_CH32X_RUST)/submodules/smart-keymap/.git" || { echo 'Initialize ch32x-keyboard-firmware and its smart-keymap submodule (see README.MD)' >&2; exit 1; }
	@{ git -C "$(FIRMWARE_CH32X_RUST)" rev-parse HEAD && git -C "$(FIRMWARE_CH32X_RUST)/submodules/smart-keymap" rev-parse HEAD; } > $@.tmp
	@if ! cmp -s $@ $@.tmp 2>/dev/null; then mv $@.tmp $@; else rm -f $@.tmp; fi

.PHONY: force-ch32x-rust-rev
force-ch32x-rust-rev:

# ── CH32X (WCH USB composite, Rust) ──────────────────────────────────
# $(call ch32x_rust_firmware,artifact-stem,keymap.ncl,board-id)
# The firmware owns its board definitions and builds from an explicit keymap.
# Convert the ELF to Intel HEX to keep the existing catalog artifact format.
define ch32x_rust_firmware
firmware-$(1).hex: KEYMAP := $(2)
firmware-$(1).hex: BOARD := $(3)
firmware-$(1).hex: BOARD_ID := $(subst /,-,$(3))
firmware-$(1).hex: KEYMAP_ID := $(notdir $(patsubst %/,%,$(dir $(2))))
firmware-$(1).hex: $(2) $(CH32X_RUST_REV)
	(cd "$$(FIRMWARE_CH32X_RUST)" && devenv shell -- just build "$$(BOARD)" "$$(abspath $$(KEYMAP))")
	rust-objcopy -O ihex "$$(FIRMWARE_CH32X_RUST)/target/flash/$$(BOARD_ID)-$$(KEYMAP_ID)-hid.elf" "$$@.tmp"
	mv "$$@.tmp" "$$@"

HEX_ARTIFACTS += firmware-$(1).hex
endef

# ── CH32X (WCH USB composite, C) ─────────────────────────────────────
# $(call ch32x_firmware,artifact-stem,keymap.ncl,board.ncl)
#
# smart-keymap's firmware justfile derives a per-board/keymap build dir and hex name
#  (build-<board_id>-<keymap_id>/usb-device-compositekm-<board_id>-<keymap_id>.hex).
# board_id is the board file stem for boards outside ncl/boards/
#  (our keyboards/ are passed as absolute paths, so e.g. ch32x-60-improved).
# keymap_id is the parent dir name for keymap.ncl/keymap.json
#  (e.g. keymaps/ansi-66-extend/keymap.ncl -> ansi-66-extend).
# BOARD_ID/KEYMAP_ID mirror that derivation with make builtins,
#  so the cp below finds the hex without shell string surgery.
# The keymap must also reach the firmware build via SMART_KEYMAP_CUSTOM_KEYMAP
#  (it selects the build dir/hex),
#  not just the install step.
define ch32x_firmware
firmware-$(1).hex: KEYMAP := $(2)
firmware-$(1).hex: BOARD := $(3)
firmware-$(1).hex: BOARD_ID := $(basename $(notdir $(3)))
firmware-$(1).hex: KEYMAP_ID := $(if $(filter keymap.ncl keymap.json,$(notdir $(2))),$(notdir $(patsubst %/,%,$(dir $(2)))),$(basename $(notdir $(2))))
firmware-$(1).hex: $(2) $(3) $(SMART_KEYMAP_REV)
	@echo Building keymap in $$(SMART_KEYMAP)...
	(cd $$(SMART_KEYMAP) && devenv shell just keymap=$$(abspath $$(CURDIR)/$$(KEYMAP)) dest_dir=$$(FIRMWARE_CH32X)/libsmartkeymap/ install)
	@echo Building firmware in $$(FIRMWARE_CH32X)...
	(cd $$(FIRMWARE_CH32X) && \
		SMART_KEYMAP_CUSTOM_KEYMAP=$$(abspath $$(CURDIR)/$$(KEYMAP)) \
		devenv shell just --set board $$(abspath $$(CURDIR)/$$(BOARD)) build)
	@echo Copying firmware artifact...
	cp $$(FIRMWARE_CH32X)/build-$$(BOARD_ID)-$$(KEYMAP_ID)/usb-device-compositekm-$$(BOARD_ID)-$$(KEYMAP_ID).hex $$@

HEX_ARTIFACTS += firmware-$(1).hex
endef

# ── CH58X (WCH BLE HID) ──────────────────────────────────────────────
# $(call ch58x_firmware,artifact-stem,keymap.ncl,board.ncl)
# Same per-board/keymap arrangement as CH32X, with HID_Keyboard-*.hex names.
define ch58x_firmware
firmware-$(1).hex: KEYMAP := $(2)
firmware-$(1).hex: BOARD := $(3)
firmware-$(1).hex: BOARD_ID := $(basename $(notdir $(3)))
firmware-$(1).hex: KEYMAP_ID := $(if $(filter keymap.ncl keymap.json,$(notdir $(2))),$(notdir $(patsubst %/,%,$(dir $(2)))),$(basename $(notdir $(2))))
firmware-$(1).hex: $(2) $(3) $(SMART_KEYMAP_REV)
	@echo Building keymap in $$(SMART_KEYMAP)...
	(cd $$(SMART_KEYMAP) && devenv shell just keymap=$$(abspath $$(CURDIR)/$$(KEYMAP)) dest_dir=$$(FIRMWARE_CH58X)/libsmartkeymap/ install)
	@echo Building firmware in $$(FIRMWARE_CH58X)...
	(cd $$(FIRMWARE_CH58X) && \
		SMART_KEYMAP_CUSTOM_KEYMAP=$$(abspath $$(CURDIR)/$$(KEYMAP)) \
		devenv shell just --set board $$(abspath $$(CURDIR)/$$(BOARD)) build)
	@echo Copying firmware artifact...
	cp $$(FIRMWARE_CH58X)/build-$$(BOARD_ID)-$$(KEYMAP_ID)/HID_Keyboard-$$(BOARD_ID)-$$(KEYMAP_ID).hex $$@

HEX_ARTIFACTS += firmware-$(1).hex
endef

# Catalog: name → keymap + board
$(eval $(call ch32x_firmware,ch32x_36_lhs-rgoulter,keymaps/split_3x5+3/keymap.ncl,keyboards/ch32x-36-lhs.ncl))
$(eval $(call ch32x_firmware,ch32x_36_lhs-miryoku,keymaps/split_3x5+3-miryoku/keymap.ncl,keyboards/ch32x-36-lhs.ncl))
$(eval $(call ch32x_firmware,ch32x_36_rhs-rgoulter,keymaps/split_3x5+3/keymap.ncl,keyboards/ch32x-36-rhs.ncl))
$(eval $(call ch32x_firmware,ch32x_36_rhs-miryoku,keymaps/split_3x5+3-miryoku/keymap.ncl,keyboards/ch32x-36-rhs.ncl))
$(eval $(call ch32x_rust_firmware,ch32x_48-rgoulter,keymaps/ortho-4x12/keymap.ncl,ch32x-48))
$(eval $(call ch32x_rust_firmware,ch32x_48-rev2025_2-rgoulter,keymaps/ortho-4x12/keymap.ncl,ch32x-48/rev2025.2))
$(eval $(call ch32x_rust_firmware,ch32x_48-basic,keymaps/ortho-4x12-basic/keymap.ncl,ch32x-48))
$(eval $(call ch32x_firmware,ch32x_75-rgoulter,keymaps/ortho-5x15/keymap.ncl,keyboards/ch32x-75.ncl))
$(eval $(call ch32x_firmware,ch32x_60_improved-extend,keymaps/ansi-66-extend/keymap.ncl,keyboards/ch32x-60-improved.ncl))
$(eval $(call ch32x_firmware,ch32x_60_improved-rgoulter,keymaps/ansi-66-rgoulter/keymap.ncl,keyboards/ch32x-60-improved.ncl))
$(eval $(call ch58x_firmware,wabble-60-rgoulter,keymaps/ortho-5x12/keymap.ncl,keyboards/wabble-60.ncl))

# Additional Nickel imports of catalog keymaps.
firmware-ch32x_48-rgoulter.hex \
firmware-ch32x_48-rev2025_2-rgoulter.hex: \
	keymaps/split_3x5+3/keymap.ncl

firmware-ch32x_75-rgoulter.hex: \
	keymaps/ortho-5x12/keymap.ncl

# ── RP2040 (Pico42) ──────────────────────────────────────────────────
# cargo tracks .rs graph itself once invoked; SMART_KEYMAP_REV forces a cargo
# run after submodule pin moves (so make does not skip a stale ELF).

target/thumbv6m-none-eabi/release/pico42: \
		src/bin/pico42.rs \
		keymaps/pico42/keymap.ncl \
		keymaps/split_3x5+3/keymap.ncl \
		Cargo.toml \
		$(SMART_KEYMAP_REV)
	env \
		SMART_KEYMAP_CUSTOM_KEYMAP="$(abspath $(CURDIR)/keymaps/pico42/keymap.ncl)" \
		cargo build \
			--release \
			--target=thumbv6m-none-eabi \
			--bin=pico42

pico42.uf2: target/thumbv6m-none-eabi/release/pico42
	picotool uf2 convert target/thumbv6m-none-eabi/release/pico42 -t elf pico42.uf2

UF2_ARTIFACTS := pico42.uf2
ALL_ARTIFACTS := $(HEX_ARTIFACTS) $(UF2_ARTIFACTS)

# ── aggregates ───────────────────────────────────────────────────────

.PHONY: all
all: $(ALL_ARTIFACTS)

.PHONY: clean
clean:
	rm -rf $(FIRMWARE_CH32X)/build $(FIRMWARE_CH32X)/build-*
	rm -rf $(FIRMWARE_CH32X_RUST)/target
	rm -rf $(FIRMWARE_CH58X)/build $(FIRMWARE_CH58X)/build-*
	rm -f $(FIRMWARE_CH32X)/libsmartkeymap/libsmart_keymap.a
	rm -f $(FIRMWARE_CH32X)/libsmartkeymap/smart_keymap.h
	rm -f $(FIRMWARE_CH58X)/libsmartkeymap/libsmart_keymap.a
	rm -f $(FIRMWARE_CH58X)/libsmartkeymap/smart_keymap.h
	rm -rf $(BUILD_DIR)
	rm -rf target
	rm -f $(ALL_ARTIFACTS)

# Also wipe smart-keymap cargo outputs (slow; use when keymap lib looks stuck).
.PHONY: clean-cargo
clean-cargo: clean
	$(MAKE) -C $(SMART_KEYMAP) clean

# ── tests ────────────────────────────────────────────────────────────

.PHONY: test
test: test-smart-keymap-rev test-ch32x-rust

.PHONY: test-smart-keymap-rev
test-smart-keymap-rev:
	./scripts/test-smart-keymap-rev.sh

.PHONY: test-ch32x-rust
test-ch32x-rust:
	./scripts/test-ch32x-rust.sh

# List catalog names (used by just choosers). One name per line, no prefix/suffix.
.PHONY: list-firmwares
list-firmwares:
	@printf '%s\n' \
		ch32x_36_lhs-rgoulter \
		ch32x_36_lhs-miryoku \
		ch32x_36_rhs-rgoulter \
		ch32x_36_rhs-miryoku \
		ch32x_48-rgoulter \
		ch32x_48-rev2025_2-rgoulter \
		ch32x_48-basic \
		ch32x_75-rgoulter \
		ch32x_60_improved-extend \
		ch32x_60_improved-rgoulter \
		wabble-60-rgoulter \
		pico42
