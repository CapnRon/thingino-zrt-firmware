# T23 RISC-V ISP coprocessor firmware — milestone 1
CROSS   ?= riscv64-unknown-elf-
CFLAGS  := -march=rv32imac_zicsr -mabi=ilp32 -mcmodel=medany -O2 -Wall \
           -ffreestanding -nostdlib -fno-builtin -Isrc
LDFLAGS := -nostdlib -static -T linker.ld -Wl,--build-id=none -N

OBJS := src/crt0.o src/main.o src/traps.o

all: rvfw.bin

src/%.o: src/%.c
	$(CROSS)gcc $(CFLAGS) -c $< -o $@

src/%.o: src/%.S
	$(CROSS)gcc $(CFLAGS) -c $< -o $@

rvfw.elf: $(OBJS) linker.ld
	$(CROSS)gcc $(CFLAGS) $(LDFLAGS) $(OBJS) -o $@

rvfw.bin: rvfw.elf
	$(CROSS)objcopy -O binary $< $@
	@echo "size: $$(stat -c%s $@) bytes"

clean:
	rm -f src/*.o rvfw.elf rvfw.bin

.PHONY: all clean
