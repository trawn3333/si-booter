/* SPDX-License-Identifier: GPL-2.0-only */
#pragma once

#include <stdint.h>

void machine_reboot(void);
void machine_halt(void);
void qemu_exit(uint32_t code);
