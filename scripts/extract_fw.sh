#!/bin/sh -e

PREBUILT=${PREBUILT=$(pwd)/prebuilt/uz801}

mkdir -p files

# Copy low-level firmware from prebuilt
cp ${PREBUILT}/gpt_both0.bin files/
cp ${PREBUILT}/hyp.mbn files/
cp ${PREBUILT}/rpm.mbn files/
cp ${PREBUILT}/sbl1.mbn files/
cp ${PREBUILT}/tz.mbn files/

# Copy aboot.bin / boot.img from prebuilt only if not built from source
if [ ! -f files/aboot.bin ]; then
    cp ${PREBUILT}/aboot.bin files/
fi
if [ ! -f files/boot.img ]; then
    cp ${PREBUILT}/boot.img files/
fi
