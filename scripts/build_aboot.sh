#!/bin/sh -e

LK2ND_REPO=${LK2ND_REPO:-https://github.com/OpenStick/lk2nd.git}
LK2ND_BRANCH=${LK2ND_BRANCH:-master}
LK2ND_SRC=${LK2ND_SRC:-$(pwd)/src/lk2nd-openstick}

if [ ! -d "${LK2ND_SRC}/.git" ]; then
    rm -rf "${LK2ND_SRC}"
    git clone --depth=1 --branch "${LK2ND_BRANCH}" "${LK2ND_REPO}" "${LK2ND_SRC}"
fi

# Patch OpenStick/lk2nd for UZ801 physical reset button (tlmm gpio 23, active-low, pull-up)
python3 - "${LK2ND_SRC}" << 'EOF'
import pathlib, sys

ksrc = pathlib.Path(sys.argv[1])

init_c = ksrc / "target/msm8916/init.c"
txt = init_c.read_text()
old_btn = "#define TLMM_EDL_BTN_GPIO    37"
new_btn = "#define TLMM_EDL_BTN_GPIO    23"
assert old_btn in txt, "TLMM_EDL_BTN_GPIO anchor not found"
txt = txt.replace(old_btn, new_btn, 1)

old_home = """/* HACK : treat edl btn as home btn */
int target_home()
{
        static uint8_t first_time = 0;
\tuint8_t status = 0;

        if (!first_time) {
            \t    gpio_tlmm_config(TLMM_EDL_BTN_GPIO, 0, GPIO_INPUT, GPIO_PULL_DOWN, GPIO_2MA, GPIO_ENABLE);

\t    /* Wait for the gpio config to take effect - debounce time */
\t    udelay(10000);

            first_time = 1;
        }

\t/* Get status of GPIO */
\tstatus = gpio_status(TLMM_EDL_BTN_GPIO);
\t
\t/* light up green led when edl btn is pressed*/
\t
\tif(status == 1) {
\t   gpio_tlmm_config(TLMM_USR_GREEN_LED_GPIO, 0, GPIO_OUTPUT,GPIO_PULL_UP, GPIO_2MA, GPIO_ENABLE);
\t}
\t
\t/* Active high signal. */
\treturn status;
}"""

new_home = """/* UZ801: treat reset btn (tlmm gpio 23, active low) as home btn -> fastboot */
int target_home()
{
        static uint8_t first_time = 0;
\tuint8_t status = 0;

        if (!first_time) {
            gpio_tlmm_config(TLMM_EDL_BTN_GPIO, 0, GPIO_INPUT, GPIO_PULL_UP, GPIO_2MA, GPIO_ENABLE);
\t    udelay(10000);
            first_time = 1;
        }

\tstatus = gpio_status(TLMM_EDL_BTN_GPIO);
\t/* Active low signal. */
\treturn !status;
}"""

assert old_home in txt, "target_home() anchor not found"
init_c.write_text(txt.replace(old_home, new_home, 1))

dts_f = ksrc / "dts/msm8916/msm8916-4g-wifi.dts"
dtxt = dts_f.read_text()
old_keys = "lk2nd,keys = <KEY_HOME 37 (GPIO_PULL_DOWN | GPIO_ACTIVE_HIGH)>;"
new_keys = "lk2nd,keys = <KEY_HOME 23 (GPIO_PULL_UP | GPIO_ACTIVE_LOW)>;"
assert old_keys in dtxt, "msm8916-4g-wifi.dts keys anchor not found"
dts_f.write_text(dtxt.replace(old_keys, new_keys, 1))

main_c = ksrc / "kernel/main.c"
mtxt = main_c.read_text()
mtxt = mtxt.replace("OpenStick Bootloader V0.01", "OpenStick Bootloader V0.01 (UZ801 EchoPing07)", 1)
main_c.write_text(mtxt)
EOF

mkdir -p files

make -C "${LK2ND_SRC}" -j"$(nproc)" \
    TOOLCHAIN_PREFIX=arm-none-eabi- \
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
