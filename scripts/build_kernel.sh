#!/bin/sh -e

KERNEL_REPO=${KERNEL_REPO:-https://github.com/msm8916-mainline/linux.git}
KERNEL_BRANCH=${KERNEL_BRANCH:-wip/msm8916/7.3}
KERNEL_SRC=${KERNEL_SRC:-$(pwd)/src/linux}
MOD_OUT=${MOD_OUT:-$(pwd)/build/kernel_modules}
CONFIG_FRAGMENT="$(pwd)/configs/uz801_minimal.config"
DTB_NAME="qcom/msm8916-yiming-uz801v3.dtb"
CMDLINE="earlycon root=PARTUUID=a7ab80e8-e9d1-e8cd-f157-93f69b1d141e console=ttyMSM0,115200 no_framebuffer=true rw rootwait"

if [ ! -d "${KERNEL_SRC}/.git" ]; then
    rm -rf "${KERNEL_SRC}"
    git clone --depth=1 --branch "${KERNEL_BRANCH}" "${KERNEL_REPO}" "${KERNEL_SRC}"
fi

# Patch A53 PLL table & UZ801 DTS OPP table for overclocking (up to 1.94 GHz)
python3 - "${KERNEL_SRC}" << 'EOF'
import pathlib, sys

ksrc = pathlib.Path(sys.argv[1])

pll_c = ksrc / "drivers/clk/qcom/a53-pll.c"
pll_txt = pll_c.read_text()
if "1612800000" not in pll_txt:
    anchor = "\t{ 1401600000, 73, 0x0, 0x1, 0 },\n\t{ }"
    extra = (
        "\t{ 1401600000, 73, 0x0, 0x1, 0 },\n"
        "\t{ 1612800000, 84, 0x0, 0x1, 0 },\n"
        "\t{ 1824000000, 95, 0x0, 0x1, 0 },\n"
        "\t{ 1939200000, 101, 0x0, 0x1, 0 },\n"
        "\t{ }"
    )
    assert anchor in pll_txt, "a53pll_freq anchor not found"
    pll_c.write_text(pll_txt.replace(anchor, extra, 1))

dts_f = ksrc / "arch/arm64/boot/dts/qcom/msm8916-yiming-uz801v3.dts"
dts_txt = dts_f.read_text()
if "opp-1612800000" not in dts_txt:
    dts_txt += """
&cpu_opp_table {
\topp-1152000000 {
\t\topp-hz = /bits/ 64 <1152000000>;
\t};
\topp-1363200000 {
\t\topp-hz = /bits/ 64 <1363200000>;
\t};
\topp-1401600000 {
\t\topp-hz = /bits/ 64 <1401600000>;
\t};
\topp-1612800000 {
\t\topp-hz = /bits/ 64 <1612800000>;
\t};
\topp-1824000000 {
\t\topp-hz = /bits/ 64 <1824000000>;
\t};
\topp-1939200000 {
\t\topp-hz = /bits/ 64 <1939200000>;
\t};
};
"""
    dts_f.write_text(dts_txt)
EOF

mkdir -p files "${MOD_OUT}"
rm -rf "${MOD_OUT:?}/lib"

make -C "${KERNEL_SRC}" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- defconfig

(
    cd "${KERNEL_SRC}"
    ./scripts/kconfig/merge_config.sh -m .config "${CONFIG_FRAGMENT}"
)

make -C "${KERNEL_SRC}" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- olddefconfig
make -C "${KERNEL_SRC}" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- -j"$(nproc)" Image.gz "${DTB_NAME}" modules
make -C "${KERNEL_SRC}" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- INSTALL_MOD_PATH="${MOD_OUT}" modules_install

cat "${KERNEL_SRC}/arch/arm64/boot/Image.gz" \
    "${KERNEL_SRC}/arch/arm64/boot/dts/${DTB_NAME}" \
    > "${KERNEL_SRC}/arch/arm64/boot/Image.gz-dtb"

mkbootimg \
    --kernel "${KERNEL_SRC}/arch/arm64/boot/Image.gz-dtb" \
    --base 0x80000000 \
    --kernel_offset 0x00080000 \
    --ramdisk_offset 0x02000000 \
    --tags_offset 0x01e00000 \
    --pagesize 2048 \
    --cmdline "${CMDLINE}" \
    -o files/boot.img
