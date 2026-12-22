#!/bin/bash

# Copyright (c) 2019-2025 Toradex AG
# SPDX-License-Identifier: MIT

# True if the image exists on the registry, false if not; other registry errors abort
image_exists() {
  local output
  if output=$(regctl image digest "$1" 2>&1); then
    return 0
  # 404 = missing tag, the others = repository never pushed
  elif grep -qiE 'not found|http 404|unauthorized|repository does not exist' <<<"$output"; then
    return 1
  fi
  echo "Error: cannot check $1:" >&2
  printf '%s\n' "$output" >&2
  exit 1
}

# Copy <image>:<old_tag> to <image>:<new_tag>, overwriting it
re_tag_image() {
  local registry=$1 namespace=$2 image_name=$3 old_image_tag=$4 new_image_tag=$5
  local old_image_path="$registry/$namespace/$image_name:$old_image_tag"
  local new_image_path="$registry/$namespace/$image_name:$new_image_tag"

  echo "Re-tagging $old_image_path to $new_image_tag"
  if ! image_exists "$old_image_path"; then
    echo "Error: can't find $old_image_path to re-tag from" >&2
    exit 1
  fi
  if ! regctl image copy "$old_image_path" "$new_image_path"; then
    echo "Error: cannot copy $old_image_path to $new_image_path" >&2
    exit 1
  fi
  echo "---------------------------------------------------------------------"
}

if [ $# -ne 3 ]; then
  echo "Usage: $0 <path_to_container_versions_yml> <registry_namespace> <staging_tag>"
  exit 1
fi

yaml_file="$1"
registry_namespace="$2"
staging_tag="$3"

# shellcheck source=ci-scripts/platform-filter.sh
. "$(dirname "$0")/../platform-filter.sh"

while IFS=: read -r image_name rest; do
  image_name=$(echo "$image_name" | xargs)

  image_platform=$(platform_of_image "$image_name")
  if ! platform_selected "$image_platform"; then
    echo "$image_name: skipped, platform '$image_platform' is not in \$PLATFORMS"
    continue
  fi

  major=$(yq e ".[\"$image_name\"].major // \"\"" "$yaml_file")
  minor=$(yq e ".[\"$image_name\"].minor // \"\"" "$yaml_file")
  patch=$(yq e ".[\"$image_name\"].patch // \"\"" "$yaml_file")
  alias_tags=$(yq e ".[\"$image_name\"].alias[]" "$yaml_file")

  if [ -z "$major" ] && [ -z "$alias_tags" ]; then
    echo "$image_name: needs either a numbered version or an alias in $yaml_file"
    exit 1
  fi

  if [ -n "$major" ]; then
    if [ -z "$minor" ] || [ -z "$patch" ]; then
      echo "$image_name: major is set but minor/patch is missing"
      exit 1
    fi

    # Version already published: image not in this release, keep its aliases
    if image_exists "docker.io/$registry_namespace/$image_name:$major.$minor.$patch"; then
      echo "$image_name: $major.$minor.$patch already published, skipping"
      continue
    fi
    re_tag_image docker.io "$registry_namespace" "$image_name" "$staging_tag" "$major.$minor"
    re_tag_image docker.io "$registry_namespace" "$image_name" "$staging_tag" "$major"
  fi

  if [ -n "$alias_tags" ]; then
    while IFS= read -r alias_tag; do
      re_tag_image docker.io "$registry_namespace" "$image_name" "$staging_tag" "$alias_tag"
    done <<<"$alias_tags"
  fi

  # Exact version last: it marks the image as released, so a retry redoes the tags above
  if [ -n "$major" ]; then
    re_tag_image docker.io "$registry_namespace" "$image_name" "$staging_tag" "$major.$minor.$patch"
  fi

done < <(yq e 'keys | .[]' "$yaml_file")
