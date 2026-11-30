add wave -noupdate -divider {spi_bank_bridge_tb}
add wave -position insertpoint sim:/spi_bank_bridge_tb/*

add wave -noupdate -divider {i_spi_master}
add wave -position insertpoint sim:/spi_bank_bridge_tb/i_spi_master/*

add wave -noupdate -divider {dut}
add wave -position insertpoint sim:/spi_bank_bridge_tb/dut/*

add wave -noupdate -divider {slave_inst}
add wave -position insertpoint sim:/spi_bank_bridge_tb/dut/slave_inst/*

add wave -noupdate -divider {slave_inst}
add wave -position insertpoint sim:/spi_bank_bridge_tb/dut/slave_inst/*

add wave -noupdate -divider {framing_inst}
add wave -position insertpoint sim:/spi_bank_bridge_tb/dut/framing_inst/*

configure wave -signalnamewidth 1
update
