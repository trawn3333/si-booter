# Freestanding x86_64 kernel wrapped in an ELF32 multiboot stub.
# QEMU -kernel on x86 rejects ELF64 ("give a 32bit one").

BUILD := build
CC := gcc
LD := ld

CFLAGS := -std=gnu11 -ffreestanding -fno-stack-protector -fno-pic -fno-pie \
	-fno-asynchronous-unwind-tables -fno-unwind-tables -fno-builtin \
	-mno-red-zone -mgeneral-regs-only -m64 -O2 -Wall -Wextra -Werror \
	-Isrc

KSRCS := src/kmain.c src/console.c src/string.c src/pci.c src/time.c \
	src/idt.c src/machine.c src/igb.c src/net.c src/shell.c

KOBJS := $(BUILD)/entry64.o $(patsubst src/%.c,$(BUILD)/%.o,$(KSRCS))

.PHONY: all clean test

all: $(BUILD)/si-booter.elf

$(BUILD)/si-booter.elf: $(BUILD)/boot32.o linker32.ld | $(BUILD)
	$(LD) -m elf_i386 -nostdlib -static -T linker32.ld -o $@ $(BUILD)/boot32.o

$(BUILD)/boot32.o: src/boot32.S $(BUILD)/kernel.bin | $(BUILD)
	$(CC) -m32 -ffreestanding -c src/boot32.S -o $@

$(BUILD)/kernel.bin: $(BUILD)/kernel.elf
	objcopy -O binary $< $@

$(BUILD)/kernel.elf: $(KOBJS) linker64.ld
	$(LD) -nostdlib -static -z max-page-size=0x1000 -T linker64.ld -o $@ $(KOBJS)

$(BUILD)/entry64.o: src/entry64.S | $(BUILD)
	$(CC) -m64 -c $< -o $@

$(BUILD)/%.o: src/%.c src/*.h | $(BUILD)
	$(CC) $(CFLAGS) -c $< -o $@

$(BUILD):
	mkdir -p $(BUILD)

clean:
	rm -rf $(BUILD)

test: all
	./scripts/run-qemu.sh test
