# 通过 JTAG 把 bit 直接下载到 FPGA（掉电丢失，调试用）
if {[info exists ::env(BIT)] && $::env(BIT) ne ""} {
    set bit $::env(BIT)
} else {
    set bit [file join [file dirname [info script]] .. 02_FPGA镜像 jh_325t_a_factory.bit]
}

open_hw_manager
connect_hw_server -url tcp:localhost:3121 -quiet
current_hw_target [lindex [get_hw_targets] 0]
open_hw_target -quiet
set dev [lindex [get_hw_devices] 0]
current_hw_device $dev
set_property PROGRAM.FILE $bit $dev
program_hw_devices $dev
puts "### BIT_PROGRAM_OK"
