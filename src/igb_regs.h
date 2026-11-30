/* SPDX-License-Identifier: GPL-2.0-only */
/* Copyright(c) 2007 - 2018 Intel Corporation. */
/*
 * Queue-0 register offsets and the descriptor bits this kernel programs.
 * Stripped from the Linux igb driver (v6.12):
 *   drivers/net/ethernet/intel/igb/e1000_regs.h
 *   drivers/net/ethernet/intel/igb/e1000_defines.h
 *   drivers/net/ethernet/intel/igb/e1000_82575.h
 * The Linux macros are E1000_RDBAL(n) and friends; n = 0 is what is kept.
 * See ATTRIBUTION.md. Do not treat this file as a full 82576 register map.
 */

#define E1000_CTRL      0x00000
#define E1000_STATUS    0x00008
#define E1000_CTRL_EXT  0x00018
#define E1000_MDIC      0x00020
#define E1000_IMC       0x000D8
#define E1000_RCTL      0x00100
#define E1000_TCTL      0x00400
#define E1000_TPT       0x040D4

#define E1000_RDBAL0    0x02800
#define E1000_RDBAH0    0x02804
#define E1000_RDLEN0    0x02808
#define E1000_SRRCTL0   0x0280C
#define E1000_RDH0      0x02810
#define E1000_RDT0      0x02818
#define E1000_RXDCTL0   0x02828

#define E1000_TDBAL0    0x03800
#define E1000_TDBAH0    0x03804
#define E1000_TDLEN0    0x03808
#define E1000_TDH0      0x03810
#define E1000_TDT0      0x03818
#define E1000_TXDCTL0   0x03828

#define E1000_RAL0      0x05400
#define E1000_RAH0      0x05404

#define E1000_CTRL_RST  0x04000000
#define E1000_CTRL_EXT_DRV_LOAD 0x10000000

#define E1000_STATUS_LU 0x00000002

#define E1000_RCTL_EN    0x00000002
#define E1000_RCTL_UPE   0x00000008
#define E1000_RCTL_MPE   0x00000010
#define E1000_RCTL_BAM   0x00008000
#define E1000_RCTL_SECRC 0x04000000

#define E1000_TCTL_EN  0x00000002
#define E1000_TCTL_PSP 0x00000008

#define E1000_RAH_AV 0x80000000

/* Advanced-descriptor command bits. QEMU's igb model does not implement
 * legacy transmit descriptors (it logs a TODO and drops them).
 */
#define E1000_ADVTXD_DTYP_DATA 0x00300000
#define E1000_ADVTXD_DCMD_EOP  0x01000000
#define E1000_ADVTXD_DCMD_IFCS 0x02000000
#define E1000_ADVTXD_DCMD_RS   0x08000000
#define E1000_ADVTXD_DCMD_DEXT 0x20000000

#define E1000_TXD_STAT_DD 0x00000001
#define E1000_RXD_STAT_DD 0x00000001

#define E1000_SRRCTL_BSIZEPKT_SHIFT      10
#define E1000_SRRCTL_DESCTYPE_ADV_ONEBUF 0x02000000

#define E1000_TXDCTL_QUEUE_ENABLE 0x02000000
#define E1000_RXDCTL_QUEUE_ENABLE 0x02000000

#define E1000_MDIC_OP_WRITE  0x04000000
#define E1000_MDIC_PHY_SHIFT 21

/* Linux igb pci ids this milestone cares about. */
#define E1000_DEV_ID_82576      0x10C9
#define E1000_DEV_ID_I211_COPPER 0x1539
