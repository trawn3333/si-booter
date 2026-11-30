/* SPDX-License-Identifier: GPL-2.0-only */
#pragma once

#include <stdint.h>

void idt_init(void);
void exception_handler(uint64_t vector, uint64_t error, uint64_t rip);
