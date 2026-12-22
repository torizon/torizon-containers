#!/bin/bash

# Copyright (c) 2019-2026 Toradex AG
# SPDX-License-Identifier: MIT

# Checks run before a release re-tags anything; prints the release version to use.

set -euo pipefail

if [ $# -ne 4 ]; then
  echo "Usage: $0 <registry_namespace> <release_series> <release_version> <rc_tag>" >&2
  exit 1
fi
namespace="$1"
series="$2"
base_version="$3"
rc_tag="$4"

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
repo_root=$(cd "$script_dir/../.." && pwd)

# shellcheck source=ci-scripts/platform-filter.sh
. "$script_dir/../platform-filter.sh"

# Otherwise "command not found" would read as "image not published"
command -v regctl >/dev/null || {
  echo "Error: regctl is not installed" >&2
  exit 1
}

# First free release tag on origin: <version>, then <version>.1, <version>.2, ...
# Sets: release_version
find_next_release_version() {
  local tags candidate suffix=0
  # Fail rather than risk picking a taken tag
  if ! tags=$(git ls-remote --tags --refs origin); then
    echo "Error: cannot list the tags of origin" >&2
    exit 1
  fi
  candidate="$base_version"
  while awk -v ref="refs/tags/$candidate" '$2 == ref { found = 1 } END { exit !found }' <<<"$tags"; do
    suffix=$((suffix + 1))
    candidate="$base_version.$suffix"
  done
  release_version="$candidate"
}

# Fail if a hotfix branch is not based on the newest release, so its aliases never move back
check_hotfix_base() {
  local newest
  case "${CI_COMMIT_BRANCH:-}" in
    hotfix/*) ;;
    *) return 0 ;;
  esac

  # Release tags and their history are needed to check ancestry
  if [ "$(git rev-parse --is-shallow-repository)" = "true" ]; then
    git fetch --quiet --unshallow --tags origin
  else
    git fetch --quiet --tags origin
  fi

  # <series>-YYYY.MM.DD[.N], newest last; "|| true" so no tag reaches the error below
  newest=$(git tag -l "${series}-*" |
    grep -E "^${series}-[0-9]{4}\.[0-9]{2}\.[0-9]{2}(\.[0-9]+)?\$" |
    sort -V | tail -n 1 || true)

  if [ -z "$newest" ]; then
    echo "Error: no ${series}-* release to hotfix" >&2
    exit 1
  fi

  if ! git merge-base --is-ancestor "$newest" HEAD; then
    echo "Error: $CI_COMMIT_BRANCH does not contain the newest release $newest." >&2
    echo "Releasing it would move the ${series} tags and aliases back; cut the hotfix branch from $newest." >&2
    exit 1
  fi

  echo "$CI_COMMIT_BRANCH is based on the newest release $newest" >&2
}

# True if <image>:<tag> is not on the registry; other registry errors abort
is_missing() {
  local ref="docker.io/$namespace/$1:$2" output
  if output=$(regctl image digest "$ref" 2>&1); then
    return 1
  # 404 = missing tag, "unauthorized" = repository never pushed
  elif grep -qiE 'not found|http 404|unauthorized|repository does not exist' <<<"$output"; then
    return 0
  fi
  echo "Error: cannot check $ref:" >&2
  printf '%s\n' "$output" >&2
  exit 1
}

declare -A version_of=()
declare -A unpublished_cache=()
# True if <image>'s version is not on the registry yet, so this release publishes it
is_unpublished() {
  local image="$1"
  if [ -z "${unpublished_cache[$image]:-}" ]; then
    if is_missing "$image" "${version_of[$image]}"; then
      unpublished_cache[$image]=yes
    else
      unpublished_cache[$image]=no
    fi
  fi
  [ "${unpublished_cache[$image]}" = yes ]
}

# Fail if an image to publish has no rc image to copy from, before anything is re-tagged
check_rc_images() {
  local image errors=()
  for image in $(printf '%s\n' "${!version_of[@]}" | sort); do
    platform_selected "$(platform_of_image "$image")" || continue
    is_unpublished "$image" || continue
    if is_missing "$image" "$rc_tag"; then
      errors+=("$image ${version_of[$image]}: $image:$rc_tag does not exist")
    fi
  done
  if [ "${#errors[@]}" -gt 0 ]; then
    echo "These images would be published, but have no rc image to publish from:" >&2
    printf '  %s\n' "${errors[@]}" >&2
    exit 1
  fi
  echo "Every image to publish has a $rc_tag image." >&2
}

# Fail if an image publishing a new version has a versioned descendant that does not
check_descendants() {
  local image descendant descendant_platform pairs errors=()
  # Captured first so a versions.py failure stops the script
  pairs=$(python3 "$repo_root/ci-scripts/container-versions/versions.py" descendants)
  while read -r image descendant; do
    [ -n "${version_of[$image]:-}" ] && [ -n "${version_of[$descendant]:-}" ] || continue
    platform_selected "$(platform_of_image "$image")" || continue
    is_unpublished "$image" || continue

    descendant_platform=$(platform_of_image "$descendant")
    if ! platform_selected "$descendant_platform"; then
      errors+=("$descendant (built from $image ${version_of[$image]}): platform '$descendant_platform' is not in \$PLATFORMS")
    elif ! is_unpublished "$descendant"; then
      errors+=("$descendant (built from $image ${version_of[$image]}): ${version_of[$descendant]} is already published, its version was not bumped")
    fi
  done <<<"$pairs"

  if [ "${#errors[@]}" -gt 0 ]; then
    echo "These images are built from an image that publishes a new version, but would not be released with it:" >&2
    printf '  %s\n' "${errors[@]}" | sort -u >&2
    echo "Bump them with ci-scripts/container-versions/versions.py bump-patch <parent image> and add their platforms to PLATFORMS." >&2
    exit 1
  fi
  echo "Every image built from a newly published image is published too." >&2
}

# Captured first so a versions.py failure stops the script
versions=$(python3 "$repo_root/ci-scripts/container-versions/versions.py" versions)
while read -r image version; do
  if [ -n "$image" ]; then version_of[$image]="$version"; fi
done <<<"$versions"

find_next_release_version
check_hotfix_base
check_rc_images
check_descendants
echo "$release_version"
