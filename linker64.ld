OUTPUT_FORMAT(elf64-x86-64)
OUTPUT_ARCH(i386:x86-64)
ENTRY(long_mode_start)

/* Linked at 2 MiB. The multiboot stub identity-maps this and jumps to it.
 * objcopy -O binary turns the load image into the blob embedded in the stub.
 */
PHDRS
{
    text PT_LOAD FLAGS(5); /* read + execute */
    data PT_LOAD FLAGS(6); /* read + write */
}

SECTIONS
{
    . = 0x200000;

    .text : {
        *(.text.entry)
        *(.text .text.*)
    } :text

    .rodata ALIGN(16) : {
        *(.rodata .rodata.*)
    } :text

    .data ALIGN(16) : {
        *(.data .data.*)
    } :data

    .bss ALIGN(16) : {
        __bss_start = .;
        *(.bss .bss.*)
        *(COMMON)
        . = ALIGN(16);
        __bss_end = .;
    } :data

    /DISCARD/ : {
        *(.eh_frame .eh_frame_hdr)
        *(.comment)
        *(.note .note.*)
        *(.gnu.build-id)
    }
}
