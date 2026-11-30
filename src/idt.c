/* SPDX-License-Identifier: GPL-2.0-only */
#include "idt.h"

#include "console.h"
#include "io.h"

struct idt_entry {
    uint16_t off0;
    uint16_t sel;
    uint8_t ist;
    uint8_t type;
    uint16_t off1;
    uint32_t off2;
    uint32_t zero;
} __attribute__((packed));

static struct idt_entry idt[32];

extern uint64_t isr_table[32];

void exception_handler(uint64_t vector, uint64_t error, uint64_t rip)
{
    /* Serial may not have been programmed if we fault in early boot. */
    console_init();
    kprintf("\nexception %u error %x rip %x\n",
            (unsigned)vector, (unsigned)error, (unsigned)rip);
    for (;;)
        cpu_hlt();
}

void idt_init(void)
{
    for (int i = 0; i < 32; i++) {
        uint64_t h = isr_table[i];
        idt[i].off0 = (uint16_t)(h & 0xffff);
        idt[i].sel = 0x08;
        idt[i].ist = 0;
        idt[i].type = 0x8e;
        idt[i].off1 = (uint16_t)((h >> 16) & 0xffff);
        idt[i].off2 = (uint32_t)(h >> 32);
        idt[i].zero = 0;
    }
    struct {
        uint16_t limit;
        uint64_t base;
    } __attribute__((packed)) idtr = {
        (uint16_t)(sizeof(idt) - 1),
        (uint64_t)(uintptr_t)idt,
    };
    __asm__ volatile("lidt %0" : : "m"(idtr));
}
