#!/bin/sh -e

echo "Install dependencies\n"
scripts/install_deps.sh

echo "\nBuild custom lk1st aboot\n"
scripts/build_aboot.sh

echo "\nBuild minimal mainline kernel\n"
scripts/build_kernel.sh

echo "\nCopy prebuilt firmware\n"
scripts/extract_fw.sh

echo "\nCreate rootfs\n"
scripts/alpine_rootfs.sh

echo "\nCreate rootfs image\n"
scripts/build_images.sh
