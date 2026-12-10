#!/bin/sh -e

KERNEL_REPO=${KERNEL_REPO:-https://github.com/msm8916-mainline/linux.git}
KERNEL_BRANCH=${KERNEL_BRANCH:-wip/msm8916/7.3}
KERNEL_SRC=${KERNEL_SRC:-$(pwd)/src/linux}
MOD_OUT=${MOD_OUT:-$(pwd)/build/kernel_modules}
CONFIG_FRAGMENT="$(pwd)/configs/uz801_minimal.config"
DTB_NAME="qcom/msm8916-yiming-uz801v3.dtb"
CMDLINE="earlycon root=PARTUUID=a7ab80e8-e9d1-e8cd-f157-93f69b1d141e console=ttyMSM0,115200 no_framebuffer=true ro rootwait"

export KBUILD_BUILD_USER=${KBUILD_BUILD_USER:-EchoPing07}
export KBUILD_BUILD_HOST=${KBUILD_BUILD_HOST:-github.com/EchoPing07}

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

# Reclaim ~91 MiB RAM reserved for unused cellular modem (mpss/mba) & video (venus)
if "&mpss_mem" not in dts_txt:
    dts_txt += """
&bam_dmux {
\tstatus = "disabled";
};

&bam_dmux_dma {
\tstatus = "disabled";
};

&mba_mem {
\tstatus = "disabled";
};

&mpss {
\tstatus = "disabled";
};

&mpss_mem {
\tstatus = "disabled";
};

&venus {
\tstatus = "disabled";
};

&venus_mem {
\tstatus = "disabled";
};
"""
dts_f.write_text(dts_txt)

cpuinfo_c = ksrc / "arch/arm64/kernel/cpuinfo.c"
cpuinfo_txt = cpuinfo_c.read_text()
if "ARM Cortex-A53" not in cpuinfo_txt:
    anchor = (
        '\tif (compat)\n'
        '\t\tseq_printf(m, "model name\\t: ARMv8 Processor rev %d (%s)\\n",\n'
        '\t\t\t   MIDR_REVISION(midr), COMPAT_ELF_PLATFORM);'
    )
    replacement = (
        anchor + '\n'
        '\telse\n'
        '\t\tseq_puts(m, "model name\\t: ARM Cortex-A53\\n");'
    )
    assert anchor in cpuinfo_txt, "cpuinfo.c anchor not found"
    cpuinfo_c.write_text(cpuinfo_txt.replace(anchor, replacement, 1))
EOF

mkdir -p files "${MOD_OUT}"
rm -rf "${MOD_OUT:?}/lib"

make -C "${KERNEL_SRC}" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- defconfig

(
    cd "${KERNEL_SRC}"
    ./scripts/kconfig/merge_config.sh -m .config "${CONFIG_FRAGMENT}"
)

make -C "${KERNEL_SRC}" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- olddefconfig
grep -E "CONFIG_(LOCALVERSION|EXTCON_QCOM_SPMI_MISC|USB_CHIPIDEA_MSM|PHY_QCOM_USB_HS|ZRAM|ARM_QCOM_CPUFREQ_NVMEM|QCOM_TSENS|OVERLAY_FS|VETH|BRIDGE_NETFILTER|MEMCG|TUN|WIREGUARD|NF_TABLES|FUSE_FS)=" "${KERNEL_SRC}/.config"
make -C "${KERNEL_SRC}" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- -j"$(nproc)" Image.gz "${DTB_NAME}" modules
make -C "${KERNEL_SRC}" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- INSTALL_MOD_PATH="${MOD_OUT}" modules_install

cat "${KERNEL_SRC}/arch/arm64/boot/Image.gz" \
    "${KERNEL_SRC}/arch/arm64/boot/dts/${DTB_NAME}" \
    > "${KERNEL_SRC}/arch/arm64/boot/Image.gz-dtb"

python3 - "${KERNEL_SRC}/arch/arm64/boot/Image.gz-dtb" "${CMDLINE}" "files/boot.img" << 'EOF'
import hashlib, pathlib, struct, sys

kernel = pathlib.Path(sys.argv[1]).read_bytes()
cmdline = sys.argv[2].encode("ascii")
out_path = pathlib.Path(sys.argv[3])

page_size = 2048
kaddr = 0x80080000
raddr = 0x82000000
saddr = 0x80F00000
taddr = 0x81E00000

sha = hashlib.sha1()
sha.update(kernel)
sha.update(struct.pack("<I", len(kernel)))
sha.update(b"")
sha.update(struct.pack("<I", 0))
sha.update(b"")
sha.update(struct.pack("<I", 0))
boot_id = sha.digest().ljust(32, b"\x00")

header = struct.pack(
    "<8s10I16s512s32s",
    b"ANDROID!",
    len(kernel), kaddr,
    0, raddr,
    0, saddr,
    taddr, page_size, 0, 0,
    b"",
    cmdline[:511].ljust(512, b"\x00"),
    boot_id,
).ljust(page_size, b"\x00")

pad = (-len(kernel)) % page_size
out_path.write_bytes(header + kernel + b"\x00" * pad)
print(f"Packed {out_path} ({out_path.stat().st_size} bytes)")
EOF
