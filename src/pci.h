/* SPDX-License-Identifier: GPL-2.0-only */
#pragma once

#include <stdint.h>

#define PCI_ETH_MAX 8
#define PCI_MMIO_BASE 0xe0000000u

struct pci_eth {
    uint8_t bus, dev, fn;
    uint16_t vendor, device;
    uint16_t subvendor, subdevice;
    uint8_t class_code;
    uint8_t subclass;
};

extern struct pci_eth pci_eths[PCI_ETH_MAX];
extern int pci_eth_count;
extern int pci_dev_count;

void pci_scan(void);

/* Program BAR0 as a 32-bit (or 64-bit high=0) memory BAR and enable
 * memory space + bus master. Returns the MMIO base, or 0 on failure.
 */
uint32_t pci_enable_mmio(uint8_t bus, uint8_t dev, uint8_t fn, uint32_t preferred);
