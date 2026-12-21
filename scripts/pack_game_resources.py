#!/usr/bin/env python3
"""Pack the local game assets excluded by the project's .gitignore into a ZIP."""

import argparse
from datetime import datetime
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
from zipfile import ZIP_DEFLATED, ZIP_STORED, ZipFile


PROJECT = Path(__file__).resolve().parents[1]
EXCLUDED_TREES = (".git", ".godot", ".archive", ".agents", ".aws", ".codex", "build", "local_agent_docs")
ASSET_SUFFIXES = {".scn", ".res", ".glb", ".gltf", ".bin", ".png", ".wav", ".ogg", ".import"}


def git_paths(command, *options):
    """Read NUL-delimited project-relative paths without Git's filename quoting."""
    result = subprocess.run(
        [*command, "ls-files", "-z", *options], check=True, capture_output=True
    )
    return {Path(os.fsdecode(line)) for line in result.stdout.split(b"\0") if line}


def ignored_paths(command):
    """Use the versioned ignore rules and skip non-distributable directory trees."""
    excluded = [f":(exclude,top){name}" for name in EXCLUDED_TREES]
    return git_paths(
        command, "--others", "--ignored", "--exclude-from=.gitignore", "--", ".", *excluded
    )


def resource_paths(project):
    """Find ignored, untracked resources, including in a checkout before git init."""
    command = ["git", "-C", str(project)]
    result = subprocess.run(
        [*command, "rev-parse", "--show-toplevel"], capture_output=True
    )
    if result.returncode == 0 and Path(os.fsdecode(result.stdout.rstrip(b"\r\n"))).resolve() == project:
        ignored = ignored_paths(command)
    else:
        marker = project / ".git"
        if result.returncode != 0 and marker.exists() and (
            not marker.is_dir() or any(marker.iterdir())
        ):
            raise ValueError(f"Cannot read the project's Git index: {os.fsdecode(result.stderr).strip()}")
        tracked = git_paths(command, "--cached", "--", ".") if result.returncode == 0 else set()
        with TemporaryDirectory(prefix="ffge-asset-index-") as scratch:
            git_dir = Path(scratch) / "git"
            subprocess.run(
                ["git", "init", "--quiet", "--template=", "--bare", str(git_dir)], check=True
            )
            temporary_git = [*command, f"--git-dir={git_dir}", f"--work-tree={project}"]
            ignored = ignored_paths(temporary_git) - tracked
    return sorted(path for path in ignored if is_resource(project, path))


def is_resource(project, path):
    """Keep runtime assets and their import metadata."""
    if path.parts[0] in EXCLUDED_TREES or "__pycache__" in path.parts:
        return False
    if path.suffix.lower() in {".log", ".zip", ".pck"}:
        return False
    in_asset_tree = path.parts[0] in {"generated", "scenes"} or path.parts[:2] in {
        ("tools", "level_baselines"),
        ("localization", "imported"),
        ("localization", "legacy_text"),
    }
    if not in_asset_tree and path.suffix.lower() not in ASSET_SUFFIXES:
        return False
    source = project / path
    return not source.is_symlink() and source.is_file()


def compression_for(source):
    """Use medium compression, with cheaper handling for already compressed assets."""
    suffix = source.suffix.lower()
    if suffix in {".png", ".ogg"}:
        return ZIP_STORED, None
    if suffix in {".scn", ".res"}:
        with source.open("rb") as stream:
            if stream.read(4) == b"RSCC":
                return ZIP_DEFLATED, 1
    return ZIP_DEFLATED, 5


def write_archive(project, paths, output):
    """Write a portable ZIP with project-relative paths and refuse to overwrite."""
    output.parent.mkdir(parents=True, exist_ok=True)
    stream = output.open("xb")
    try:
        with stream, ZipFile(stream, "w") as archive:
            for path in paths:
                source = project / path
                method, level = compression_for(source)
                archive.write(source, path.as_posix(), compress_type=method, compresslevel=level)
    except BaseException:
        output.unlink(missing_ok=True)
        raise


def main():
    """Parse options, announce the asset selection, and create its archive."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "-o", "--output", type=Path, help="ZIP path (default: build/game-resources-YYYYMMDD-HHMMSS.zip)"
    )
    parser.add_argument("--dry-run", action="store_true", help="Count assets without writing a ZIP.")
    args = parser.parse_args()
    output = args.output
    if output is None:
        timestamp = datetime.now().strftime("%Y%m%d-%H%M%S")
        output = PROJECT / "build" / f"game-resources-{timestamp}.zip"
    output = output.absolute()
    try:
        paths = resource_paths(PROJECT)
        if not paths:
            raise ValueError("No untracked game resources matched the project's .gitignore.")
        original_bytes = sum((PROJECT / path).stat().st_size for path in paths)
        print(f"{len(paths):,} resource files ({original_bytes / 1024**2:,.1f} MiB)", flush=True)
        if args.dry_run:
            return 0
        write_archive(PROJECT, paths, output)
        print(f"{output} ({output.stat().st_size / 1024**2:,.1f} MiB)")
        return 0
    except subprocess.CalledProcessError as error:
        detail = os.fsdecode(error.stderr).strip() if error.stderr else str(error)
        print(f"Cannot inspect Git ignore rules: {detail}", file=sys.stderr)
    except (OSError, ValueError) as error:
        print(f"Cannot pack game resources: {error}", file=sys.stderr)
    except KeyboardInterrupt:
        print("Pack cancelled.", file=sys.stderr)
        return 130
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
