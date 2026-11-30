OUTPUT_FORMAT(elf32-i386)
OUTPUT_ARCH(i386)
ENTRY(_start)

/* ELF32 multiboot image. QEMU -kernel rejects ELF64.
 * The stub lives at 1 MiB. The 64-bit kernel binary is loaded at 2 MiB.
 */
SECTIONS
{
    . = 0x100000;

    .text : {
        *(.text .text.*)
        *(.rodata .rodata.*)
        *(.data .data.*)
    }

    .bss : {
        __stub_bss_start = .;
        *(.bss .bss.*)
        *(COMMON)
        __stub_bss_end = .;
    }

    . = 0x200000;
    .kernel : {
        *(.kernel)
    }

    /DISCARD/ : {
        *(.eh_frame .eh_frame_hdr)
        *(.comment)
        *(.note .note.*)
    }
}
