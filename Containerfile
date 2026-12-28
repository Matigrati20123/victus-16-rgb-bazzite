FROM ghcr.io/ublue-os/bazzite-gnome-nvidia-open:stable AS builder


RUN dnf5 install -y \
        git gcc gcc-c++ make meson ninja-build pkgconf-pkg-config \
        gtk4-devel glib2-devel systemd-devel kernel-devel zstd \
    && dnf5 clean all


RUN REPO_HOST="github.com" \
    && git clone --depth 1 "https://${REPO_HOST}/Batuhan4/victus-control.git" /tmp/victus-control

WORKDIR /tmp/victus-control

RUN meson setup build --prefix=/usr \
    && ninja -C build \
    && DESTDIR=/tmp/stage ninja -C build install

RUN KVER="$(ls -1 /usr/lib/modules | head -n1)" \
    && DRIVER_DIR="$(dirname "$(find /tmp/victus-control -name 'hp-wmi.c' | head -n1)")" \
    && printf '#!/bin/sh\nexit 0\n' > /usr/bin/pahole && chmod +x /usr/bin/pahole \
    && find "/usr/lib/modules/${KVER}/build" -name 'resolve_btfids' -exec cp /usr/bin/pahole {} \; \
    && make -C "/usr/lib/modules/${KVER}/build" M="${DRIVER_DIR}" PAHOLE=/usr/bin/pahole KBUILD_MODPOST_WARN=1 modules \
    && mkdir -p "/tmp/stage/usr/lib/modules/${KVER}/extra" \
    && cp "${DRIVER_DIR}/hp-wmi.ko" "/tmp/stage/usr/lib/modules/${KVER}/extra/" \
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
