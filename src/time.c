/* SPDX-License-Identifier: GPL-2.0-only */
#include "time.h"

#include "io.h"

/*
 * PIT channel 2, mode 0, ~1 ms (1193 counts at 1.193182 MHz).
 * Polling the gate is port I/O, so QEMU can run the igb autoneg timer
 * while we wait. A spin cap keeps a broken PIT from hanging the boot.
 */
void sleep_ms(uint32_t ms)
{
    for (uint32_t i = 0; i < ms; i++) {
        outb(0x43, 0xb0);
        outb(0x42, 0xa9);
        outb(0x42, 0x04);
        uint8_t saved = inb(0x61);
        outb(0x61, (uint8_t)(saved | 0x01));
        for (int spin = 0; spin < 100000; spin++) {
            if (inb(0x61) & 0x20)
                break;
        }
        outb(0x61, (uint8_t)(saved & (uint8_t)~0x01));
    }
}
