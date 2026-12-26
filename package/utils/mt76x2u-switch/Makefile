include $(TOPDIR)/rules.mk

PKG_NAME:=mt76x2u-switch
PKG_VERSION:=1.0
PKG_RELEASE:=1

PKG_LICENSE:=GPL-2.0

include $(INCLUDE_DIR)/package.mk

define Package/mt76x2u-switch
  SECTION:=utils
  CATEGORY:=Utilities
  TITLE:=MediaTek MT7612U USB WiFi mode-switch helper
endef

define Package/mt76x2u-switch/description
  Small static helper and hotplug script that switch MediaTek MT7612U
  USB WiFi adapters from CD-ROM mode (0e8d:2870) to WiFi mode (0e8d:7612).
endef

define Build/Prepare
	mkdir -p $(PKG_BUILD_DIR)
	$(CP) ./src/* $(PKG_BUILD_DIR)/
endef

define Build/Compile
	$(TARGET_CC) $(TARGET_CFLAGS) -Os -s -static -o $(PKG_BUILD_DIR)/mt76x2u-switch $(PKG_BUILD_DIR)/mt76x2u-switch.c
endef

define Package/mt76x2u-switch/install
	$(INSTALL_DIR) $(1)/usr/sbin $(1)/etc/hotplug.d/usb $(1)/etc/init.d
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/mt76x2u-switch $(1)/usr/sbin/mt76x2u-switch
	$(INSTALL_BIN) ./files/mt76x2u-autoswitch.sh $(1)/usr/sbin/mt76x2u-autoswitch.sh
	$(INSTALL_BIN) ./files/mt76x2u-autoswitch.init $(1)/etc/init.d/mt76x2u-autoswitch
	$(INSTALL_BIN) ./files/21-mt76x2u.hotplug $(1)/etc/hotplug.d/usb/21-mt76x2u
endef

$(eval $(call BuildPackage,mt76x2u-switch))
