# Attribution

si-booter is GPL-2.0-only. See `LICENSE`.

The register offsets, descriptor layouts, and bit definitions in
`src/igb_regs.h` are stripped from the Linux igb driver at tag **v6.12**:

- `drivers/net/ethernet/intel/igb/e1000_regs.h`
- `drivers/net/ethernet/intel/igb/e1000_defines.h`
- `drivers/net/ethernet/intel/igb/e1000_82575.h`

Those files say:

```
SPDX-License-Identifier: GPL-2.0
Copyright(c) 2007 - 2018 Intel Corporation.
```

Linux's `GPL-2.0` identifier is GPL-2.0-only. The same copyright and
SPDX line are kept at the top of `src/igb_regs.h`. Only the queue-0
offsets and the bits this kernel actually programs were kept.

`src/igb.c` is not a copy of `igb_main.c`. It is a small original driver
that follows the same single-queue order Linux uses in
`igb_configure_tx_ring`, `igb_configure_rx_ring`, `igb_setup_srrctl`,
and `igb_tx_cmd_type` (advanced data descriptor, no checksum offload,
no multi-queue). The I211-specific reset and iNVM MAC read live in
Linux `e1000_i210.c` and are **not** ported. See the comment at the top
of `src/igb.c`.

QEMU 8.2's `hw/net/igb_core.c` was read to see what the emulated 82576
actually accepts (advanced descriptors, queue-enable bits, link bit).
No QEMU source is included. QEMU's igb core is LGPL-2.1-or-later; this
tree does not distribute it.

Nothing else in the tree is taken from another project.
