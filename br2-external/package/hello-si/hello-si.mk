################################################################################
#
# hello-si — example program compiled from the repo into the image
#
################################################################################

HELLO_SI_SITE = $(BR2_EXTERNAL_SI_BOOTER_PATH)/../user/src/hello-si
HELLO_SI_SITE_METHOD = local
HELLO_SI_LICENSE = GPL-2.0-only

define HELLO_SI_BUILD_CMDS
	$(TARGET_CC) $(TARGET_CFLAGS) -Wall -O2 -o $(@D)/hello-si $(@D)/hello-si.c
endef

define HELLO_SI_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/hello-si $(TARGET_DIR)/usr/bin/hello-si
endef

$(eval $(generic-package))
