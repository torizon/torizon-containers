#!/bin/bash

set -x

# Copyright (c) 2019-2026 Toradex AG
# SPDX-License-Identifier: MIT

echo "$PAID_DOCKERHUB_TOKEN" | docker login --username "$PAID_DOCKERHUB_USER" --password-stdin "$CI_REGISTRY"

docker info

docker buildx create --name multiarch-builder --driver docker-container --platform linux/arm/v7,linux/arm64/v8,linux/amd64 --use
docker buildx inspect --bootstrap

docker run --privileged --rm "${DOCKERHUB_REGISTRY_URL}/tonistiigi/binfmt" --install arm64,arm
