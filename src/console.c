/* SPDX-License-Identifier: GPL-2.0-only */
#include "console.h"

#include "io.h"

#define COM1 0x3f8
#define VGA  ((volatile unsigned short *)0xb8000)
#define VGA_COLS 80
#define VGA_ROWS 25

static int vga_row;
static int vga_col;
static int vga_on = 1;

static void serial_init(void)
{
    outb(COM1 + 1, 0x00);
    outb(COM1 + 3, 0x80);
    outb(COM1 + 0, 0x01); /* 115200 */
    outb(COM1 + 1, 0x00);
    outb(COM1 + 3, 0x03);
    outb(COM1 + 2, 0xc7);
    outb(COM1 + 4, 0x0b);
}

static void serial_putc(char c)
{
    for (int i = 0; i < 100000; i++) {
        if (inb(COM1 + 5) & 0x20)
            break;
    }
    outb(COM1 + 0, (unsigned char)c);
}

static void vga_putc(char c)
{
    if (!vga_on)
        return;
    if (c == '\r') {
        vga_col = 0;
        return;
    }
    if (c == '\n') {
        vga_col = 0;
        vga_row++;
    } else {
        VGA[vga_row * VGA_COLS + vga_col] = (unsigned short)((0x07 << 8) | (unsigned char)c);
        vga_col++;
        if (vga_col >= VGA_COLS) {
            vga_col = 0;
            vga_row++;
        }
    }
    if (vga_row >= VGA_ROWS) {
        for (int i = 0; i < (VGA_ROWS - 1) * VGA_COLS; i++)
            VGA[i] = VGA[i + VGA_COLS];
        for (int i = (VGA_ROWS - 1) * VGA_COLS; i < VGA_ROWS * VGA_COLS; i++)
            VGA[i] = (unsigned short)(0x07 << 8);
        vga_row = VGA_ROWS - 1;
    }
}

void console_init(void)
{
    serial_init();
    vga_row = 0;
    vga_col = 0;
    for (int i = 0; i < VGA_COLS * VGA_ROWS; i++)
        VGA[i] = (unsigned short)(0x07 << 8);
    /* Drop anything the firmware left in the keyboard buffer. */
    while (inb(0x64) & 0x01)
        (void)inb(0x60);
}

void kputc(char c)
{
    if (c == '\n')
        serial_putc('\r');
    serial_putc(c);
    vga_putc(c);
}

static void kputs(const char *s)
{
    while (*s)
        kputc(*s++);
}

static void print_udec(unsigned v)
{
    char tmp[16];
    int i = 0;
    if (v == 0) {
        kputc('0');
        return;
    }
    while (v) {
        tmp[i++] = (char)('0' + (v % 10));
        v /= 10;
    }
    while (i--)
        kputc(tmp[i]);
}

static void print_hex(unsigned v, int width)
{
    static const char hex[] = "0123456789abcdef";
    char tmp[8];
    int i;
    for (i = 7; i >= 0; i--) {
        tmp[i] = hex[v & 0xf];
        v >>= 4;
    }
    int start = 8 - width;
    if (start < 0)
        start = 0;
    /* Drop leading zeros unless a width was requested. */
    if (width == 0) {
        start = 0;
        while (start < 7 && tmp[start] == '0')
            start++;
    }
    for (i = start; i < 8; i++)
        kputc(tmp[i]);
}

void kvprintf(const char *fmt, va_list ap)
{
    while (*fmt) {
        if (*fmt != '%') {
            kputc(*fmt++);
            continue;
        }
        fmt++;
        int width = 0;
        if (*fmt == '0' && fmt[1] >= '1' && fmt[1] <= '8' && fmt[2] == 'x') {
            width = fmt[1] - '0';
            fmt += 2;
        }
        switch (*fmt++) {
        case 's': {
            const char *s = va_arg(ap, const char *);
            kputs(s ? s : "(null)");
            break;
        }
        case 'c':
            kputc((char)va_arg(ap, int));
            break;
        case 'd': {
            int v = va_arg(ap, int);
            if (v < 0) {
                kputc('-');
                v = -v;
            }
            print_udec((unsigned)v);
            break;
        }
        case 'u':
            print_udec(va_arg(ap, unsigned));
            break;
        case 'x':
            print_hex(va_arg(ap, unsigned), width);
            break;
        case '%':
            kputc('%');
            break;
        default:
            kputc('?');
            break;
        }
    }
}

void kprintf(const char *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    kvprintf(fmt, ap);
    va_end(ap);
}

int serial_poll(char *out)
{
    if ((inb(COM1 + 5) & 0x01) == 0)
        return 0;
    *out = (char)inb(COM1);
    return 1;
}

int kbd_poll(char *out)
{
    static int ext;
    static const char map[128] = {
        [0x02] = '1', [0x03] = '2', [0x04] = '3', [0x05] = '4',
        [0x06] = '5', [0x07] = '6', [0x08] = '7', [0x09] = '8',
        [0x0a] = '9', [0x0b] = '0', [0x0c] = '-', [0x0d] = '=',
        [0x10] = 'q', [0x11] = 'w', [0x12] = 'e', [0x13] = 'r',
        [0x14] = 't', [0x15] = 'y', [0x16] = 'u', [0x17] = 'i',
        [0x18] = 'o', [0x19] = 'p',
        [0x1e] = 'a', [0x1f] = 's', [0x20] = 'd', [0x21] = 'f',
        [0x22] = 'g', [0x23] = 'h', [0x24] = 'j', [0x25] = 'k',
        [0x26] = 'l',
        [0x2c] = 'z', [0x2d] = 'x', [0x2e] = 'c', [0x2f] = 'v',
        [0x30] = 'b', [0x31] = 'n', [0x32] = 'm', [0x39] = ' ',
    };

    if ((inb(0x64) & 0x01) == 0)
        return 0;
    unsigned char sc = inb(0x60);
    if (sc == 0xe0) {
        ext = 1;
        return 0;
    }
    if (ext) {
        ext = 0;
        return 0;
    }
    if (sc & 0x80)
        return 0;
    if (sc == 0x1c) {
        *out = '\n';
        return 1;
    }
    if (sc == 0x0e) {
        *out = '\b';
        return 1;
    }
    if (sc < 128 && map[sc]) {
        *out = map[sc];
        return 1;
    }
    return 0;
}

void fmt_mac(char *out, const unsigned char mac[6])
{
    static const char h[] = "0123456789abcdef";
    for (int i = 0; i < 6; i++) {
        if (i)
            *out++ = ':';
        *out++ = h[mac[i] >> 4];
        *out++ = h[mac[i] & 0xf];
    }
    *out = 0;
}

void fmt_ip(char *out, const unsigned char ip[4])
{
    /* Small decimal writer, no snprintf. */
    char *p = out;
    for (int i = 0; i < 4; i++) {
        unsigned v = ip[i];
        char tmp[3];
        int n = 0;
        if (i)
            *p++ = '.';
        if (v == 0) {
            *p++ = '0';
            continue;
        }
        while (v) {
            tmp[n++] = (char)('0' + (v % 10));
            v /= 10;
        }
        while (n--)
            *p++ = tmp[n];
    }
    *p = 0;
}
