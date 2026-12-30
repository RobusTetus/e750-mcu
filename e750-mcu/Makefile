# SPDX-License-Identifier: GPL-2.0-only

include $(TOPDIR)/rules.mk

PKG_NAME:=e750-mcu
PKG_VERSION:=0.3
PKG_RELEASE:=1

PKG_MAINTAINER:=Robin Tetour <git@robtet.dev>
PKG_LICENSE:=GPL-2.0-only

include $(INCLUDE_DIR)/package.mk

define Package/e750-mcu
  SECTION:=utils
  CATEGORY:=Utilities
  TITLE:=OLED/battery MCU daemon for GL.iNet GL-E750 (Mudi)
  DEPENDS:=@TARGET_ath79_nand +ucode +ucode-mod-fs +ucode-mod-ubus +ucode-mod-uci +coreutils-stty
  PKGARCH:=all
endef

define Package/e750-mcu/description
  Feeds the OLED display MCU of the GL.iNet GL-E750 (Mudi V1/V2) with
  Wi-Fi, LTE, network and client information, reads battery status
  and handles power button, side switch and standby events.
endef

define Package/e750-mcu/conffiles
/etc/config/e750-mcu
endef

# Removing the package puts everything back as it was before the installation.
# The service is already stopped and disabled when prerm runs. Not run on upgrades.
define Package/e750-mcu/prerm
#!/bin/sh
[ -z "$${IPKG_INSTROOT}" ] || exit 0

# Default pages, no custom text
/usr/sbin/e750-mcu send '{ "display_mask": "1f", "custom_en": "0" }'

# Login console (after a reboot) and kernel messages on the serial port
sed -i 's|^#e750-mcu#||' /etc/inittab
echo "7 4 1 7" > /proc/sys/kernel/printk

# Wi-Fi networks set by the side switch, unless changed by hand since
changed=
for s in $$(uci -q -X show wireless | sed -n 's/^wireless\.\([^.]*\)\.e750_switch=.*/\1/p'); do
	state="$$(uci -q get "wireless.$$s.e750_switch")"
	[ "$$(uci -q get "wireless.$$s.disabled")" != "$${state#* }" ] || uci set "wireless.$$s.disabled=$${state%% *}"
	uci delete "wireless.$$s.e750_switch"
	changed=1
done
[ -z "$$changed" ] || { uci commit wireless; wifi reload; }
exit 0
endef

define Package/e750-mcu/postrm
#!/bin/sh
[ -z "$${IPKG_INSTROOT}" ] || exit 0
# apk keeps files in /etc that were changed
rm -f /etc/config/e750-mcu /etc/config/e750-mcu.apk-new
rm -f /etc/init.d/e750-mcu /etc/init.d/e750-mcu.apk-new
rm -f /etc/rc.button/BTN_0 /etc/rc.button/BTN_0.apk-new
rm -f /var/run/e750-mcu.json
exit 0
endef

define Build/Compile
endef

define Package/e750-mcu/install
	$(INSTALL_DIR) $(1)/usr/sbin $(1)/etc/init.d $(1)/etc/config $(1)/etc/uci-defaults $(1)/etc/rc.button
	$(INSTALL_BIN) ./files/e750-mcu.uc $(1)/usr/sbin/e750-mcu
	$(INSTALL_BIN) ./files/e750-mcu.init $(1)/etc/init.d/e750-mcu
	$(INSTALL_CONF) ./files/e750-mcu.config $(1)/etc/config/e750-mcu
	$(INSTALL_BIN) ./files/e750-mcu.defaults $(1)/etc/uci-defaults/90-e750-mcu
	$(INSTALL_BIN) ./files/e750-mcu.button $(1)/etc/rc.button/BTN_0
endef

$(eval $(call BuildPackage,e750-mcu))
