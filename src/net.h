/* SPDX-License-Identifier: GPL-2.0-only */
#pragma once

#include "nic.h"

struct net_state {
    int have_nic;
    struct nic nic;
    int attempted;
    int dhcp_ok;
    uint8_t ip[4];
    uint8_t mask[4];
    uint8_t router[4];
    int has_mask;
    int has_router;
    char reason[32];
    char detail[96];
};

extern struct net_state g_net;

void net_bringup(void);
void net_dhcp_retry(void);
void net_print_summary(void);
void net_print_result_line(void);
