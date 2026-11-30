/* SPDX-License-Identifier: GPL-2.0-only */
#pragma once

#include <stdarg.h>
#include <stddef.h>

void console_init(void);
void kputc(char c);
void kprintf(const char *fmt, ...);
void kvprintf(const char *fmt, va_list ap);

/* Return 1 and write a character when input is waiting. Never blocks. */
int serial_poll(char *out);
int kbd_poll(char *out);

void fmt_mac(char *out, const unsigned char mac[6]);
void fmt_ip(char *out, const unsigned char ip[4]);
