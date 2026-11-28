#!/bin/sh -e

apt update
apt install -y \
    android-sdk-libsparse-utils \
    bc \
    binfmt-support \
    bison \
    flex \
    gcc-aarch64-linux-gnu \
    git \
    libelf-dev \
    libssl-dev \
    make \
    mkbootimg \
    openssh-client \
    python3 \
    qemu-user-static \
    wget
