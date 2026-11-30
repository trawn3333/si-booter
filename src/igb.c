/* SPDX-License-Identifier: GPL-2.0-only */
/*
 * Minimal igb-style NIC driver.
 *
 * The register map and the single-queue programming order come from Linux
 * igb (v6.12): igb_configure_tx_ring, igb_configure_rx_ring, igb_setup_srrctl,
 * and igb_tx_cmd_type in drivers/net/ethernet/intel/igb/igb_main.c.
 * This file is not a line-by-line copy of that driver. It keeps one queue,
 * advanced descriptors, no offload, polling, and a 1500-byte MTU.
 *
 * Developed against QEMU 8.2 -device igb, which emulates 82576 [8086:10c9],
 * not the I211. QEMU's model:
 *   - rejects legacy TX descriptors
 *   - uses the advanced RX writeback even when SRRCTL says legacy
 *   - requires RXDCTL/TXDCTL queue enable, RCTL.EN, TCTL.EN, bus master
 *   - requires STATUS.LU before it will DMA a receive
 *   - arms link autoneg for 500 ms when the VM starts, and does not
 *     restart that timer on CTRL.RST
 * So the normal path does not issue a global reset.
 *
 * I211 [8086:1539] is matched. Linux still uses these queue registers after
 * a chip-specific reset, but the flashless iNVM MAC read and i210 PHY
 * sequence in e1000_i210.c are not ported. If RAL0/RAH0 already has a
 * station address we try the same datapath and say so. That is not a
 * real-hardware result.
 */

#include "nic.h"

#include "console.h"
#include "igb_regs.h"
#include "io.h"
#include "kstring.h"
#include "pci.h"
#include "time.h"

#define RX_N 32
#define TX_N 8
#define RX_BUFSZ 2048

struct igb_rx_desc {
    uint64_t pkt_addr;
    uint64_t hdr_addr;
};

struct igb_tx_desc {
    uint64_t buffer_addr;
    uint32_t cmd_type_len;
    uint32_t olinfo_status;
};

static struct igb_rx_desc rx_ring[RX_N] __attribute__((aligned(128)));
static uint8_t rx_bufs[RX_N][RX_BUFSZ] __attribute__((aligned(128)));
static struct igb_tx_desc tx_ring[TX_N] __attribute__((aligned(128)));
static uint8_t tx_buf[2048] __attribute__((aligned(128)));

static struct nic *bound;
static uint16_t rx_clean;
static uint16_t rx_tail;
static uint16_t tx_tail;
static int chip_i211;

static const struct {
    uint16_t device;
    const char *name;
    int i211;
} igb_ids[] = {
    { E1000_DEV_ID_82576, "82576EB", 0 },
    { E1000_DEV_ID_I211_COPPER, "I211", 1 },
};

static void copy_str(char *dst, size_t cap, const char *src)
{
    size_t i = 0;
    if (cap == 0)
        return;
    while (src[i] && i + 1 < cap) {
        dst[i] = src[i];
        i++;
    }
    dst[i] = 0;
}

int igb_matches(uint16_t vendor, uint16_t device)
{
    if (vendor != 0x8086)
        return 0;
    for (unsigned i = 0; i < sizeof(igb_ids) / sizeof(igb_ids[0]); i++) {
        if (igb_ids[i].device == device)
            return 1;
    }
    return 0;
}

const char *igb_model_name(uint16_t device)
{
    for (unsigned i = 0; i < sizeof(igb_ids) / sizeof(igb_ids[0]); i++) {
        if (igb_ids[i].device == device)
            return igb_ids[i].name;
    }
    return "unknown";
}

static int is_i211(uint16_t device)
{
    for (unsigned i = 0; i < sizeof(igb_ids) / sizeof(igb_ids[0]); i++) {
        if (igb_ids[i].device == device)
            return igb_ids[i].i211;
    }
    return 0;
}

static uint32_t rd(uint32_t off)
{
    return bound->mmio[off >> 2];
}

static void wr(uint32_t off, uint32_t val)
{
    bound->mmio[off >> 2] = val;
}

static uint32_t rx_status(int i)
{
    return *(volatile uint32_t *)((uint8_t *)&rx_ring[i] + 8);
}

static uint16_t rx_length(int i)
{
    return *(volatile uint16_t *)((uint8_t *)&rx_ring[i] + 12);
}

static uint32_t tx_status(int i)
{
    return *(volatile uint32_t *)((uint8_t *)&tx_ring[i] + 12);
}

static int read_station(uint8_t mac[6])
{
    uint32_t ral = rd(E1000_RAL0);
    uint32_t rah = rd(E1000_RAH0);
    if ((rah & E1000_RAH_AV) == 0)
        return -1;
    mac[0] = (uint8_t)(ral);
    mac[1] = (uint8_t)(ral >> 8);
    mac[2] = (uint8_t)(ral >> 16);
    mac[3] = (uint8_t)(ral >> 24);
    mac[4] = (uint8_t)(rah);
    mac[5] = (uint8_t)(rah >> 8);
    if ((mac[0] | mac[1] | mac[2] | mac[3] | mac[4] | mac[5]) == 0)
        return -1;
    return 0;
}

static int igb_read_mac(struct nic *nic, uint8_t mac[6])
{
    if (!nic->mmio)
        return -1;
    struct nic *prev = bound;
    bound = nic;
    int rc = read_station(mac);
    bound = prev ? prev : nic;
    return rc;
}

static void phy_autoneg_restart(void)
{
    /* MII BMCR: restart autoneg, autoneg enable, full duplex, 1000. */
    uint32_t cmd = 0x1340u | (1u << E1000_MDIC_PHY_SHIFT) | E1000_MDIC_OP_WRITE;
    wr(E1000_MDIC, cmd);
}

static int wait_link(int ms)
{
    for (int i = 0; i < ms; i++) {
        if (rd(E1000_STATUS) & E1000_STATUS_LU)
            return 1;
        sleep_ms(1);
    }
    return 0;
}

static void program_rings(void)
{
    memset(rx_ring, 0, sizeof rx_ring);
    memset(tx_ring, 0, sizeof tx_ring);
    for (int i = 0; i < RX_N; i++)
        rx_ring[i].pkt_addr = (uint64_t)(uintptr_t)rx_bufs[i];

    wr(E1000_RXDCTL0, 0);
    wr(E1000_TXDCTL0, 0);

    wr(E1000_RDBAL0, (uint32_t)(uintptr_t)rx_ring);
    wr(E1000_RDBAH0, 0);
    wr(E1000_RDLEN0, RX_N * 16);
    wr(E1000_RDH0, 0);

    wr(E1000_TDBAL0, (uint32_t)(uintptr_t)tx_ring);
    wr(E1000_TDBAH0, 0);
    wr(E1000_TDLEN0, TX_N * 16);
    wr(E1000_TDH0, 0);
    wr(E1000_TDT0, 0);

    /* Linux igb_setup_srrctl: 2 KiB packet buffers, advanced one-buffer. */
    wr(E1000_SRRCTL0, (2048u >> E1000_SRRCTL_BSIZEPKT_SHIFT) |
                          E1000_SRRCTL_DESCTYPE_ADV_ONEBUF);

    rx_clean = 0;
    rx_tail = RX_N - 1;
    tx_tail = 0;

    wr(E1000_RXDCTL0, E1000_RXDCTL_QUEUE_ENABLE | (1u << 16));
    wr(E1000_TXDCTL0, E1000_TXDCTL_QUEUE_ENABLE);

    wr(E1000_RCTL, E1000_RCTL_EN | E1000_RCTL_UPE | E1000_RCTL_MPE |
                       E1000_RCTL_BAM | E1000_RCTL_SECRC);
    wr(E1000_TCTL, rd(E1000_TCTL) | E1000_TCTL_EN | E1000_TCTL_PSP);

    dma_sync();
    wr(E1000_RDT0, rx_tail);
}

static int rings_stuck(void)
{
    uint32_t expect = (uint32_t)(uintptr_t)rx_ring & ~0xfu;
    if (rd(E1000_RDBAL0) != expect)
        return 1;
    if (rd(E1000_RDLEN0) != (RX_N * 16))
        return 1;
    if ((rd(E1000_RXDCTL0) & E1000_RXDCTL_QUEUE_ENABLE) == 0)
        return 1;
    if ((rd(E1000_TXDCTL0) & E1000_TXDCTL_QUEUE_ENABLE) == 0)
        return 1;
    if ((rd(E1000_RCTL) & E1000_RCTL_EN) == 0)
        return 1;
    if ((rd(E1000_TCTL) & E1000_TCTL_EN) == 0)
        return 1;
    return 0;
}

static int igb_init(struct nic *nic)
{
    bound = nic;
    chip_i211 = is_i211(nic->device);
    nic->up = 0;
    nic->link_up = 0;
    copy_str(nic->model, sizeof nic->model, igb_model_name(nic->device));

    uint32_t mmio = pci_enable_mmio(nic->bus, nic->dev, nic->fn, PCI_MMIO_BASE);
    if (mmio == 0) {
        copy_str(nic->fail, sizeof nic->fail, "BAR0 is not a memory BAR");
        return -1;
    }
    nic->mmio = (volatile uint32_t *)(uintptr_t)mmio;
    kprintf("igb0: %s at %02x:%02x.%u mmio %x\n",
            nic->model, nic->bus, nic->dev, nic->fn, mmio);

    if (rd(E1000_CTRL) == 0xffffffffu) {
        copy_str(nic->fail, sizeof nic->fail, "MMIO reads as 0xffffffff");
        return -1;
    }

    if (chip_i211) {
        kprintf("igb0: I211 has no external flash. iNVM/PHY init from Linux e1000_i210.c is not ported.\n");
        kprintf("igb0: queue programming is the 82576 path. Not validated on real I211 hardware.\n");
    }

    if (read_station(nic->mac) != 0 && !chip_i211) {
        /* QEMU reloads the station address on CTRL.RST, then leaves the
         * link down without re-arming autoneg. Kick the PHY after.
         * The reset also wipes IMC and CTRL_EXT, so those are programmed below.
         */
        kprintf("igb0: station address not valid, trying CTRL.RST\n");
        wr(E1000_CTRL, rd(E1000_CTRL) | E1000_CTRL_RST);
        sleep_ms(10);
        phy_autoneg_restart();
    }

    wr(E1000_IMC, 0xffffffffu);
    wr(E1000_CTRL_EXT, rd(E1000_CTRL_EXT) | E1000_CTRL_EXT_DRV_LOAD);

    if (read_station(nic->mac) != 0) {
        if (chip_i211)
            copy_str(nic->fail, sizeof nic->fail,
                     "I211 MAC not in RAL and iNVM read is not implemented");
        else
            copy_str(nic->fail, sizeof nic->fail, "receive address not valid");
        return -1;
    }

    char macs[20];
    fmt_mac(macs, nic->mac);
    kprintf("igb0: mac %s\n", macs);

    program_rings();
    if (rings_stuck()) {
        kprintf("igb0: readback CTRL=%x STATUS=%x RCTL=%x TCTL=%x RDBAL=%x RDLEN=%x RXDCTL=%x TXDCTL=%x\n",
                rd(E1000_CTRL), rd(E1000_STATUS), rd(E1000_RCTL), rd(E1000_TCTL),
                rd(E1000_RDBAL0), rd(E1000_RDLEN0), rd(E1000_RXDCTL0), rd(E1000_TXDCTL0));
        copy_str(nic->fail, sizeof nic->fail, "ring registers did not stick");
        return -1;
    }

    if (!wait_link(1500)) {
        kprintf("igb0: link down after 1500 ms (STATUS=%x), restarting PHY autoneg\n",
                rd(E1000_STATUS));
        phy_autoneg_restart();
        if (!wait_link(1500)) {
            kprintf("igb0: link still down (STATUS=%x). RX will be dropped by the MAC.\n",
                    rd(E1000_STATUS));
        }
    }
    nic->link_up = (rd(E1000_STATUS) & E1000_STATUS_LU) ? 1 : 0;
    kprintf("igb0: link %s STATUS=%x\n", nic->link_up ? "up" : "down", rd(E1000_STATUS));

    nic->up = 1;
    nic->fail[0] = 0;
    return 0;
}

static int igb_tx(struct nic *nic, const void *frame, uint16_t len)
{
    if (!nic->up || nic != bound)
        return -1;
    if (len < 14 || len > 1514)
        return -1;

    uint16_t wire = len < 60 ? 60 : len;
    memset(tx_buf, 0, wire);
    memcpy(tx_buf, frame, len);

    uint16_t idx = tx_tail;
    tx_ring[idx].buffer_addr = (uint64_t)(uintptr_t)tx_buf;
    tx_ring[idx].olinfo_status = 0;
    tx_ring[idx].cmd_type_len = E1000_ADVTXD_DTYP_DATA | E1000_ADVTXD_DCMD_DEXT |
                                E1000_ADVTXD_DCMD_IFCS | E1000_ADVTXD_DCMD_EOP |
                                E1000_ADVTXD_DCMD_RS | wire;
    tx_tail = (uint16_t)((tx_tail + 1) % TX_N);

    dma_sync();
    (void)rd(E1000_TPT); /* clear-on-read */
    wr(E1000_TDT0, tx_tail);

    int done = 0;
    for (int i = 0; i < 100000; i++) {
        dma_sync();
        if (tx_status(idx) & E1000_TXD_STAT_DD) {
            done = 1;
            break;
        }
        inb(0x80);
    }
    if (!done)
        return -1;
    /* TPT counts a packet only after QEMU accepts the descriptor and parses it. */
    if (rd(E1000_TPT) == 0)
        return -1;
    return 0;
}

static void rx_refill(uint16_t idx)
{
    rx_ring[idx].pkt_addr = (uint64_t)(uintptr_t)rx_bufs[idx];
    rx_ring[idx].hdr_addr = 0;
}

static int igb_rx_poll(struct nic *nic, void *frame, uint16_t cap)
{
    if (!nic->up || nic != bound)
        return -1;

    dma_sync();
    if ((rx_status(rx_clean) & E1000_RXD_STAT_DD) == 0)
        return 0;

    uint16_t len = rx_length(rx_clean);
    uint16_t copy = len;
    if (copy > cap)
        copy = cap;
    if (copy)
        memcpy(frame, rx_bufs[rx_clean], copy);

    uint16_t idx = rx_clean;
    rx_refill(idx);
    rx_clean = (uint16_t)((rx_clean + 1) % RX_N);

    /* Tail is exclusive. Advance by one so the refilled descriptor (and the
     * prefilled gap) become available without ever telling the MAC the ring
     * is empty. One slot stays unused, same as Linux igb_desc_unused.
     */
    uint16_t next = (uint16_t)((rx_tail + 1) % RX_N);
    if (next != rx_clean) {
        rx_tail = next;
        dma_sync();
        wr(E1000_RDT0, rx_tail);
    }
    return copy ? (int)copy : 0;
}

const struct nic_ops igb_nic_ops = {
    .name = "igb",
    .init = igb_init,
    .read_mac = igb_read_mac,
    .tx = igb_tx,
    .rx_poll = igb_rx_poll,
};
