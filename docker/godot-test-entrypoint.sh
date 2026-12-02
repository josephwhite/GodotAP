#!/usr/bin/env bash

# godot-test-entrypoint.sh
# 
# Purpose: Prepare a mounted GodotAP checkout and run the GUT suite.
# 
# Runs inside the image built from godot-test.Dockerfile. 
# The project is expected at "/project".
#
# Extra arguments are forwarded to GUT, e.g.:
#   docker run --rm -v "$PWD:/project" godotap-test:3.6.3 -gtest=res://tests/unit/test_util.gd

set -euo pipefail

PROJECT_DIR="${PROJECT_DIR:-/project}"
GUT_SRC="/opt/gut/addons/gut"
IMPORT_TIMEOUT_SECS="${IMPORT_TIMEOUT_SECS:-60}"
IMPORT_LOG="/tmp/godot-import.log"

# True when every *.import remap target exists in the project.
imports_ready() {
	# A fresh copy has no remap files; the editor must run an import pass.
	[ -f "${PROJECT_DIR}/godot_ap/ui/refresh.png.import" ] || return 1

	local path
	while IFS= read -r path; do
		[ -f "${PROJECT_DIR}/${path}" ] || return 1
	done < <(
		# Only project assets have .import remaps.
		# Scanning the whole mount also hits the copied GUT addon and is very slow.
		shopt -s nullglob
		root_imports=( "${PROJECT_DIR}"/*.import )
		shopt -u nullglob
		grep -rh '^path="res://' \
			"${PROJECT_DIR}/godot_ap" "${PROJECT_DIR}/tests" "${root_imports[@]}" \
			--include='*.import' 2>/dev/null \
			| sed 's|^path="res://||; s|"$||'
	)
}


# The editor imports assets asynchronously, so --quit returns before the cache is written.
# Run the editor in the background and poll for the remap targets.
import_project() {
	echo "[godot-test] Importing project assets"
	godot --editor --path "${PROJECT_DIR}" >"${IMPORT_LOG}" 2>&1 &
	local pid=$!
	local waited=0
	local max_ticks=$((IMPORT_TIMEOUT_SECS * 2))

	while ! imports_ready; do
		if [ "${waited}" -ge "${max_ticks}" ]; then
			kill -TERM "${pid}" 2>/dev/null || true
			wait "${pid}" 2>/dev/null || true
			echo "[godot-test] ERROR: asset import did not finish within ${IMPORT_TIMEOUT_SECS}s" >&2
			tail -n 40 "${IMPORT_LOG}" >&2 || true
			return 1
		fi
		sleep 0.5
		waited=$((waited + 1))
	done

	kill -TERM "${pid}" 2>/dev/null || true
	wait "${pid}" 2>/dev/null || true
}


# A local GUT copy may come from the Godot 4 branch; its .import files point at
# res://.godot/ and make the Godot 3 loader spam "Cannot get class 'FontFile'".
# addons/gut is gitignored, so replacing that copy is safe.
gut_needs_install() {
	[ -d "${PROJECT_DIR}/addons/gut" ] || return 0
	grep -rql 'res://\.godot/' "${PROJECT_DIR}/addons/gut" --include='*.import' 2>/dev/null
}


if gut_needs_install; then
	echo "[godot-test] Installing GUT into ${PROJECT_DIR}/addons/gut"
	rm -rf "${PROJECT_DIR}/addons/gut"
	mkdir -p "${PROJECT_DIR}/addons"
	cp -r "${GUT_SRC}" "${PROJECT_DIR}/addons/gut"
fi

# Fresh checkouts and partial caches both need an import pass.
if ! imports_ready; then
	import_project
fi

# Get Godot version/build
echo "[godot-test] Engine: $(godot --version 2>&1)"

# GUT only compiles scripts that a test loads, so compile every script first.
# Catches parse errors in code that no test touches, including 3.6-only syntax.
SCRIPT_CHECK="tests/tools/check_scripts.gd"
if [ -f "${PROJECT_DIR}/${SCRIPT_CHECK}" ]; then
	echo "[godot-test] Checking that every script compiles"
	godot --path "${PROJECT_DIR}" -s "${SCRIPT_CHECK}"
fi

# Boot the main scene once so autoload and main-scene errors fail the run.
if [ "${SMOKE:-0}" = "1" ]; then
	echo "[godot-test] Smoke-testing the main scene"
	godot --path "${PROJECT_DIR}" --quit
fi

# Isolated work copies exclude tests/results, but GUT writes its JUnit report there.
mkdir -p "${PROJECT_DIR}/tests/results"

# No --no-window: GUT 7.4.3 rejects it on the headless build.
exec godot --path "${PROJECT_DIR}" -s addons/gut/gut_cmdln.gd -gexit "$@"
