/* SPDX-License-Identifier: GPL-2.0-only */
#include "console.h"
#include "idt.h"
#include "kernel.h"
#include "kstring.h"
#include "net.h"
#include "pci.h"
#include "shell.h"

#include <stdint.h>

/* Filled by entry64.S before BSS is cleared. */
extern char saved_cmd[];

void kmain(uint32_t magic, uint32_t mbinfo)
{
    (void)mbinfo;
    console_init();
    idt_init();

    kprintf("si-booter: milestone 1 (boot, PCI ethernet, DHCPv4, shell)\n");
    const char *cmd = saved_cmd;
    int autotest = strstr(cmd, "autotest") != 0;
    kprintf("cmdline: %s\n", cmd[0] ? cmd : "(none)");
    if (magic != 0x2BADB002u)
        kprintf("multiboot magic %x (expected 2badb002)\n", magic);

    pci_scan();
    net_bringup();
    net_print_summary();

    if (autotest) {
        net_print_result_line();
        qemu_exit(g_net.dhcp_ok ? 0 : 1);
    }

    shell_run();
}
