/* SPDX-License-Identifier: GPL-2.0-only */
#pragma once

#include <stdint.h>

static inline void outb(uint16_t port, uint8_t val)
{
    __asm__ volatile("outb %0, %1" : : "a"(val), "Nd"(port));
}

static inline uint8_t inb(uint16_t port)
{
    uint8_t v;
    __asm__ volatile("inb %1, %0" : "=a"(v) : "Nd"(port));
    return v;
}

static inline void outw(uint16_t port, uint16_t val)
{
    __asm__ volatile("outw %0, %1" : : "a"(val), "Nd"(port));
}

static inline void outl(uint16_t port, uint32_t val)
{
    __asm__ volatile("outl %0, %1" : : "a"(val), "Nd"(port));
}

static inline uint32_t inl(uint16_t port)
{
    uint32_t v;
    __asm__ volatile("inl %1, %0" : "=a"(v) : "Nd"(port));
    return v;
}

/* Descriptor rings and packet buffers are write-back. The NIC DMAs them.
 * wbinvd makes those writes visible and drops stale cache lines before a poll.
 * Needed on KVM; TCG does not model the cache, but the instruction is valid there.
 */
static inline void dma_sync(void)
{
    __asm__ volatile("wbinvd" ::: "memory");
}

static inline void cpu_pause(void)
{
    __asm__ volatile("pause");
}

static inline void cpu_hlt(void)
{
    __asm__ volatile("hlt");
}
