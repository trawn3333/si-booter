/* SPDX-License-Identifier: GPL-2.0-only */
#include "shell.h"

#include "console.h"
#include "io.h"
#include "kernel.h"
#include "kstring.h"
#include "net.h"

/*
 * APPLIANCE HOOK
 * Later milestones register distro commands in the table below
 * (for example "serve" to host a site, or an appliance action).
 * Keep the table data-only. The boot path stays PCI + DHCPv4 + this
 * shell. Do not pull a model, a package manager, or a general-purpose
 * userspace in here.
 *
 *   { "serve", "serve a site (not built)", cmd_serve },
 */

struct shell_cmd {
    const char *name;
    const char *help;
    void (*run)(int argc, char **argv);
};

static void cmd_help(int argc, char **argv);
static void cmd_ip(int argc, char **argv);
static void cmd_nic(int argc, char **argv);
static void cmd_dhcp(int argc, char **argv);
static void cmd_echo(int argc, char **argv);
static void cmd_reboot(int argc, char **argv);
static void cmd_halt(int argc, char **argv);

static const struct shell_cmd cmds[] = {
    { "help", "list commands", cmd_help },
    { "ip", "show the DHCP result", cmd_ip },
    { "nic", "show NIC, MAC, PCI id, and link", cmd_nic },
    { "dhcp", "try DHCPv4 again", cmd_dhcp },
    { "echo", "print the rest of the line", cmd_echo },
    { "reboot", "pulse the keyboard-controller reset", cmd_reboot },
    { "halt", "stop the CPU", cmd_halt },
};

static void cmd_help(int argc, char **argv)
{
    (void)argc;
    (void)argv;
    for (unsigned i = 0; i < sizeof cmds / sizeof cmds[0]; i++)
        kprintf("  %s  %s\n", cmds[i].name, cmds[i].help);
    kprintf("appliance commands are added in src/shell.c (APPLIANCE HOOK)\n");
}

static void cmd_ip(int argc, char **argv)
{
    (void)argc;
    (void)argv;
    net_print_summary();
}

static void cmd_nic(int argc, char **argv)
{
    (void)argc;
    (void)argv;
    net_print_summary();
}

static void cmd_dhcp(int argc, char **argv)
{
    (void)argc;
    (void)argv;
    net_dhcp_retry();
}

static void cmd_echo(int argc, char **argv)
{
    for (int i = 1; i < argc; i++) {
        if (i > 1)
            kputc(' ');
        kprintf("%s", argv[i]);
    }
    kputc('\n');
}

static void cmd_reboot(int argc, char **argv)
{
    (void)argc;
    (void)argv;
    machine_reboot();
}

static void cmd_halt(int argc, char **argv)
{
    (void)argc;
    (void)argv;
    machine_halt();
}

static int split(char *s, char **argv, int max)
{
    int n = 0;
    while (*s && n < max) {
        while (*s == ' ')
            s++;
        if (!*s)
            break;
        argv[n++] = s;
        while (*s && *s != ' ')
            s++;
        if (*s)
            *s++ = 0;
    }
    return n;
}

static void dispatch(char *line)
{
    char *argv[8];
    int argc = split(line, argv, 8);
    if (argc == 0)
        return;
    for (unsigned i = 0; i < sizeof cmds / sizeof cmds[0]; i++) {
        if (strcmp(argv[0], cmds[i].name) == 0) {
            cmds[i].run(argc, argv);
            return;
        }
    }
    kprintf("unknown command '%s'\n", argv[0]);
    kprintf("appliance commands are registered in src/shell.c (APPLIANCE HOOK)\n");
}

void shell_run(void)
{
    char line[160];
    int len = 0;
    kprintf("shell ready. Ctrl-C on the host stops QEMU.\n");
    kprintf("si-booter> ");
    for (;;) {
        char c;
        int got = serial_poll(&c);
        if (!got)
            got = kbd_poll(&c);
        if (!got) {
            cpu_pause();
            continue;
        }
        if (c == '\r' || c == '\n') {
            kputc('\n');
            line[len] = 0;
            if (len)
                dispatch(line);
            len = 0;
            kprintf("si-booter> ");
            continue;
        }
        if (c == '\b' || c == 127) {
            if (len) {
                len--;
                kprintf("\b \b");
            }
            continue;
        }
        if ((unsigned char)c >= 32 && (unsigned char)c < 127 && len < (int)sizeof line - 1) {
            line[len++] = c;
            kputc(c);
        }
    }
}
