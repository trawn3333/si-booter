/* SPDX-License-Identifier: GPL-2.0-only */
/*
 * 32-bit multiboot stub. QEMU's -kernel loader ("Cannot load x86-64 image")
 * only accepts ELF32. This stub enables long mode and jumps to the kernel
 * binary, which is linked at 0x200000 and embedded in .kernel.
 */

.section .text
.code32
.align 4
multiboot_header:
    .long 0x1BADB002
    .long 0x00000003
    .long -(0x1BADB002 + 0x00000003)

.global _start
_start:
    cli
    cld
    movl %eax, mb_magic
    movl %ebx, mb_info

    movl $__stub_bss_start, %edi
    movl $__stub_bss_end, %ecx
    subl %edi, %ecx
    xorl %eax, %eax
    rep stosb

    movl $pdpt, %eax
    orl $3, %eax
    movl %eax, pml4

    movl $pd0, %eax
    orl $3, %eax
    movl %eax, pdpt
    movl $pd1, %eax
    orl $3, %eax
    movl %eax, pdpt+8
    movl $pd2, %eax
    orl $3, %eax
    movl %eax, pdpt+16
    movl $pd3, %eax
    orl $3, %eax
    movl %eax, pdpt+24

    xorl %eax, %eax
    movl $pd0, %edi
    movl $2048, %ecx
1:
    movl $0x83, %edx              /* present, writable, 2 MiB, write-back */
    cmpl $0x80000000, %eax
    jb 2f
    movl $0x9B, %edx              /* same, plus PCD|PWT = uncacheable MMIO */
2:
    orl %eax, %edx
    movl %edx, (%edi)
    movl $0, 4(%edi)
    addl $0x200000, %eax
    addl $8, %edi
    decl %ecx
    jnz 1b

    movl $pml4, %eax
    movl %eax, %cr3

    movl %cr4, %eax
    orl $(1 << 5), %eax
    movl %eax, %cr4

    movl $0xC0000080, %ecx
    rdmsr
    orl $(1 << 8), %eax
    wrmsr

    lgdt gdt_ptr

    movl %cr0, %eax
    orl $0x80000001, %eax
    andl $~0x60000000, %eax
    movl %eax, %cr0

    movl mb_magic, %edi
    movl mb_info, %esi
    ljmpl $0x08, $0x200000

.section .rodata
.align 8
gdt:
    .quad 0
    .quad (1 << 41) | (1 << 43) | (1 << 44) | (1 << 47) | (1 << 53)
    .quad (1 << 41) | (1 << 44) | (1 << 47)
gdt_end:

gdt_ptr:
    .word gdt_end - gdt - 1
    .long gdt

.section .data
mb_magic:
    .long 0
mb_info:
    .long 0

.section .bss
.align 4096
pml4:
    .skip 4096
pdpt:
    .skip 4096
pd0:
    .skip 4096
pd1:
    .skip 4096
pd2:
    .skip 4096
pd3:
    .skip 4096

.section .kernel, "a"
.incbin "build/kernel.bin"
