# SPDX-License-Identifier: GPL-2.0-only

include $(TOPDIR)/rules.mk

PKG_NAME:=e750-mcu
PKG_VERSION:=0.2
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
