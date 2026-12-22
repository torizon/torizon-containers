#!/bin/bash

set -x
set -euo pipefail

# Copyright (c) 2019-2025 Toradex AG
# SPDX-License-Identifier: MIT

# shellcheck source=ci-scripts/release-tag.sh
. "$(dirname "${BASH_SOURCE[0]}")/../release-tag.sh"

if [[ "${IMAGE_NAME:-}" == *am6* ]]; then
  TORADEX_SNAPSHOT=$(curl https://feeds.toradex.com/torizon/am6x/snapshots/latest-snapshot)
  export TORADEX_SNAPSHOT
elif [[ "${IMAGE_NAME:-}" == *imx8 ]]; then
  TORADEX_SNAPSHOT=$(curl https://feeds.toradex.com/torizon/imx8/snapshots/latest-snapshot)
  export TORADEX_SNAPSHOT
elif [[ "${IMAGE_NAME:-}" == *imx93 ]]; then
  TORADEX_SNAPSHOT=$(curl https://feeds.toradex.com/torizon/imx93/snapshots/latest-snapshot)
  export TORADEX_SNAPSHOT
elif [[ "${IMAGE_NAME:-}" == *imx95 ]]; then
  TORADEX_SNAPSHOT=$(curl https://feeds.toradex.com/torizon/imx95/snapshots/latest-snapshot)
  export TORADEX_SNAPSHOT
elif [[ "${IMAGE_NAME:-}" == *sl1680 ]]; then
  TORADEX_SNAPSHOT=$(curl https://feeds.toradex.com/torizon/sl1680/snapshots/latest-snapshot)
  export TORADEX_SNAPSHOT
elif [[ "${IMAGE_NAME:-}" == *orin || "${IMAGE_NAME:-}" == *thor ]]; then
  TORADEX_SNAPSHOT=$(curl https://feeds.toradex.com/torizon/jetson/snapshots/latest-snapshot)
  export TORADEX_SNAPSHOT
else
  TORADEX_SNAPSHOT=$(curl https://feeds.toradex.com/torizon/upstream/snapshots/latest-snapshot)
  export TORADEX_SNAPSHOT
fi

declare -A BUILD_TARGETS=(
  ["BUILD_FOR_ARM_V7"]="linux/arm/v7"
  ["BUILD_FOR_ARM_V8"]="linux/arm64"
  ["BUILD_FOR_AMD64"]="linux/amd64"
)

SELECTED_PLATFORMS=()

UNEXPECTED_PLATFORM=()
for VAR in $(compgen -v | grep '^BUILD_FOR_'); do
  if [[ ! ${BUILD_TARGETS[$VAR]+_} ]]; then
    UNEXPECTED_PLATFORM+=("$VAR")
  fi
done

if [ "${#UNEXPECTED_PLATFORM[@]}" -gt 0 ]; then
  echo "Error: Unexpected variables are set: ${UNEXPECTED_PLATFORM[*]}" >&2
  exit 1
fi

# Collect selected platforms
for VAR in "${!BUILD_TARGETS[@]}"; do
  if [ -n "${!VAR-}" ]; then
    SELECTED_PLATFORMS+=("${BUILD_TARGETS[$VAR]}")
  fi
done

if [ "${#SELECTED_PLATFORMS[@]}" -eq 0 ]; then
  echo "Error: No build targets specified." >&2
  exit 1
fi

BUILD_PLATFORMS=""
for PLATFORM in "${SELECTED_PLATFORMS[@]}"; do
  BUILD_PLATFORMS="$BUILD_PLATFORMS --platform $PLATFORM"
done

export REGISTRY=${CI_REGISTRY-}
export PUSH_REGISTRY=${CI_REGISTRY-}
export REGISTRY_NAMESPACE=${CI_PROJECT_PATH-}
export IMAGE_TAG=${CI_COMMIT_REF_SLUG-}-${CI_PIPELINE_ID-}

# Branch pipelines outside an MR: pull & push on Docker Hub with -rc tag
if [[ "$IS_RELEASE_BRANCH" == "true" ]]; then
  export REGISTRY=${DOCKERHUB_REGISTRY_URL-}
  export PUSH_REGISTRY=${DOCKERHUB_REGISTRY_URL-}
  export REGISTRY_NAMESPACE=${PROJECT_SETTING_REGISTRY_NAMESPACE-}
  export IMAGE_TAG=${RC_TAG}
fi

# Override for Aval test images, push to GitLab even inside protected branches
if [[ "${CI_WORLD_TEST:-false}" == "true" || $(env | grep -c '^CI_TEST') -gt 0 ]]; then
  export REGISTRY=${CI_REGISTRY-}
  export PUSH_REGISTRY=${CI_REGISTRY-}
  export REGISTRY_NAMESPACE=${CI_PROJECT_PATH-}
  export IMAGE_TAG=${CI_COMMIT_REF_SLUG-}-${CI_PIPELINE_ID-}
fi

# Base images outside a release branch: pull from Docker Hub, push to GitLab, because we start from the Debian image hosted at DockerHub
if [[ ${CI_JOB_NAME:-} == *:\[base\]* || \
  ${CI_JOB_NAME:-} == *:\[stress-tests\]* || \
  ${CI_JOB_NAME:-} == *:\[rt-tests\]* ]] &&
    [[ "$IS_RELEASE_BRANCH" != "true" ]]; then
  export REGISTRY=${DOCKERHUB_REGISTRY_URL-}
  export PUSH_REGISTRY=${CI_REGISTRY-}
  export REGISTRY_NAMESPACE=${CI_PROJECT_PATH-}
  export IMAGE_TAG=${CI_COMMIT_REF_SLUG-}-${CI_PIPELINE_ID-}
fi

# Copy the image's released version to the rc tag; false if it has to be built instead.
# Called in a condition, where set -e is off: every error exits explicitly.
reuse_released_image() {
  local file version versions="" released output
  for file in "$(dirname "${BASH_SOURCE[0]}")"/../container-versions/*.yml; do
    if ! version=$(IMAGE="${IMAGE_NAME-}" yq e 'explode(.) | .[strenv(IMAGE)] | select(. != null and has("major")) |
      (.major | tostring) + "." + (.minor | tostring) + "." + (.patch | tostring)' "$file"); then
      echo "Error: cannot read $file" >&2
      exit 1
    fi
    versions+="$version"$'\n'
  done
  versions=$(grep . <<<"$versions" | sort -u || true)

  if [ -z "$versions" ]; then
    echo "${IMAGE_NAME-} has no version, building it"
    return 1
  fi
  if [ "$(grep -c . <<<"$versions")" -ne 1 ]; then
    echo "Error: ${IMAGE_NAME-} has different versions in ci-scripts/container-versions:" >&2
    printf '%s\n' "$versions" >&2
    exit 1
  fi

  released="$PUSH_REGISTRY/$REGISTRY_NAMESPACE/${IMAGE_NAME-}:$versions"
  if output=$(docker buildx imagetools inspect "$released" 2>&1); then
    echo "${IMAGE_NAME-} $versions is released, reusing it as $IMAGE_TAG instead of building it"
    if ! docker buildx imagetools create --tag "$PUSH_REGISTRY/$REGISTRY_NAMESPACE/${IMAGE_NAME-}:$IMAGE_TAG" "$released"; then
      echo "Error: cannot copy $released to $IMAGE_TAG" >&2
      exit 1
    fi
    return 0
  # "not found" = version not released yet, the others = repository never pushed; other errors abort
  elif grep -qiE 'not found|unauthorized|repository does not exist' <<<"$output"; then
    echo "${IMAGE_NAME-} $versions is not released yet, building it"
    return 1
  else
    echo "Error: cannot check $released:" >&2
    printf '%s\n' "$output" >&2
    exit 1
  fi
}

# Hotfix rc builds reuse every released image and build only the bumped ones
if [[ "$IS_RELEASE_BRANCH" == "true" && "$IS_HOTFIX_BRANCH" == "true" && \
  "${PUSH_REGISTRY-}" == "${DOCKERHUB_REGISTRY_URL-}" ]] && reuse_released_image; then
  exit 0
fi

# echo the Dockerfile in CI, making it easier to spot bugs.
cat "${DOCKERFILE_FOLDER-}Dockerfile"

if grep -q 'gstreamer1.0' "${DOCKERFILE_FOLDER-}Dockerfile"; then
  SBOM_FLAG="--attest type=sbom,generator=docker/buildkit-syft-scanner,SELECT_CATALOGERS=-file-executable-cataloger"
else
  SBOM_FLAG="--sbom=true"
fi

# shellcheck disable=SC2086
docker buildx build --progress=plain ${SBOM_FLAG} --output type=image,push=true,unpack=false,oci-artifact=false ${BUILD_PLATFORMS} \
  --build-arg ACCEPT_FSL_EULA="${ACCEPT_FSL_EULA-}" \
  --build-arg TORADEX_FEED_URL="${TORADEX_FEED_URL-}" \
  --build-arg BASE_IMAGE_NAME="${BASE_IMAGE_NAME-}" \
  --build-arg BASE_IMAGE_NAME_DEBUG="${BASE_IMAGE_NAME_DEBUG-}" \
  --build-arg BUILD_BASE_IMAGE_NAME="${BUILD_BASE_IMAGE_NAME-}" \
  --build-arg CUDA_ARCHS="${CUDA_ARCHS-}" \
  --build-arg L4T_DRIVER_VARIANT="${L4T_DRIVER_VARIANT-}" \
  --build-arg CROSS_COMPILER="${CROSS_COMPILER-}" \
  --build-arg CROSS_TARGET_ARCH="${CROSS_TARGET_ARCH-}" \
  --build-arg DEBIAN_POINT_RELEASE="${DEBIAN_POINT_RELEASE-}" \
  --build-arg DOTNET_DEBUGGER_VER="${DOTNET_DEBUGGER_VER-}" \
  --build-arg DOTNET_RUNTIME="${DOTNET_RUNTIME-}" \
  --build-arg DOTNET_SEMVER="${DOTNET_SEMVER-}" \
  --build-arg IMAGE_TAG="${IMAGE_TAG-}" \
  --build-arg REGISTRY="${REGISTRY-}" \
  --build-arg REGISTRY_NAMESPACE="${REGISTRY_NAMESPACE-}" \
  --build-arg TORADEX_SNAPSHOT="${TORADEX_SNAPSHOT-}" \
  --build-arg TORADEX_FEED_PATH="${TORADEX_FEED_PATH-}" \
  --build-arg TORADEX_FEED_SUITES="${TORADEX_FEED_SUITES-}" \
  --label torizon.image.name="${IMAGE_NAME-}" \
  --label torizon.git.branch="${CI_COMMIT_BRANCH-}" \
  --label torizon.git.hash="${CI_COMMIT_SHA-}" \
  --label torizon.git.pipeline="${CI_PIPELINE_ID-}" \
  --label torizon.debian.snapshot="${TORADEX_SNAPSHOT-}" \
  -f "${DOCKERFILE_FOLDER-}Dockerfile" \
  ${ADDITIONAL_DOCKER_BUILD_OPTIONS-} \
  -t "${PUSH_REGISTRY-}/${REGISTRY_NAMESPACE-}/${IMAGE_NAME-}:${IMAGE_TAG-}" \
  "${DOCKERFILE_BUILD_CONTEXT_FOLDER-}"
