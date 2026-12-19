# Air75 V3 ANSI 2.0.2.8 only. Offsets relative to the application at 0x13000.
.text
.option norelax
.org 0xc9d8
led:
.org 0x10236
driver_ready:
.org 0x10264
fill_ten:
.org 0x1099c
original_cleanup:
.org 0x116d2
entry:
    jal ra,dispatch
status_indicators:
.org 0x138ec
    j receive
.org 0x1cab8
    jal ra,usb_receive
.org 0x1d3de
store_led:
.org 0x58b1c
overlay:
    # Test the report first. The common case needs no additional stack.
    lbu a5,-0x371(gp)
    andi a4,a5,0xf2
    li a3,16
    bne a4,a3,stock
    beq a5,a3,stock
    lbu a4,-0x418(gp)
    bne a4,a5,stock
    lw a4,-0x658(gp)
    li a3,0x69478
    bne a4,a3,stock
    lbu a4,-0x3fe(gp)
    beqz a4,stock
    lbu a4,-0x3ef(gp)
    bnez a4,stock
    lb a4,-0x7c1(gp)
    addi a4,a4,1
    bnez a4,stock
    lhu a4,-0x594(gp)
    bnez a4,stock
    lbu a4,-0x590(gp)
    bnez a4,stock
    lbu a4,0x528(gp)
    beqz a4,stock
    lbu a4,-0x7d8(gp)
    bnez a4,custom
stock:
    j original_cleanup
custom:
    # Inline continuation of 0x11522. The parent frame saved s0, s1,
    # s2 and ra. They are all dead here and reloaded by its epilogue.
    # Branch to the parent's status calls after painting. No new frame.
    # (tag - 17) >> 1 maps exactly 11,14,15,18,19,1c,1d to 0..6.
    addi a5,a5,-17
    srli a5,a5,1
    li a4,6
    mul a5,a5,a4
    jal s0,paint
    .byte 64,0,0,64,0,0
    .byte 0,64,0,0,64,0
    .byte 0,0,64,0,0,64
    .byte 0,0,0,0,0,0
    .byte 64,24,0,0,0,0
    .byte 0,0,0,0,48,64
    .byte 64,0,0,0,0,64
paint:
    add s0,s0,a5
    lbu s1,0x52a(gp)
    li s2,84
bar:
    li a4,100
    bleu s1,a4,level_ok
    mv s1,a4
level_ok:
    lbu a1,0(s0)
    lbu a2,1(s0)
    lbu a3,2(s0)
    mul a1,a1,s1
    mul a2,a2,s1
    mul a3,a3,s1
    divu a1,a1,a4
    divu a2,a2,a4
    divu a3,a3,a4
    mv a0,s2
    jal ra,fill_ten
    addi s0,s0,3
    addi s2,s2,10
    li a4,104
    bltu s2,a4,bar
    j status_indicators
.balign 4,0
# Stereo meter on the two side bars. No new RAM or changes to startup.
.org 0x58bfc
dispatch:
    lbu a5,-0x371(gp)
    li a4,32
    bgeu a5,a4,vu
    j overlay
vu:
    andi a4,a5,2
    bnez a4,fall
    lbu a4,-0x418(gp)
    # Bits 0 and 2..4 carry a four-bit palette index. Reject unknown
    # palettes and keep bit 1 in the state check to exclude Caps Lock.
    andi a1,a4,0x1d
    li a3,0x11
    bltu a3,a1,fall
    andi a4,a4,0xe2
    li a3,0xa0
    bgeu a4,a3,wired
    li a3,0x20
    beq a4,a3,ready
    li a3,0x40
    beq a4,a3,ready
    li a3,0x80
    bne a4,a3,fall
ready:
    lw a4,-0x658(gp)
    li a2,0x69478
    bne a4,a2,fall
    lbu a4,-0x3fe(gp)
    beqz a4,fall
    lbu a4,-0x3ef(gp)
    bnez a4,fall
    j indicators
wired:
    # A wired frame must belong to the active, configured USB keyboard.
    # 0x1d442 identifies its RAM table. 0x14d72 tests wired mode.
    lw a2,-0x658(gp)
    li a3,0x20005930
    bne a2,a3,fall
    lbu a2,-0x7c0(gp)
    li a3,4
    bne a2,a3,fall
    lbu a2,-0x443(gp)
    addi a2,a2,-1
    bnez a2,fall
    andi a3,a4,2
    bnez a3,fall
    # Convert USB stereo, extended and voice tags back to the BLE modes.
    addi a3,a4,-0x80
    li a2,0x60
    bne a3,a2,indicators
    li a3,0x80
indicators:
    lb a4,-0x7c1(gp)
    addi a4,a4,1
    bnez a4,fall
    lhu a4,-0x594(gp)
    bnez a4,fall
    lbu a4,-0x590(gp)
    bnez a4,fall
    lbu a4,0x528(gp)
    beqz a4,fall
    lbu a4,-0x7d8(gp)
    bnez a4,decode
fall:
    j original_cleanup
decode:
    # Compress the 7 usable HID bits. 0..109 carry L*11+R, 110 is 10/10.
    andi a4,a5,1
    srli a5,a5,1
    andi a5,a5,-2
    or a5,a5,a4
    addi a5,a5,-16
    li a4,0x80
    beq a3,a4,microphone
    li a4,0x40
    beq a3,a4,extended
    li a4,110
    bltu a4,a5,fall
    bne a5,a4,levels
    li a5,120
levels:
    li a4,11
    divu s1,a5,a4
    remu s2,a5,a4
    li s6,-1
    j draw
extended:
    li a4,10
    bgeu a5,a4,pixel
    li s1,10
    mv s2,a5
    li s6,-1
    j draw
microphone:
    # Only codes 30..40 following a prefix or another mic level are mic.
    # Mirror the height on both bars. -2 cannot match any pixel address.
    addi a5,a5,-30
    li a4,10
    bltu a4,a5,fall
    mv s1,a5
    mv s2,a5
    li s6,-2
    j draw
pixel:
    # 10..29 illuminate just one of the twenty emitters in matrix order.
    li a4,30
    bgeu a5,a4,fall
    addi s6,a5,74
    li s1,0
    li s2,0
draw:
    # Inline in 0x11522. Only registers already saved by the parent are used.
    # No nested frame. Use the same driver state and pixel path as stock.
    andi a4,a1,1
    srli a1,a1,1
    or a1,a1,a4
    li s4,30
    mul s4,s4,a1
    jal ra,driver_ready
    lbu s3,0x52a(gp)
    li a5,100
    bleu s3,a5,clamped
    mv s3,a5
clamped:
    li s0,84
    jal s5,palette
    # Each row is ten RGB triples, first lit segment through peak.
    .include "palettes.inc"
palette:
    add s5,s5,s4
    li s4,10
column:
    # s4 counts 10..1 in physical order, from the top of each strip.
    # In voice mode invert the gradient index AND the threshold.
    mv a4,s4
    li a5,-2
    bne s6,a5,direction
    li a4,11
    sub a4,a4,s4
direction:
    beq s6,s0,on
    bltu s1,a4,black
on:
    slli a5,a4,1
    add a4,a4,a5
    add a4,a4,s5
    lbu a1,-3(a4)
    lbu a2,-2(a4)
    lbu a3,-1(a4)
    li a4,100
    mul a1,a1,s3
    mul a2,a2,s3
    mul a3,a3,s3
    divu a1,a1,a4
    divu a2,a2,a4
    divu a3,a3,a4
    j write_one
black:
    li a1,0
    li a2,0
    li a3,0
write_one:
    mv a0,s0
    jal ra,led
    addi s0,s0,1
    addi s4,s4,-1
    bnez s4,column
    li a4,94
    bne s0,a4,done
    mv s1,s2
    li s4,10
    j column
done:
    j status_indicators

# EP0 OUT reaches 0x1cab8 only for SET_REPORT in wired mode. Limit the
# decoder to a one-byte request AND one byte received. Use the existing
# volatile report byte, just as the BLE handler does at 0x226ba.
usb_receive:
    li a5,32
    bltu a0,a5,normal
    andi a4,a0,2
    bnez a4,normal
    lhu a4,-0x43a(gp)
    li a5,1
    bne a4,a5,invalid_length
    lui a4,0x40008
    lbu a4,8(a4)
    bne a4,a5,invalid_length
    lbu a3,-0x371(gp)
    sb a0,-0x371(gp)
    li a1,0x80
    bnez a3,previous
    li a2,0
    j reset
invalid_length:
    # Pass the first byte through exactly as stock. Its high bits might
    # resemble a tag, so invalidate both the frame and its decoder history.
    sb zero,-0x371(gp)
    j store_led

# The BLE application callback originally tail-called 0x1d3de.
# Preserve ordinary bytes exactly, including the existing palette protocol.
# Only extended bytes with Caps clear use the high bits in the application
# LED byte as a decoder state. No new addresses, no persistent settings.
receive:
    li a1,0
    li a5,32
    bltu a0,a5,normal
    andi a4,a0,2
    bnez a4,normal
    # An ordinary indicator (including any Caps Lock byte) cancels the
    # palette. Carry the old index only for a valid meter decoder state.
previous:
    lbu a4,-0x418(gp)
    li a2,0
    andi a3,a4,0xe2
    andi a5,a3,2
    bnez a5,reset
    # The non-rendering prefix is common. All displayable modes are
    # transport specific, so a mode switch cannot replay the old bars.
    li a5,0x60
    beq a3,a5,valid
    sub a3,a3,a1
    bne a3,a5,valid
    li a3,0x80
valid:
    beqz a3,reset
    li a5,0x80
    bltu a5,a3,reset
    andi a4,a4,0x1d
    li a5,0x11
    bltu a5,a4,reset
    mv a2,a4
    j tagged
reset:
    li a3,0
tagged:
    li a4,253
    beq a0,a4,prefix
    # Unpack the incoming byte once for the two special code ranges.
    andi a4,a0,1
    srli a5,a0,1
    or a5,a5,a4
    addi a5,a5,-46
    li a4,10
    bltu a4,a5,standard
    li a4,0x60
    beq a3,a4,voice
    li a4,0x80
    bne a3,a4,standard
voice:
    li a0,0x80
    beqz a1,store
    li a0,0xe0
    j store
standard:
    li a0,0x20
    li a4,0x60
    bne a3,a4,save
    li a0,0x40
    # Extended codes 41..50 select a palette. Repack around bit 1 so
    # the stock indicator code never sees Caps set by a meter command.
    addi a5,a5,-11
    li a4,9
    bltu a4,a5,save
    andi a2,a5,1
    andi a5,a5,-2
    slli a5,a5,1
    or a2,a2,a5
    j save
prefix:
    li a0,0x60
    j store
save:
    or a0,a0,a1
store:
    or a0,a0,a2
normal:
    j store_led
.balign 4,0
