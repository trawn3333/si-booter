/* SPDX-License-Identifier: GPL-2.0-only */
/*
 * IPv4/UDP/DHCP only. No IPv6, no routing, no sockets.
 * Frames are built and parsed as bytes so nothing depends on alignment.
 */

#include "net.h"

#include "console.h"
#include "kstring.h"
#include "pci.h"
#include "time.h"

struct net_state g_net;

static void set_reason(const char *token, const char *detail)
{
    size_t i = 0;
    while (token[i] && i + 1 < sizeof g_net.reason) {
        g_net.reason[i] = token[i];
        i++;
    }
    g_net.reason[i] = 0;
    i = 0;
    while (detail[i] && i + 1 < sizeof g_net.detail) {
        g_net.detail[i] = detail[i];
        i++;
    }
    g_net.detail[i] = 0;
}

static void put16(uint8_t *p, uint16_t v)
{
    p[0] = (uint8_t)(v >> 8);
    p[1] = (uint8_t)v;
}

static void put32(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)(v >> 24);
    p[1] = (uint8_t)(v >> 16);
    p[2] = (uint8_t)(v >> 8);
    p[3] = (uint8_t)v;
}

static uint16_t get16(const uint8_t *p)
{
    return (uint16_t)((p[0] << 8) | p[1]);
}

static uint16_t checksum(const uint8_t *data, int len)
{
    uint32_t sum = 0;
    int i = 0;
    for (; i + 1 < len; i += 2)
        sum += (uint16_t)((data[i] << 8) | data[i + 1]);
    if (i < len)
        sum += (uint16_t)(data[i] << 8);
    while (sum >> 16)
        sum = (sum & 0xffffu) + (sum >> 16);
    return (uint16_t)~sum;
}

/* DHCP fixed part is padded to 300 bytes, the usual BOOTP minimum. */
#define DHCP_LEN 300
#define FRAME_LEN (14 + 20 + 8 + DHCP_LEN)
#define DHCP_XID 0x0B007E11u

static int build_dhcp(uint8_t *frame, const uint8_t mac[6], int request,
                      const uint8_t *req_ip, const uint8_t *server)
{
    memset(frame, 0, FRAME_LEN);
    memset(frame, 0xff, 6);
    memcpy(frame + 6, mac, 6);
    put16(frame + 12, 0x0800);

    uint8_t *ip = frame + 14;
    ip[0] = 0x45;
    ip[1] = 0;
    put16(ip + 2, 20 + 8 + DHCP_LEN);
    put16(ip + 4, 1);
    ip[8] = 64;
    ip[9] = 17;
    memset(ip + 12, 0, 4);
    memset(ip + 16, 0xff, 4);
    put16(ip + 10, checksum(ip, 20));

    uint8_t *udp = ip + 20;
    put16(udp + 0, 68);
    put16(udp + 2, 67);
    put16(udp + 4, 8 + DHCP_LEN);

    uint8_t *dhcp = udp + 8;
    dhcp[0] = 1; /* BOOTREQUEST */
    dhcp[1] = 1; /* ethernet */
    dhcp[2] = 6;
    put32(dhcp + 4, DHCP_XID);
    put16(dhcp + 10, 0x8000); /* broadcast reply */
    memcpy(dhcp + 28, mac, 6);
    dhcp[236] = 0x63;
    dhcp[237] = 0x82;
    dhcp[238] = 0x53;
    dhcp[239] = 0x63;

    uint8_t *opt = dhcp + 240;
    opt[0] = 53;
    opt[1] = 1;
    opt[2] = request ? 3 : 1;
    opt += 3;
    if (request) {
        opt[0] = 50;
        opt[1] = 4;
        memcpy(opt + 2, req_ip, 4);
        opt += 6;
        opt[0] = 54;
        opt[1] = 4;
        memcpy(opt + 2, server, 4);
        opt += 6;
    }
    *opt = 255;
    return FRAME_LEN;
}

struct dhcp_msg {
    int type;
    uint8_t yiaddr[4];
    uint8_t server[4];
    uint8_t mask[4];
    uint8_t router[4];
    int has_server;
    int has_mask;
    int has_router;
};

static int parse_dhcp(const uint8_t *frame, int len, struct dhcp_msg *out)
{
    memset(out, 0, sizeof *out);
    if (len < 14 + 20 + 8 + 240)
        return 0;
    if (get16(frame + 12) != 0x0800)
        return 0;
    const uint8_t *ip = frame + 14;
    if ((ip[0] >> 4) != 4)
        return 0;
    int ihl = (ip[0] & 0x0f) * 4;
    if (ihl < 20 || 14 + ihl + 8 > len)
        return 0;
    if (ip[9] != 17)
        return 0;
    const uint8_t *udp = ip + ihl;
    if (get16(udp + 0) != 67 || get16(udp + 2) != 68)
        return 0;
    const uint8_t *dhcp = udp + 8;
    const uint8_t *end = frame + len;
    if (dhcp + 240 > end)
        return 0;
    if (dhcp[236] != 0x63 || dhcp[237] != 0x82 || dhcp[238] != 0x53 || dhcp[239] != 0x63)
        return 0;
    uint32_t xid = ((uint32_t)dhcp[4] << 24) | ((uint32_t)dhcp[5] << 16) |
                   ((uint32_t)dhcp[6] << 8) | dhcp[7];
    if (xid != DHCP_XID)
        return 0;
    memcpy(out->yiaddr, dhcp + 16, 4);

    const uint8_t *opt = dhcp + 240;
    while (opt < end && *opt != 255) {
        if (*opt == 0) {
            opt++;
            continue;
        }
        if (opt + 2 > end)
            break;
        uint8_t code = *opt++;
        uint8_t olen = *opt++;
        if (opt + olen > end)
            break;
        if (code == 53 && olen == 1)
            out->type = opt[0];
        else if (code == 54 && olen == 4) {
            memcpy(out->server, opt, 4);
            out->has_server = 1;
        } else if (code == 1 && olen == 4) {
            memcpy(out->mask, opt, 4);
            out->has_mask = 1;
        } else if (code == 3 && olen >= 4) {
            memcpy(out->router, opt, 4);
            out->has_router = 1;
        }
        opt += olen;
    }
    return out->type != 0;
}

static int wait_msg(struct nic *nic, int want, struct dhcp_msg *out, int timeout_ms)
{
    uint8_t buf[1600];
    for (int ms = 0; ms < timeout_ms; ms++) {
        for (int burst = 0; burst < 8; burst++) {
            int n = nic->ops->rx_poll(nic, buf, sizeof buf);
            if (n < 0)
                return -1;
            if (n == 0)
                break;
            if (parse_dhcp(buf, n, out) && out->type == want)
                return 1;
            if (parse_dhcp(buf, n, out) && out->type == 6)
                return -2; /* NAK */
        }
        sleep_ms(1);
    }
    return 0;
}

static void run_dhcp(struct nic *nic)
{
    g_net.attempted = 1;
    g_net.dhcp_ok = 0;
    memset(g_net.ip, 0, 4);
    memset(g_net.mask, 0, 4);
    memset(g_net.router, 0, 4);
    g_net.has_mask = 0;
    g_net.has_router = 0;

    if (!nic->link_up)
        kprintf("dhcp: link is down, trying anyway\n");

    uint8_t frame[FRAME_LEN];
    struct dhcp_msg msg;
    uint8_t offered[4];
    uint8_t server[4];

    for (int attempt = 1; attempt <= 3; attempt++) {
        kprintf("dhcp: DISCOVER (try %d)\n", attempt);
        int flen = build_dhcp(frame, nic->mac, 0, 0, 0);
        if (nic->ops->tx(nic, frame, (uint16_t)flen) != 0) {
            set_reason("tx-failed", "transmit of DHCPDISCOVER was not counted");
            kprintf("dhcp: transmit failed\n");
            return;
        }
        int wr = wait_msg(nic, 2, &msg, 2000);
        if (wr == -2) {
            set_reason("nak", "server sent DHCPNAK");
            kprintf("dhcp: NAK\n");
            return;
        }
        if (wr <= 0)
            continue;

        memcpy(offered, msg.yiaddr, 4);
        if (msg.has_server)
            memcpy(server, msg.server, 4);
        else
            memset(server, 0, 4);
        char ipbuf[16];
        fmt_ip(ipbuf, offered);
        kprintf("dhcp: OFFER %s\n", ipbuf);

        kprintf("dhcp: REQUEST\n");
        flen = build_dhcp(frame, nic->mac, 1, offered, server);
        if (nic->ops->tx(nic, frame, (uint16_t)flen) != 0) {
            set_reason("tx-failed", "transmit of DHCPREQUEST was not counted");
            kprintf("dhcp: transmit failed\n");
            return;
        }
        wr = wait_msg(nic, 5, &msg, 2000);
        if (wr == -2) {
            set_reason("nak", "server sent DHCPNAK");
            kprintf("dhcp: NAK\n");
            return;
        }
        if (wr <= 0) {
            set_reason("no-ack", "timed out waiting for DHCPACK");
            kprintf("dhcp: no ACK\n");
            return;
        }

        memcpy(g_net.ip, msg.yiaddr, 4);
        if (msg.has_mask) {
            memcpy(g_net.mask, msg.mask, 4);
            g_net.has_mask = 1;
        }
        if (msg.has_router) {
            memcpy(g_net.router, msg.router, 4);
            g_net.has_router = 1;
        } else if (msg.has_server) {
            memcpy(g_net.router, msg.server, 4);
            g_net.has_router = 1;
        }
        g_net.dhcp_ok = 1;
        set_reason("ok", "DHCPACK");
        fmt_ip(ipbuf, g_net.ip);
        kprintf("dhcp: ACK %s\n", ipbuf);
        return;
    }

    if (!nic->link_up)
        set_reason("link-down", "no DHCPOFFER and the link was down");
    else
        set_reason("no-offer", "timed out waiting for DHCPOFFER");
    kprintf("dhcp: no OFFER\n");
}

void net_print_summary(void)
{
    if (!g_net.have_nic) {
        kprintf("network: DHCP not attempted (%s)\n", g_net.detail);
        if (pci_eth_count == 0) {
            kprintf("  no network controller was found on PCI\n");
        } else {
            kprintf("  network controllers seen:\n");
            for (int i = 0; i < pci_eth_count; i++) {
                struct pci_eth *e = &pci_eths[i];
                kprintf("  %02x:%02x.%u %04x:%04x subsystem %04x:%04x\n",
                        e->bus, e->dev, e->fn, e->vendor, e->device,
                        e->subvendor, e->subdevice);
            }
        }
        return;
    }

    struct nic *nic = &g_net.nic;
    char mac[20];
    fmt_mac(mac, nic->mac);
    if (g_net.dhcp_ok) {
        char ip[16], mask[16], gw[16];
        fmt_ip(ip, g_net.ip);
        kprintf("network: DHCP got an address\n");
        kprintf("  ip: %s", ip);
        if (g_net.has_mask) {
            fmt_ip(mask, g_net.mask);
            kprintf("  mask: %s", mask);
        }
        if (g_net.has_router) {
            fmt_ip(gw, g_net.router);
            kprintf("  router: %s", gw);
        }
        kprintf("\n");
    } else if (!g_net.attempted) {
        kprintf("network: DHCP not attempted (%s)\n", g_net.detail);
    } else {
        kprintf("network: DHCP failed (%s)\n", g_net.detail);
    }
    kprintf("  interface: igb0\n");
    kprintf("  mac: %s\n", mac);
    kprintf("  pci: %02x:%02x.%u %04x:%04x subsystem %04x:%04x (%s)\n",
            nic->bus, nic->dev, nic->fn, nic->vendor, nic->device,
            nic->subvendor, nic->subdevice, nic->model);
    kprintf("  link: %s\n", nic->link_up ? "up" : "down");
}

void net_print_result_line(void)
{
    if (g_net.dhcp_ok) {
        char ip[16], mask[16], gw[16], mac[20];
        fmt_ip(ip, g_net.ip);
        fmt_ip(mask, g_net.has_mask ? g_net.mask : (const uint8_t *)"\0\0\0\0");
        fmt_ip(gw, g_net.has_router ? g_net.router : (const uint8_t *)"\0\0\0\0");
        fmt_mac(mac, g_net.nic.mac);
        kprintf("SI-BOOTER-RESULT dhcp=ok ip=%s mask=%s router=%s mac=%s pci=%04x:%04x loc=%02x:%02x.%u\n",
                ip,
                g_net.has_mask ? mask : "none",
                g_net.has_router ? gw : "none",
                mac,
                g_net.nic.vendor, g_net.nic.device,
                g_net.nic.bus, g_net.nic.dev, g_net.nic.fn);
        return;
    }
    kprintf("SI-BOOTER-RESULT dhcp=fail reason=%s\n", g_net.reason[0] ? g_net.reason : "unknown");
}

static void attach_and_dhcp(void)
{
    g_net.have_nic = 0;
    g_net.attempted = 0;
    g_net.dhcp_ok = 0;
    g_net.reason[0] = 0;
    g_net.detail[0] = 0;

    struct pci_eth *chosen = 0;
    for (int i = 0; i < pci_eth_count; i++) {
        if (igb_matches(pci_eths[i].vendor, pci_eths[i].device)) {
            chosen = &pci_eths[i];
            break;
        }
    }
    if (!chosen) {
        if (pci_eth_count == 0)
            set_reason("no-ethernet", "no network controller on PCI");
        else
            set_reason("no-supported-nic", "network controller is not an igb id this build drives");
        return;
    }

    struct nic *nic = &g_net.nic;
    memset(nic, 0, sizeof *nic);
    nic->ops = &igb_nic_ops;
    nic->bus = chosen->bus;
    nic->dev = chosen->dev;
    nic->fn = chosen->fn;
    nic->vendor = chosen->vendor;
    nic->device = chosen->device;
    nic->subvendor = chosen->subvendor;
    nic->subdevice = chosen->subdevice;

    if (nic->ops->init(nic) != 0) {
        set_reason("init-failed", nic->fail[0] ? nic->fail : "igb init failed");
        g_net.have_nic = 1; /* we know which device, init just failed */
        kprintf("igb0: init failed: %s\n", g_net.detail);
        return;
    }
    g_net.have_nic = 1;
    run_dhcp(nic);
}

void net_bringup(void)
{
    attach_and_dhcp();
}

void net_dhcp_retry(void)
{
    if (!g_net.have_nic || !g_net.nic.up) {
        kprintf("dhcp: no igb interface is up\n");
        return;
    }
    run_dhcp(&g_net.nic);
    net_print_summary();
}
