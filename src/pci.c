/* SPDX-License-Identifier: GPL-2.0-only */
#include "pci.h"

#include "console.h"
#include "io.h"

struct pci_eth pci_eths[PCI_ETH_MAX];
int pci_eth_count;
int pci_dev_count;

static uint32_t cfg_addr(uint8_t bus, uint8_t dev, uint8_t fn, uint8_t off)
{
    return (1u << 31) | ((uint32_t)bus << 16) | ((uint32_t)dev << 11) |
           ((uint32_t)fn << 8) | (off & 0xfcu);
}

static uint32_t pci_read32(uint8_t bus, uint8_t dev, uint8_t fn, uint8_t off)
{
    outl(0xcf8, cfg_addr(bus, dev, fn, off));
    return inl(0xcfc);
}

static void pci_write32(uint8_t bus, uint8_t dev, uint8_t fn, uint8_t off, uint32_t val)
{
    outl(0xcf8, cfg_addr(bus, dev, fn, off));
    outl(0xcfc, val);
}

static int slot_present(uint8_t bus, uint8_t dev, uint8_t fn)
{
    uint32_t id = pci_read32(bus, dev, fn, 0);
    return id != 0xffffffffu && id != 0;
}

/* Give every PCI-to-PCI bridge a memory window that covers PCI_MMIO_BASE. */
static void prepare_bridges(void)
{
    for (int bus = 0; bus < 16; bus++) {
        for (int dev = 0; dev < 32; dev++) {
            if (!slot_present((uint8_t)bus, (uint8_t)dev, 0))
                continue;
            uint32_t ht = pci_read32((uint8_t)bus, (uint8_t)dev, 0, 0x0c);
            int multi = (ht >> 16) & 0x80;
            int nfn = multi ? 8 : 1;
            for (int fn = 0; fn < nfn; fn++) {
                if (!slot_present((uint8_t)bus, (uint8_t)dev, (uint8_t)fn))
                    continue;
                uint32_t h = pci_read32((uint8_t)bus, (uint8_t)dev, (uint8_t)fn, 0x0c);
                uint8_t hdr = (uint8_t)((h >> 16) & 0x7f);
                if (hdr != 0x01)
                    continue;
                uint32_t cmd = pci_read32((uint8_t)bus, (uint8_t)dev, (uint8_t)fn, 4) & 0xffffu;
                pci_write32((uint8_t)bus, (uint8_t)dev, (uint8_t)fn, 4, cmd | 0x7u);
                /* Base 0xE0000000, limit through 0xE01FFFFF (1 MiB units). */
                pci_write32((uint8_t)bus, (uint8_t)dev, (uint8_t)fn, 0x20, 0xe010e000u);
            }
        }
    }
}

void pci_scan(void)
{
    pci_eth_count = 0;
    pci_dev_count = 0;
    prepare_bridges();

    for (int bus = 0; bus < 16; bus++) {
        for (int dev = 0; dev < 32; dev++) {
            if (!slot_present((uint8_t)bus, (uint8_t)dev, 0))
                continue;
            uint32_t ht = pci_read32((uint8_t)bus, (uint8_t)dev, 0, 0x0c);
            int multi = (ht >> 16) & 0x80;
            int nfn = multi ? 8 : 1;
            for (int fn = 0; fn < nfn; fn++) {
                if (!slot_present((uint8_t)bus, (uint8_t)dev, (uint8_t)fn))
                    continue;
                uint32_t id = pci_read32((uint8_t)bus, (uint8_t)dev, (uint8_t)fn, 0);
                uint32_t cr = pci_read32((uint8_t)bus, (uint8_t)dev, (uint8_t)fn, 8);
                uint32_t h = pci_read32((uint8_t)bus, (uint8_t)dev, (uint8_t)fn, 0x0c);
                uint8_t hdr = (uint8_t)((h >> 16) & 0x7f);
                uint16_t vendor = (uint16_t)(id & 0xffff);
                uint16_t device = (uint16_t)(id >> 16);
                uint8_t class_code = (uint8_t)(cr >> 24);
                uint8_t subclass = (uint8_t)(cr >> 16);
                uint8_t prog = (uint8_t)(cr >> 8);
                uint16_t sv = 0, sd = 0;
                if (hdr == 0) {
                    uint32_t ss = pci_read32((uint8_t)bus, (uint8_t)dev, (uint8_t)fn, 0x2c);
                    sv = (uint16_t)(ss & 0xffff);
                    sd = (uint16_t)(ss >> 16);
                }
                pci_dev_count++;
                kprintf("pci %02x:%02x.%u %04x:%04x class %02x%02x%02x",
                        bus, dev, fn, vendor, device, class_code, subclass, prog);
                if (hdr == 0)
                    kprintf(" subsystem %04x:%04x", sv, sd);
                if (class_code == 0x02)
                    kprintf(" network");
                kprintf("\n");

                if (class_code == 0x02 && pci_eth_count < PCI_ETH_MAX) {
                    struct pci_eth *e = &pci_eths[pci_eth_count++];
                    e->bus = (uint8_t)bus;
                    e->dev = (uint8_t)dev;
                    e->fn = (uint8_t)fn;
                    e->vendor = vendor;
                    e->device = device;
                    e->subvendor = sv;
                    e->subdevice = sd;
                    e->class_code = class_code;
                    e->subclass = subclass;
                }
            }
        }
    }
    kprintf("pci: %d device(s), %d network controller(s)\n", pci_dev_count, pci_eth_count);
}

uint32_t pci_enable_mmio(uint8_t bus, uint8_t dev, uint8_t fn, uint32_t preferred)
{
    uint32_t cmd = pci_read32(bus, dev, fn, 4) & 0xffffu;
    /* Drop memory decode while the BAR is rewritten. Upper half stays 0
     * so status bits (write-1-to-clear) are left alone.
     */
    pci_write32(bus, dev, fn, 4, cmd & ~0x2u);

    pci_write32(bus, dev, fn, 0x10, 0xffffffffu);
    uint32_t sz = pci_read32(bus, dev, fn, 0x10);
    if (sz == 0 || (sz & 1u))
        return 0;
    int is64 = ((sz >> 1) & 3) == 2;
    if ((sz & ~0xfu) == 0)
        return 0;

    pci_write32(bus, dev, fn, 0x10, preferred);
    if (is64)
        pci_write32(bus, dev, fn, 0x14, 0);
    pci_write32(bus, dev, fn, 4, (cmd | 0x6u) & 0xffffu);

    uint32_t bar = pci_read32(bus, dev, fn, 0x10);
    return bar & ~0xfu;
}
