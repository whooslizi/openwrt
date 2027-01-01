define Device/cmcc_rax3000q
	$(call Device/FitImage)
	$(call Device/UbiFit)
	DEVICE_VENDOR := CMCC
	DEVICE_MODEL := RAX3000Q
	DEVICE_DTS_CONFIG := config@mp02.1
	SOC := ipq5018
	BLOCKSIZE := 128k
	PAGESIZE := 2048
	IMAGE_SIZE := 59392k
	NAND_SIZE := 128m
	# Upstream ships this device without DEVICE_PACKAGES on newer trees;
	# 25.12 has no cmcc_rax3000q at all.  hostapd-mbedtls is the full
	# hostapd (WPA3, 802.11k/v/r) without wpa_supplicant: this board is an
	# AP, the supplicant only costs RAM.  USB/ext4 lines cancel subtarget
	# DEFAULT_PACKAGES; no USB, rootfs UBIFS.
	DEVICE_PACKAGES := ath11k-firmware-ipq5018-qcn6122 \
		ipq-wifi-cmcc_rax3000q \
		-wpad-basic-mbedtls hostapd-mbedtls \
		-kmod-usb3 -kmod-usb-dwc3 -kmod-usb-dwc3-qcom \
		-e2fsprogs -kmod-fs-ext4 -losetup
endef
TARGET_DEVICES += cmcc_rax3000q
