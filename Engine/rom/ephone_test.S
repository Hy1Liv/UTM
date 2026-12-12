@
@ ephone_test.S
@ ePhone original ARMv6 S5L8900 platform test.
@
@ This ROM is not Apple firmware. It proves the CPU (ARM and Thumb), UART0,
@ VIC, timer, NAND command/FIFO path, CLCD window and display path with a
@ program written for this project. It does not boot iPhone OS.
@

.syntax unified
.arm
.section .text
.global _start

.equ RAM_TOP,        0x0B000000
.equ IRQ_STACK,      0x0B001000
.equ FB_BASE,        0x30000000
.equ UART0_BASE,     0x3CC00000
.equ UART_TX,        0x20
.equ TIMER_BASE,     0x3E200000
.equ TIMER_TICK_LOW, 0x84
.equ VIC0_BASE,      0x38E00000
.equ VIC_ENABLE,     0x10
.equ VIC_SOFT,       0x18
.equ VIC_SOFT_CLEAR, 0x1C
.equ VIC_VECTORS,    0x100
.equ VIC_ADDRESS,    0xF00
.equ NAND_BASE,      0x38A00000
.equ NAND_CMD,       0x08
.equ NAND_ADDR0,     0x0C
.equ NAND_ADDR1,     0x10
.equ NAND_FIFO,      0x80
.equ NAND_STATUS,    0x48
.equ LCD_BASE,       0x38900000
.equ LCD_WIN1_BASE,  0x58
.equ LCD_ENABLE,     0x14
.equ LCD_VIDCON0,    0x200
.equ HALT_BASE,      0x3F000000

_start:
    b reset                 @ 0x00 reset
    b hang                  @ 0x04 undefined
    b hang                  @ 0x08 supervisor call
    b hang                  @ 0x0c prefetch abort
    b hang                  @ 0x10 data abort
    nop                     @ 0x14 reserved
    b irq                   @ 0x18 IRQ
    b hang                  @ 0x1c FIQ

reset:
    ldr sp, =RAM_TOP
    ldr r4, =FB_BASE
    ldr r5, =UART0_BASE

    @ Give IRQ mode its own stack before any interrupt is enabled.
    mrs r0, cpsr
    bic r0, r0, #0x1F
    orr r0, r0, #0x12
    msr cpsr_c, r0
    ldr sp, =IRQ_STACK
    bic r0, r0, #0x1F
    orr r0, r0, #0x13
    msr cpsr_c, r0

    ldr r0, =msg_boot
    bl uart_puts

    @ NAND: read the ID, then page zero through the command/FIFO path.
    ldr r6, =NAND_BASE
    mov r1, #0x90
    strb r1, [r6, #NAND_CMD]
    ldrb r2, [r6, #NAND_FIFO]
    ldr r3, =0xEC
    cmp r2, r3
    bne nand_fail

    mov r1, #0
    strb r1, [r6, #NAND_ADDR0]   @ column low
    strb r1, [r6, #NAND_ADDR0]   @ column high
    strb r1, [r6, #NAND_ADDR1]   @ page low
    strb r1, [r6, #NAND_ADDR1]   @ page middle
    strb r1, [r6, #NAND_ADDR1]   @ page high
    mov r1, #0x30
    strb r1, [r6, #NAND_CMD]
    ldr r2, [r6, #NAND_FIFO]
    ldr r3, =0x444E5045          @ "EPND" in little-endian order
    cmp r2, r3
    bne nand_fail
    ldr r0, =msg_nand
    bl uart_puts

    @ Thumb: checksum the four bytes of the NAND magic.
    mov r0, #0
    mov r1, #4
    ldr r2, =nand_magic
    blx thumb_checksum
    ldr r3, =0x127
    cmp r0, r3
    bne thumb_fail
    ldr r0, =msg_thumb
    bl uart_puts

    @ Timer: wait for 1000 machine ticks.
    ldr r6, =TIMER_BASE
    ldr r1, [r6, #TIMER_TICK_LOW]
    add r2, r1, #1000
timer_wait:
    ldr r3, [r6, #TIMER_TICK_LOW]
    cmp r3, r2
    bcc timer_wait
    ldr r0, =msg_timer
    bl uart_puts

    @ VIC: enable line 0, clear I, and trigger a software interrupt.
    ldr r6, =VIC0_BASE
    mov r1, #1
    str r1, [r6, #VIC_ENABLE]
    ldr r2, =irq
    str r2, [r6, #(VIC_VECTORS + 0)]
    mrs r0, cpsr
    bic r0, r0, #0x80
    msr cpsr_c, r0
    str r1, [r6, #VIC_SOFT]

    @ The IRQ handler prints its message and clears the software line.
    @ Draw the test card after interrupts are quiet again.
    ldr r4, =FB_BASE
    ldr r8, =bands
    mov r6, #0
band_row:
    mov r10, r6, lsr #7
    add r9, r8, r10, lsl #1
    ldrh r9, [r9]
    mov r7, #0
band_pixel:
    strh r9, [r4], #2
    add r7, r7, #1
    cmp r7, #320
    bne band_pixel
    add r6, r6, #1
    cmp r6, #480
    bne band_row

    ldr r0, =FB_BASE
    ldr r1, =(192 * 320 + 112) * 2
    add r0, r0, r1
    ldr r9, =0xfd20
    mov r2, #96
    mov r3, #96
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

    ldr r0, =FB_BASE
    ldr r1, =(208 * 320 + 128) * 2
    add r0, r0, r1
    mov r3, #3
    mov r6, #0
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

    @ Point the CLCD window at the test card and enable the display.
    ldr r6, =LCD_BASE
    ldr r1, =FB_BASE
    str r1, [r6, #LCD_WIN1_BASE]
    mov r1, #1
    str r1, [r6, #LCD_ENABLE]
    str r1, [r6, #LCD_VIDCON0]

    ldr r0, =msg_ok
    bl uart_puts

    ldr r1, =HALT_BASE
    mov r2, #1
    str r2, [r1]

hang:
    b hang

nand_fail:
    ldr r0, =msg_nand_fail
    bl uart_puts
    b hang

thumb_fail:
    ldr r0, =msg_thumb_fail
    bl uart_puts
    b hang

@ ARM UART helper. r0 = zero-terminated string.
uart_puts:
    ldr r1, =UART0_BASE
1:
    ldrb r2, [r0], #1
    cmp r2, #0
    bxeq lr
    strb r2, [r1, #UART_TX]
    b 1b

@ IRQ handler in ARM state. The CPU enters at 0x18.
irq:
    sub lr, lr, #4
    stmfd sp!, {r0-r3, lr}
    ldr r0, =VIC0_BASE
    ldr r1, [r0, #VIC_ADDRESS]
    mov r2, #1
    str r2, [r0, #VIC_SOFT_CLEAR]
    ldr r0, =msg_irq
    bl uart_puts
    ldmfd sp!, {r0-r3, lr}
    movs pc, lr

@ Thumb function: sum count bytes at pointer.
.thumb
.align 2
.thumb_func
thumb_checksum:
    movs r3, #0
1:
    cmp r3, r1
    bcs 2f
    ldrb r4, [r2, r3]
    adds r0, r0, r4
    adds r3, #1
    b 1b
2:
    bx lr

.arm
.align 2
.ltorg

bands:
    .hword 0x0861
    .hword 0x10a2
    .hword 0x18e3
    .hword 0x2124

nand_magic:
    .asciz "EPND"

msg_boot:
    .asciz "ePhone S5L8900 platform\r\n"
msg_nand:
    .asciz "NAND OK\r\n"
msg_thumb:
    .asciz "Thumb OK\r\n"
msg_timer:
    .asciz "Timer OK\r\n"
msg_irq:
    .asciz "IRQ OK\r\n"
msg_ok:
    .asciz "Test ROM OK\r\n"
msg_nand_fail:
    .asciz "NAND FAIL\r\n"
msg_thumb_fail:
    .asciz "THUMB FAIL\r\n"

.pool
