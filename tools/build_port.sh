#!/usr/bin/env bash
set -euo pipefail

target=${3:-desktop}
if (( $# < 2 || $# > 3 )) || [[ ! "$target" =~ ^(desktop|web|all)$ ]]; then
  printf 'Usage: %s GODOT_EXECUTABLE EXPORT_TEMPLATES [desktop|web|all]\n' "$0" >&2
  exit 2
fi

project_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
godot_path=$(realpath -e -- "$1")
templates_path=$(realpath -e -- "$2")
version=$(< "$templates_path/version.txt")
[[ -x "$godot_path" && "$version" =~ ^[[:alnum:]._-]+$ ]]
for level in homew_l1 homew_hb; do
  if [[ ! -f "$project_dir/scenes/levels/$level.tscn" ]]; then
    printf 'Build the native scene %s before exporting.\n' "$level" >&2
    exit 1
  fi
done

work=$(mktemp -d "${TMPDIR:-/tmp}/fur-fighters-ge-build.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
cp --reflink=auto -- "$godot_path" "$work/godot"
export XDG_CONFIG_HOME="$work/config"
export XDG_CACHE_HOME="$work/cache"
export XDG_DATA_HOME="$work/data"
mkdir -p "$XDG_DATA_HOME/godot/export_templates" "$project_dir/build"
ln -s -- "$templates_path" "$XDG_DATA_HOME/godot/export_templates/$version"

stage="$work/project"
python3 "$project_dir/tools/stage_port_project.py" "$stage"
# Include dynamically selected cast models and their imported sidecars.
cp -a --reflink=auto -- "$project_dir/generated/." "$stage/generated/"

run_godot() {
  local log="$work/godot-command.log"
  "$work/godot" --headless --audio-driver Dummy --path "$stage" "$@" -- --no-mouse-capture 2>&1 | tee "$log"
  if rg -q 'SCRIPT ERROR:|Parse Error:|Compile Error:|Failed to load script' "$log"; then
    printf 'Godot reported an invalid script or resource during %s.\n' "$1" >&2
    return 1
  fi
}

run_godot --import
run_godot --check-only --script res://scripts/session.gd
run_godot --check-only --script res://scripts/frontend.gd
if [[ "$target" != desktop ]]; then
  mkdir -p "$work/web" "$project_dir/build/web"
  run_godot --export-release Web "$work/web/index.html"
  cp -a -- "$work/web/." "$project_dir/build/web/"
fi
if [[ "$target" != web ]]; then
  run_godot --export-release Linux "$work/fur-fighters-ge.x86_64"
  run_godot --export-release Windows "$work/fur-fighters-ge.exe"
  mv -- "$work/fur-fighters-ge.x86_64" "$work/fur-fighters-ge.exe" "$project_dir/build/"
fi
