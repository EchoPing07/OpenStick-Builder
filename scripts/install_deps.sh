#!/bin/sh -e

apt update
apt install -y \
    android-sdk-libsparse-utils \
    bc \
    binfmt-support \
    bison \
    device-tree-compiler \
    flex \
    gcc-aarch64-linux-gnu \
    gcc-arm-none-eabi \
    git \
    libelf-dev \
    libfdt-dev \
    libssl-dev \
    make \
    openssh-client \
    python3 \
    qemu-user-static \
    wget
