#!/usr/bin/env bash
set -euo pipefail

release="https://github.com/godotengine/godot-builds/releases/download/${GODOT_VERSION}-stable"
download_dir="$(mktemp -d)"
trap 'rm -rf "$download_dir"' EXIT

download_verified() {
  local asset="$1"
  local digest="$2"
  curl --fail --silent --show-error --location --retry 3 \
    "$release/$asset" -o "$download_dir/$asset"
  printf '%s  %s\n' "$digest" "$download_dir/$asset" | sha256sum --check
}

editor="Godot_v${GODOT_VERSION}-stable_linux.x86_64"
download_verified "$editor.zip" "$GODOT_EDITOR_SHA256"
mkdir -p "$RUNNER_TEMP/godot"
unzip -q "$download_dir/$editor.zip" -d "$download_dir"
install -m 0755 "$download_dir/$editor" "$RUNNER_TEMP/godot/godot"

if [[ "${1:-}" == "--templates" ]]; then
  templates="Godot_v${GODOT_VERSION}-stable_export_templates.tpz"
  download_verified "$templates" "$GODOT_TEMPLATES_SHA256"
  template_dir="${XDG_DATA_HOME:-$HOME/.local/share}/godot/export_templates/${GODOT_VERSION}.stable"
  mkdir -p "$template_dir"
  unzip -j -q "$download_dir/$templates" \
    'templates/linux_release.x86_64' 'templates/windows_release_x86_64.exe' 'templates/macos.zip' \
    -d "$template_dir"
  chmod +x "$template_dir/linux_release.x86_64"
fi
