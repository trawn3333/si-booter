/* SPDX-License-Identifier: GPL-2.0-only */
#pragma once

#include <stdint.h>

struct nic;

/*
 * One small interface for every NIC model:
 *   init, read the station MAC, transmit one frame, poll one received frame.
 * No checksum offload, no multi-queue, polling, 1500-byte MTU, IPv4 only.
 * A later appliance command uses this; it does not grow its own driver.
 */
struct nic_ops {
    const char *name;
    int (*init)(struct nic *nic);
    int (*read_mac)(struct nic *nic, uint8_t mac[6]);
    int (*tx)(struct nic *nic, const void *frame, uint16_t len);
    int (*rx_poll)(struct nic *nic, void *frame, uint16_t cap);
};

struct nic {
    const struct nic_ops *ops;
    uint8_t bus, dev, fn;
    uint16_t vendor, device;
    uint16_t subvendor, subdevice;
    uint8_t mac[6];
    int link_up;
    int up;
    char model[24];
    char fail[96];
    volatile uint32_t *mmio;
};

int igb_matches(uint16_t vendor, uint16_t device);
const char *igb_model_name(uint16_t device);
extern const struct nic_ops igb_nic_ops;
