/* SPDX-License-Identifier: GPL-2.0-only */
#include "kernel.h"

#include "console.h"
#include "io.h"

void machine_reboot(void)
{
    kprintf("rebooting\n");
    for (int i = 0; i < 100000; i++) {
        if ((inb(0x64) & 0x02) == 0)
            break;
    }
    outb(0x64, 0xfe);
    for (;;)
        cpu_hlt();
}

void machine_halt(void)
{
    kprintf("halted\n");
    for (;;) {
        __asm__ volatile("cli");
        cpu_hlt();
    }
}

/* QEMU isa-debug-exit: the process exits with (code << 1) | 1. */
void qemu_exit(uint32_t code)
{
    outl(0xf4, code);
    for (;;)
        cpu_hlt();
}
