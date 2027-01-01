#!/bin/sh
# Tom Preview initramfs init: quiet boot into the framebuffer installer/UI.

BB=/bin/busybox
LOG=/dev/ttyAMA0

$BB mount -t proc proc /proc 2>/dev/null
$BB mount -t sysfs sysfs /sys 2>/dev/null
$BB mount -t devtmpfs devtmpfs /dev 2>/dev/null
$BB --install -s /bin 2>/dev/null
$BB mkdir -p /dev/pts /dev/shm /run /tmp /mnt/modloop /var/log
$BB mount -t devpts devpts /dev/pts 2>/dev/null
$BB mount -t tmpfs tmpfs /run 2>/dev/null
$BB mount -t tmpfs tmpfs /tmp 2>/dev/null

export PATH=/usr/bin:/usr/sbin:/bin:/sbin
MODE=$(cat /etc/tom-preview-mode 2>/dev/null || echo live)
echo "TOM_PREVIEW: init mode=$MODE" >"$LOG"

modprobe loop 2>/dev/null
modprobe squashfs 2>/dev/null
if [ -f /modloop-virt ]; then
	$BB mkdir -p /mnt/modloop
	mount -t squashfs -o ro,loop /modloop-virt /mnt/modloop 2>/dev/null
	EV=$(find /mnt/modloop -name evdev.ko 2>/dev/null | head -n 1)
	if [ -n "$EV" ]; then
		insmod "$EV" 2>/dev/null
	fi
fi

for m in virtio_blk virtio_gpu xhci_pci usbhid hid_generic virtio_input; do
	modprobe "$m" 2>/dev/null
done

if [ "$MODE" = "installed" ]; then
	$BB sleep 1
	if [ -b /dev/vda ]; then
		dd if=/dev/vda of=/tmp/tom-install.conf bs=512 skip=163840 count=8 2>/dev/null
	fi
	(
		sleep 1
		export PS1='tom-preview:~# '
		echo "TOM_PREVIEW: installed console shell ready on ttyAMA0"
		exec /bin/sh -i
	) </dev/ttyAMA0 >/dev/ttyAMA0 2>&1 &
fi

/usr/bin/tom-preview --mode "$MODE" --config /tmp/tom-install.conf
RC=$?
echo "TOM_PREVIEW: ui exited rc=$RC" >"$LOG"
$BB sync
if [ "$RC" = "42" ]; then
	$BB reboot -f
fi
if [ "$RC" = "43" ]; then
	$BB poweroff -f
fi
exec /bin/sh
