/* SPDX-License-Identifier: GPL-2.0-only */
/* First bytes of the kernel image at physical 0x200000. */

.section .text.entry
.code64
.global long_mode_start
long_mode_start:
    cld
    movw $0x10, %ax
    movw %ax, %ds
    movw %ax, %es
    movw %ax, %ss
    movw %ax, %fs
    movw %ax, %gs
    /* Stub passed the multiboot magic in edi and the info pointer in esi.
     * Copy the command line before BSS is cleared: QEMU stores it inside
     * the kernel image, and that range is .bss from this linker's point of view.
     */
    movl %edi, %r12d
    movl %esi, %r13d
    movb $0, saved_cmd
    cmpl $0x2BADB002, %r12d
    jne 1f
    testl %r13d, %r13d
    jz 1f
    movl (%r13), %eax
    testl $4, %eax
    jz 1f
    movl 16(%r13), %esi
    testl %esi, %esi
    jz 1f
    movq $saved_cmd, %rdi
    movl $127, %ecx
2:
    movb (%rsi), %al
    movb %al, (%rdi)
    incq %rsi
    incq %rdi
    testb %al, %al
    jz 1f
    decl %ecx
    jnz 2b
    movb $0, (%rdi)
1:
    movq $__bss_start, %rdi
    movq $__bss_end, %rcx
    subq %rdi, %rcx
    xorl %eax, %eax
    rep stosb

    movq $stack_top, %rsp
    andq $-16, %rsp
    movl %r12d, %edi
    movl %r13d, %esi
    call kmain
    cli
1:
    hlt
    jmp 1b

.macro isr_noerr n
.global isr\n
isr\n:
    pushq $0
    pushq $\n
    jmp isr_common
.endm

.macro isr_err n
.global isr\n
isr\n:
    pushq $\n
    jmp isr_common
.endm

.section .text
isr_noerr 0
isr_noerr 1
isr_noerr 2
isr_noerr 3
isr_noerr 4
isr_noerr 5
isr_noerr 6
isr_noerr 7
isr_err 8
isr_noerr 9
isr_err 10
isr_err 11
isr_err 12
isr_err 13
isr_err 14
isr_noerr 15
isr_noerr 16
isr_err 17
isr_noerr 18
isr_noerr 19
isr_noerr 20
isr_err 21
isr_noerr 22
isr_noerr 23
isr_noerr 24
isr_noerr 25
isr_noerr 26
isr_noerr 27
isr_noerr 28
isr_noerr 29
isr_noerr 30
isr_noerr 31

isr_common:
    pushq %rax
    pushq %rcx
    pushq %rdx
    pushq %rsi
    pushq %rdi
    pushq %r8
    pushq %r9
    pushq %r10
    pushq %r11
    movq 72(%rsp), %rdi
    movq 80(%rsp), %rsi
    movq 88(%rsp), %rdx
    call exception_handler
    cli
2:
    hlt
    jmp 2b

.section .rodata
.align 8
.global isr_table
isr_table:
    .quad isr0
    .quad isr1
    .quad isr2
    .quad isr3
    .quad isr4
    .quad isr5
    .quad isr6
    .quad isr7
    .quad isr8
    .quad isr9
    .quad isr10
    .quad isr11
    .quad isr12
    .quad isr13
    .quad isr14
    .quad isr15
    .quad isr16
    .quad isr17
    .quad isr18
    .quad isr19
    .quad isr20
    .quad isr21
    .quad isr22
    .quad isr23
    .quad isr24
    .quad isr25
    .quad isr26
    .quad isr27
    .quad isr28
    .quad isr29
    .quad isr30
    .quad isr31

.section .data
.global saved_cmd
saved_cmd:
    .space 128

.section .note.GNU-stack, "", @progbits

.section .bss
.align 16
stack_bottom:
    .skip 65536
.global stack_top
stack_top:
