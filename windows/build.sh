#!/bin/sh
set -eu
cd "$(dirname "$0")"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp launcher.c imports.S apis.inc layout.ld "$work"
{
    printf 'powershell.exe -NoLogo -NoProfile -Command "& {\n'
    printf '%s\n' "\$catalog = @'"
    sed 's/"/\\\"/g' ../apps.json
    printf "'@ | ConvertFrom-Json\n"
    # Keep the embedded PowerShell command within the Windows command-line limit.
    sed 's/^ *//; /^#/d; /^$/d; s/"/\\\"/g' manager.ps1
    printf '\n}"\0'
} | iconv -f UTF-8 -t UTF-16LE > "$work/command.bin"
test "$(wc -c < "$work/command.bin")" -le 65534
output="$PWD/../xiaomi-notify-windows.exe"
cd "$work"
gcc -c -Os -ffreestanding -fshort-wchar -fno-stack-protector -fno-asynchronous-unwind-tables -fpie -mabi=ms -mno-red-zone -maccumulate-outgoing-args launcher.c
as imports.S -o imports.o
ld -T layout.ld -e start launcher.o imports.o -o linked
objcopy -O pe-x86-64 linked linked.obj
bss=$(objdump -h linked | awk '$2==".bss" {print "0x"$4}')
bss_size=$(objdump -h linked | awk '$2==".bss" {print "0x"$3}')
# The PE linker adds .rdata. It must immediately follow the aligned BSS.
rdata=$(printf "0x%x" $(( (bss + bss_size + 4095) / 4096 * 4096 )))
ld -mi386pep --image-base 0x400000 --subsystem console --entry start --disable-reloc-section -s \
    --nxcompat --section-start .rdata="$rdata" --section-start .idata=0x402000 --section-start .data=0x403000 --section-start .bss="$bss" linked.obj -o "$output"
objdump -h "$output" | awk '$1 ~ /^[0-9]+$/ {print $2, "0x" $3, "0x" $4}' > sections
next_address=$((0x401000))
while read -r section size address; do
    if [ "$((address))" -ne "$next_address" ]; then
        echo "Unexpected section offset for $section" >&2
        exit 1
    fi
    next_address=$((address + (size + 4095) / 4096 * 4096))
done < sections
objdump -p "$output" | grep -F 'DLL Name: KERNEL32.dll'
