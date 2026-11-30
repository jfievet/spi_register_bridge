add wave -noupdate -divider {top_integration_tb}
add wave -position insertpoint sim:/top_integration_tb/*

add wave -noupdate -divider {i_spi_master}
add wave -position insertpoint sim:/top_integration_tb/i_spi_master/*

add wave -noupdate -divider {dut}
add wave -position insertpoint sim:/top_integration_tb/dut/*

add wave -noupdate -divider {bridge_inst}
add wave -position insertpoint sim:/top_integration_tb/dut/bridge_inst/*

add wave -noupdate -divider {slave_inst}
add wave -position insertpoint sim:/top_integration_tb/dut/bridge_inst/slave_inst/*

add wave -noupdate -divider {framing_inst}
add wave -position insertpoint sim:/top_integration_tb/dut/bridge_inst/framing_inst/*

configure wave -signalnamewidth 1
update
