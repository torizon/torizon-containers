#!/bin/bash

set -ex

# Copyright (c) 2019-2026 Toradex AG
# SPDX-License-Identifier: MIT

# DOCKER_AUTH_CONFIG overrides credentials saved by "docker login" (Docker CLI 28+)
unset DOCKER_AUTH_CONFIG

# Docker Hub login with the paid account (no registry argument = docker.io)
echo "$PAID_DOCKERHUB_TOKEN" | docker login --username "$PAID_DOCKERHUB_USER" --password-stdin

# GitLab registry login, as before
echo "$CI_REGISTRY_PASSWORD" | docker login --username "$CI_REGISTRY_USER" --password-stdin "$CI_REGISTRY"

docker info

docker buildx create --name multiarch-builder --driver docker-container --platform linux/arm/v7,linux/arm64/v8,linux/amd64 --use
docker buildx inspect --bootstrap

docker run --privileged --rm "${DOCKERHUB_REGISTRY_URL}/tonistiigi/binfmt" --install arm64,arm
