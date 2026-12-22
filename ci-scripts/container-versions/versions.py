#!/usr/bin/env -S uv run
# /// script
# requires-python = ">=3.12"
# dependencies = [
#     "ruamel-yaml",
# ]
# ///
# Copyright (c) 2019-2026 Toradex AG
# SPDX-License-Identifier: MIT
# Version helper: bump every minor, bump the patch of images and of every image built from them, or list versions and descendants.

import argparse
import fnmatch
import os
import subprocess
import sys
from pathlib import Path

from ruamel.yaml import YAML

ROOT = Path(__file__).resolve().parents[2]
VERSIONS_DIR = ROOT / "ci-scripts" / "container-versions"
PARENT_VARIABLES = ("BASE_IMAGE_NAME", "BASE_IMAGE_NAME_DEBUG", "BUILD_BASE_IMAGE_NAME")
MAX_EXTENDS_DEPTH = 20


def fail(message):
    """Print an error to stderr and exit with status 1."""
    print(f"Error: {message}", file=sys.stderr)
    sys.exit(1)


def run(*command):
    """Run a command in the repo root and return its stdout; fail if it exits non-zero."""
    result = subprocess.run(command, cwd=ROOT, capture_output=True, text=True)
    if result.returncode != 0:
        fail(f"{' '.join(command)} failed:\n{result.stderr.strip()}")
    return result.stdout


def parse_variable_value(value):
    """Return a CI variable's value as text, also when written as {value: ..., description: ...}."""
    if isinstance(value, dict):
        value = value.get("value")
    if isinstance(value, bool):
        return str(value).lower()
    return "" if value is None else str(value)


class BuildJobs:
    """The build jobs of .gitlab-ci.yml and ci-scripts/build/*.yml, with their extends and variables."""

    def __init__(self):
        self.extends = {}
        self.variables = {}
        yaml = YAML()
        for path in [ROOT / ".gitlab-ci.yml", *sorted((ROOT / "ci-scripts" / "build").glob("*.yml"))]:
            try:
                data = yaml.load(path.read_text())
            except Exception as error:
                fail(f"cannot parse {path.relative_to(ROOT)}: {error}")
            for name, job in (data or {}).items():
                if name == "variables" or not isinstance(job, dict):
                    continue
                extends = job.get("extends") or []
                self.extends[name] = [extends] if isinstance(extends, str) else list(extends)
                variables = job.get("variables") or {}
                self.variables.setdefault(name, {}).update({k: parse_variable_value(v) for k, v in variables.items()})

    def lookup(self, job, name, depth=0):
        """Return a variable as the job sees it: its own, else from extends (last one wins), else None."""
        if depth > MAX_EXTENDS_DEPTH:
            fail(f"job {job}: extends is more than {MAX_EXTENDS_DEPTH} levels deep, probably a cycle")
        if name in self.variables.get(job, {}):
            return self.variables[job][name]
        for parent in reversed(self.extends.get(job, [])):
            value = self.lookup(parent, name, depth + 1)
            if value is not None:
                return value
        return None

    def map_children(self):
        """Return {parent: [children]} of the built images, and the set of built images."""
        children = {}
        built = set()
        pairs = set()
        errors = []
        for job in self.variables:
            if job.startswith("."):
                continue
            image = self.lookup(job, "IMAGE_NAME") or ""
            if not image:
                continue
            if "$" in image:
                errors.append(f'job {job}: IMAGE_NAME "{image}" must be a plain name')
                continue
            built.add(image)
            for variable in PARENT_VARIABLES:
                parent = self.lookup(job, variable) or ""
                if "$" in parent:
                    errors.append(f'job {job}: {variable} "{parent}" must be a plain name')
                elif parent and parent != image:
                    pairs.add((parent, image))
        if errors:
            fail("\n".join(errors))
        for parent, child in sorted(pairs):
            if parent in built:
                children.setdefault(parent, []).append(child)
        return children, built


def find_descendants(children, built, images):
    """Return every image built from the given ones, directly or not, sorted."""
    for image in images:
        if image not in built:
            fail(f"no build job has IMAGE_NAME {image}")
    seen = set(images)
    queue = list(images)
    found = []
    while queue:
        for child in children.get(queue.pop(0), []):
            if child not in seen:
                seen.add(child)
                queue.append(child)
                found.append(child)
    return sorted(found)


def format_version(image, entry):
    """Return major.minor.patch of a versions entry, or None if it has no major."""
    if not isinstance(entry, dict) or "major" not in entry:
        return None
    missing = [key for key in ("minor", "patch") if key not in entry]
    if missing:
        fail(f"{image}: major is set but {', '.join(missing)} is missing")
    return f"{entry['major']}.{entry['minor']}.{entry['patch']}"


def extract_versions(data):
    """Return {image: major.minor.patch or None} of a loaded versions file."""
    return {image: format_version(image, entry) for image, entry in (data or {}).items()}


def load_version_files():
    """Return {path: data} of the versions files and {image: path}; fail if an image is listed twice or inherits its patch."""
    yaml = YAML()
    yaml.preserve_quotes = True
    data_by_path = {}
    path_by_image = {}
    for path in sorted(VERSIONS_DIR.glob("*.yml")):
        data = yaml.load(path.read_text())
        if not data:
            continue
        data_by_path[path] = data
        for image, entry in data.items():
            if image in path_by_image:
                fail(f"{image} is listed in both {path_by_image[image].name} and {path.name}")
            path_by_image[image] = path
            if isinstance(entry, dict) and "patch" in entry and "patch" not in dict(entry.non_merged_items()):
                fail(f"{image} in {path.name} inherits patch: through an anchor; give it a patch: of its own")
    return data_by_path, path_by_image


def match_images(patterns, path_by_image):
    """Return the versioned images matching names or patterns such as 'wayland-base*'; fail if one matches nothing."""
    images = set()
    for pattern in patterns:
        matches = fnmatch.filter(path_by_image, pattern)
        if not matches:
            fail(f"{pattern} matches no entry in {VERSIONS_DIR.relative_to(ROOT)}/*.yml")
        images.update(matches)
    return images


def find_last_release(majors):
    """Return the newest <major>-* release tag reachable from HEAD."""
    if len(majors) != 1:
        fail(f"expected a single major in {VERSIONS_DIR.relative_to(ROOT)}/*.yml, found: {sorted(majors)}")
    major = next(iter(majors))
    result = subprocess.run(
        ["git", "describe", "--tags", "--abbrev=0", "--match", f"{major}-[0-9]*", "HEAD"],
        cwd=ROOT, capture_output=True, text=True,
    )
    if result.returncode != 0:
        fail(f"no release tag {major}-* found before HEAD.\n"
             "Fetch the tags (git fetch --tags) or give the last release with --since <git-ref>.")
    return result.stdout.strip()


def load_released_versions(since, paths):
    """Return {image: major.minor.patch or None} of the versions files at the git ref since."""
    released_versions = {}
    for path in paths:
        relative = path.relative_to(ROOT).as_posix()
        result = subprocess.run(["git", "show", f"{since}:{relative}"], cwd=ROOT, capture_output=True, text=True)
        if result.returncode == 0:
            released_versions.update(extract_versions(YAML(typ="safe").load(result.stdout)))
    return released_versions


def bump_image(image, entry, current_version, released_version, since):
    """Bump the patch of one entry if it is still at its released version; return True if it was bumped."""
    if current_version is None:
        print(f"  {image:<40} alias only, nothing to bump")
        return False
    if released_version is None:
        print(f"  {image:<40} {current_version}, new since {since}, nothing to bump")
        return False
    if current_version != released_version:
        print(f"  {image:<40} {current_version}, already bumped from {released_version}")
        return False
    major_minor, patch = released_version.rsplit(".", 1)
    entry["patch"] = int(patch) + 1
    print(f"  {image:<40} {released_version} -> {major_minor}.{entry['patch']}")
    return True


def write_version_files(data_by_path, paths):
    """Write the given versions files back from their loaded data."""
    yaml = YAML()
    yaml.preserve_quotes = True
    for path in sorted(paths):
        with open(path, "w") as file:
            yaml.dump(data_by_path[path], file)


def bump_minors(args):
    """Bump every minor and reset its patch to 0, for a regular release."""
    yaml = YAML()
    yaml.preserve_quotes = True

    for root, _, names in os.walk(VERSIONS_DIR):
        for name in names:
            if name.endswith(".yml") or name.endswith(".yaml"):
                file_path = os.path.join(root, name)

                with open(file_path, "r") as yaml_file:
                    data = yaml.load(yaml_file)

                modified = False

                for item in data.keys():
                    if isinstance(data[item], dict) and "minor" in data[item] and "patch" in data[item]:
                        data[item]["minor"] = data[item]["minor"] + 1
                        data[item]["patch"] = 0
                        modified = True

                if modified:
                    with open(file_path, "w") as yaml_file:
                        yaml.dump(data, yaml_file)


def bump_patch(args):
    """Bump the patch of the given images and of every image built from them, then print the PLATFORMS to release."""
    data_by_path, path_by_image = load_version_files()
    images = match_images(args.images, path_by_image)
    current_versions = {}
    for data in data_by_path.values():
        current_versions.update(extract_versions(data))

    majors = {version.split(".")[0] for version in current_versions.values() if version}
    since = args.since or find_last_release(majors)
    if subprocess.run(["git", "rev-parse", "--verify", "--quiet", f"{since}^{{commit}}"],
                      cwd=ROOT, capture_output=True).returncode != 0:
        fail(f"{since} is not a git ref")
    print(f"Last release: {since}\n")
    released_versions = load_released_versions(since, data_by_path)

    children, built = BuildJobs().map_children()
    targets = sorted(images | set(find_descendants(children, built, sorted(images))))
    bumped = []
    versioned = []
    for image in targets:
        if image not in path_by_image:
            print(f"  {image:<40} no version entry, rebuilt by the rc pipeline only")
            continue
        versioned.append(image)
        entry = data_by_path[path_by_image[image]][image]
        if bump_image(image, entry, current_versions[image], released_versions.get(image), since):
            bumped.append(image)

    write_version_files(data_by_path, {path_by_image[image] for image in bumped})

    print()
    print(f"Bumped {len(bumped)} image(s)." if bumped else "Nothing bumped.")
    platforms = run("sh", "-c", '. ./ci-scripts/platform-filter.sh; for i; do platform_of_image "$i"; done',
                    "sh", *versioned).split()
    print(f'Release with PLATFORMS="{" ".join(sorted(set(platforms)))}"')


def print_versions(args):
    """Print "image major.minor.patch" for every image that has a version."""
    data_by_path, _ = load_version_files()
    for data in data_by_path.values():
        for image, version in extract_versions(data).items():
            if version:
                print(image, version)


def print_descendants(args):
    """Print "image descendant" for every built image and each image built from it, directly or not."""
    children, built = BuildJobs().map_children()
    for image in sorted(built):
        for descendant in find_descendants(children, built, [image]):
            print(image, descendant)


def main():
    parser = argparse.ArgumentParser(description="Version helper: bump minors or patches, or list versions and descendants.")
    commands = parser.add_subparsers(dest="command", required=True)
    minors_parser = commands.add_parser("bump-minors", help="bump every minor and reset patch to 0, for a regular release")
    minors_parser.set_defaults(func=bump_minors)
    patch_parser = commands.add_parser("bump-patch", help="bump the patch of images and of every image built from them")
    patch_parser.add_argument("--since", help="git ref of the last release (default: newest <major>-* tag)")
    patch_parser.add_argument("images", nargs="+", metavar="image", help="image name or quoted pattern, e.g. 'wayland-base*'")
    patch_parser.set_defaults(func=bump_patch)
    versions_parser = commands.add_parser("versions", help='print "image major.minor.patch" for every versioned image')
    versions_parser.set_defaults(func=print_versions)
    descendants_parser = commands.add_parser("descendants", help='print "image descendant" for every image built from another')
    descendants_parser.set_defaults(func=print_descendants)
    args = parser.parse_args()
    args.func(args)


if __name__ == "__main__":
    main()
