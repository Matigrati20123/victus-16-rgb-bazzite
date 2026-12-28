FROM ghcr.io/ublue-os/bazzite-gnome-nvidia-open:stable AS builder

RUN dnf5 install -y \
        git gcc gcc-c++ make meson ninja-build pkgconf-pkg-config \
        gtk4-devel glib2-devel systemd-devel kernel-devel zstd \
    && dnf5 clean all

RUN REPO_HOST="github.com" \
    && git clone --depth 1 "https://${REPO_HOST}/Batuhan4/victus-control.git" /tmp/victus-control \
    && git clone --depth 1 "https://${REPO_HOST}/omenspace/hp-wmi-extended.git" /tmp/hp-wmi-driver

WORKDIR /tmp/victus-control

RUN meson setup build --prefix=/usr \
    && ninja -C build \
    && DESTDIR=/tmp/stage ninja -C build install

RUN KVER="$(ls -1 /usr/lib/modules | head -n1)" \
    && KBUILD="/usr/lib/modules/${KVER}/build" \
    && DRIVER_SRC="$(find /tmp/hp-wmi-driver -name 'hp-wmi.c' | head -n1)" \
    && echo "Found driver source: ${DRIVER_SRC}" \
    && test -n "${DRIVER_SRC}" \
    && DRIVER_DIR="$(dirname "${DRIVER_SRC}")" \
    && sed -i 's|static_assert(sizeof(struct filename)|// static_assert(sizeof(struct filename)|g' "${KBUILD}/include/linux/fs.h" \
    && cd "${DRIVER_DIR}" \
    && gcc -std=gnu11 -O2 -Wall -Wno-unused-function \
         -nostdinc -fno-strict-aliasing -fno-common -fshort-wchar -funsigned-char \
         -I"${KBUILD}/arch/x86/include" \
         -I"${KBUILD}/arch/x86/include/generated" \
         -I"${KBUILD}/include" \
         -I"${KBUILD}/arch/x86/include/uapi" \
         -I"${KBUILD}/arch/x86/include/generated/uapi" \
         -I"${KBUILD}/include/uapi" \
         -I"${KBUILD}/include/generated/uapi" \
         -include "${KBUILD}/include/linux/compiler-version.h" \
         -include "${KBUILD}/include/linux/kconfig.h" \
         -include "${KBUILD}/include/linux/compiler_types.h" \
         -D__KERNEL__ -DMODULE -DKBUILD_MODNAME='"hp_wmi"' -DKBUILD_BASENAME='"hp_wmi"' \
         -mcmodel=kernel -mno-red-zone -fno-pie -fno-stack-protector \
         -c hp-wmi.c -o hp-wmi.o \
    && printf '#define INCLUDE_VERMAGIC\n#include <linux/module.h>\n#include <linux/vermagic.h>\nMODULE_INFO(vermagic, VERMAGIC_STRING);\n__visible struct module __this_module __section(".gnu.linkonce.this_module") = { .name = KBUILD_MODNAME, .init = init_module, .exit = cleanup_module, .arch = MODULE_ARCH_INIT };\n' > hp-wmi.mod.c \
    && gcc -std=gnu11 -O2 -nostdinc -fno-strict-aliasing -fno-common -fshort-wchar -funsigned-char \
         -I"${KBUILD}/arch/x86/include" \
         -I"${KBUILD}/arch/x86/include/generated" \
         -I"${KBUILD}/include" \
         -I"${KBUILD}/arch/x86/include/uapi" \
         -I"${KBUILD}/arch/x86/include/generated/uapi" \
         -I"${KBUILD}/include/uapi" \
         -I"${KBUILD}/include/generated/uapi" \
         -include "${KBUILD}/include/linux/compiler-version.h" \
         -include "${KBUILD}/include/linux/kconfig.h" \
         -include "${KBUILD}/include/linux/compiler_types.h" \
         -D__KERNEL__ -DMODULE -DKBUILD_MODNAME='"hp_wmi"' \
         -mcmodel=kernel -mno-red-zone -fno-pie -fno-stack-protector \
         -c hp-wmi.mod.c -o hp-wmi.mod.o \
    && ld -r -m elf_x86_64 -T "${KBUILD}/scripts/module.lds" hp-wmi.o hp-wmi.mod.o -o hp-wmi.ko \
    && mkdir -p "/tmp/stage/usr/lib/modules/${KVER}/extra" \
    && cp hp-wmi.ko "/tmp/stage/usr/lib/modules/${KVER}/extra/" \
    && if ls "/usr/lib/modules/${KVER}"/kernel/drivers/platform/x86/hp/*.ko.zst >/dev/null 2>&1; then \
         zstd -f "/tmp/stage/usr/lib/modules/${KVER}/extra/hp-wmi.ko" \
         && rm -f "/tmp/stage/usr/lib/modules/${KVER}/extra/hp-wmi.ko"; \
       fi

FROM ghcr.io/ublue-os/bazzite-gnome-nvidia-open:stable

COPY --from=builder /tmp/stage/ /

RUN KVER="$(ls -1 /usr/lib/modules | head -n1)" \
    && depmod -a "${KVER}" \
    && printf 'search extra built-in\noverride hp-wmi * extra\n' > /etc/depmod.d/hp-wmi-victus.conf \
    && systemctl enable victus-backend.service || true
