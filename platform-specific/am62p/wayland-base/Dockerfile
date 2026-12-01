# Copyright (c) 2019-2026 Toradex AG
# SPDX-License-Identifier: MIT

ARG BASE_IMAGE_NAME
ARG IMAGE_TAG
ARG REGISTRY
ARG REGISTRY_NAMESPACE

FROM $REGISTRY/$REGISTRY_NAMESPACE/$BASE_IMAGE_NAME:$IMAGE_TAG

# Avoid interactive prompts during the build only
ARG DEBIAN_FRONTEND=noninteractive

# GL/EGL/GLES runtime: glvnd loaders from Debian + PowerVR Mesa from the Toradex feed.
# Keep the -pvr packages explicit, otherwise apt may pick Debian's Mesa instead.
RUN apt-get update && apt-get install -y --no-install-recommends \
    libegl1 \
    libgl1 \
    libgles2 \
    libegl-mesa0-pvr \
    libgbm1-pvr \
    libglx-mesa0-pvr \
    libgl1-mesa-dri-pvr \
    mesa-libgallium-pvr \
    libwayland-server0 \
    libwayland-cursor0 \
    mesa-utils \
    ti-img-rogue-umlibs-am62p \
    && apt-get autoremove -y && apt-get clean && rm -rf /var/lib/apt/lists/*

# Make sure the user can access DRM and video devices
RUN usermod -a -G video,render torizon

# Wayland/X11 session settings
ENV WAYLAND_USER="torizon" \
    XDG_RUNTIME_DIR="/tmp/1000-runtime-dir" \
    WAYLAND_DISPLAY="wayland-0" \
    DISPLAY=":0"
