# Copyright (c) 2019-2026 Toradex AG
# SPDX-License-Identifier: MIT

ARG BASE_IMAGE_NAME
ARG IMAGE_TAG
ARG REGISTRY
ARG REGISTRY_NAMESPACE

FROM $REGISTRY/$REGISTRY_NAMESPACE/$BASE_IMAGE_NAME:$IMAGE_TAG

# Avoid interactive prompts during the build only
ARG DEBIAN_FRONTEND=noninteractive

# Build tools + PowerVR Mesa development headers from the Toradex feed
RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential \
    cmake \
    pkgconf \
    libegl1-mesa-pvr-dev \
    libgbm-pvr-dev \
    libgl1-mesa-pvr-dev \
    libgles2-mesa-pvr-dev \
    mesa-common-pvr-dev \
    && apt-get autoremove -y && apt-get clean && rm -rf /var/lib/apt/lists/*
