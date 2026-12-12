@
@ ephone_test.S
@ ePhone original ARMv6 test program.
@
@ This ROM is not Apple firmware. It proves the CPU, bus, UART and display
@ path without copying any other emulator or guest code.
@

.syntax unified
.arm
.section .text
.global _start

_start:
    b reset                 @ 0x00 reset
    b hang                  @ 0x04 undefined
    b hang                  @ 0x08 supervisor call
    b hang                  @ 0x0c prefetch abort
    b hang                  @ 0x10 data abort
    nop                     @ 0x14 reserved
    b hang                  @ 0x18 IRQ
    b hang                  @ 0x1c FIQ

reset:
    ldr sp, =0x0b000000     @ top of the 64 MB RAM
    ldr r4, =0x30000000     @ 320 x 480 RGB565 framebuffer
    ldr r5, =0x40000000     @ UART data register
    adr r0, message

write_message:
    ldrb r1, [r0], #1
    cmp r1, #0
    beq draw_screen
    strb r1, [r5]
    b write_message

@ Four dark bands make a visible test card and exercise 153,600 stores.
draw_screen:
    adr r8, bands
    mov r6, #0              @ y
band_row:
    mov r10, r6, lsr #7      @ one band for each 128 rows
    add r9, r8, r10, lsl #1  @ halfword index
    ldrh r9, [r9]
    mov r7, #0              @ x
band_pixel:
    strh r9, [r4], #2
    add r7, r7, #1
    cmp r7, #320
    bne band_pixel
    add r6, r6, #1
    cmp r6, #480
    bne band_row

@ Orange square in the centre, like an app tile.
    ldr r0, =0x30000000
    ldr r1, =(192 * 320 + 112) * 2
    add r0, r0, r1
    ldr r9, =0xfd20         @ orange
    mov r2, #96             @ width
    mov r3, #96             @ height
square_row:
    mov r7, #0
square_pixel:
    strh r9, [r0], #2
    add r7, r7, #1
    cmp r7, r2
    bne square_pixel
    add r0, r0, #(320 - 96) * 2
    subs r3, r3, #1
    bne square_row

@ Three dark bars inside the square.
    ldr r0, =0x30000000
    ldr r1, =(208 * 320 + 128) * 2
    add r0, r0, r1
    mov r3, #3
    mov r6, #0              @ bar colour
bar_row:
    mov r2, #64
    mov r7, #0
bar_pixel:
    strh r6, [r0], #2
    add r7, r7, #1
    cmp r7, r2
    bne bar_pixel
    ldr r1, =(24 * 320 - 64) * 2
    add r0, r0, r1
    subs r3, r3, #1
    bne bar_row

@ Tell the host that the run is complete.
    ldr r1, =0x40002000
    mov r2, #1
    str r2, [r1]

hang:
    b hang

.ltorg

bands:
    .hword 0x0861
    .hword 0x10a2
    .hword 0x18e3
    .hword 0x2124

message:
    .asciz "ePhone original ARMv6 engine\r\nTest ROM OK\r\n"

.pool
