#!/bin/sh -e

LK2ND_REPO=${LK2ND_REPO:-https://github.com/msm8916-mainline/lk2nd.git}
LK2ND_BRANCH=${LK2ND_BRANCH:-main}
LK2ND_SRC=${LK2ND_SRC:-$(pwd)/src/lk2nd}

if [ ! -d "${LK2ND_SRC}/.git" ]; then
    rm -rf "${LK2ND_SRC}"
    git clone --depth=1 --branch "${LK2ND_BRANCH}" "${LK2ND_REPO}" "${LK2ND_SRC}"
fi

# Bind UZ801 physical reset button (tlmm gpio 23, active low) to KEY_VOLUMEDOWN -> fastboot
python3 - "${LK2ND_SRC}" << 'EOF'
import pathlib, sys

dts = pathlib.Path(sys.argv[1]) / "lk2nd/device/dts/msm8916/msm8916-512mb-mtp.dts"
txt = dts.read_text()
if "gpios = <&tlmm 23" not in txt:
    anchor = '\t\tlk2nd,dtb-files = "msm8916-yiming-uz801v3";\n\t};'
    patch = (
        '\t\tlk2nd,dtb-files = "msm8916-yiming-uz801v3";\n\n'
        '\t\tgpio-keys {\n'
        '\t\t\tcompatible = "gpio-keys";\n'
        '\t\t\tfastboot {\n'
        '\t\t\t\tlk2nd,code = <KEY_VOLUMEDOWN>;\n'
        '\t\t\t\tgpios = <&tlmm 23 (GPIO_ACTIVE_LOW | GPIO_PULL_UP)>;\n'
        '\t\t\t};\n'
        '\t\t};\n'
        '\t};'
    )
    assert anchor in txt, "yiming-uz801-v3 anchor not found in msm8916-512mb-mtp.dts"
    dts.write_text(txt.replace(anchor, patch, 1))
EOF

mkdir -p files

make -C "${LK2ND_SRC}" -j"$(nproc)" \
    TOOLCHAIN_PREFIX=arm-none-eabi- \
    LK2ND_DTBS="msm8916/msm8916-512mb-mtp.dtb" \
    LK2ND_BUNDLE_DTB="msm8916/msm8916-512mb-mtp.dtb" \
    LK2ND_COMPATIBLE="yiming,uz801-v3" \
    PANIC_REBOOT_MODE=FASTBOOT_MODE \
    LK2ND_VERSION="uz801-EchoPing07" \
    lk1st-msm8916

OUT_MBN="${LK2ND_SRC}/build-lk1st-msm8916/emmc_appsboot.mbn"
cp "${OUT_MBN}" files/aboot.bin

python3 - << 'EOF'
import pathlib, struct
b = pathlib.Path("files/aboot.bin").read_bytes()
assert b[:4] == b"\x7fELF", f"Unexpected aboot magic: {b[:4]!r}"
e_entry = struct.unpack_from("<I", b, 24)[0]
print(f"Built files/aboot.bin ({len(b)} bytes, ELF entry=0x{e_entry:08x})")
EOF
