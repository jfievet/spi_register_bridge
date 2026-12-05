catch {add wave -noupdate -divider {top_integration_tb}}
catch {add wave -position insertpoint sim:/top_integration_tb/*}

catch {add wave -noupdate -divider {i_spi_master}}
catch {add wave -position insertpoint sim:/top_integration_tb/i_spi_master/*}

catch {add wave -noupdate -divider {dut}}
catch {add wave -position insertpoint sim:/top_integration_tb/dut/*}

catch {add wave -noupdate -divider {bridge_inst}}
catch {add wave -position insertpoint sim:/top_integration_tb/dut/bridge_inst/*}

catch {add wave -noupdate -divider {slave_inst}}
catch {add wave -position insertpoint sim:/top_integration_tb/dut/bridge_inst/slave_inst/*}

catch {add wave -noupdate -divider {framing_inst}}
catch {add wave -position insertpoint sim:/top_integration_tb/dut/bridge_inst/framing_inst/*}

catch {add wave -noupdate -divider {framing axi_gen}}

catch {add wave -noupdate -divider {rtl_common AXI-Lite slave}}
catch {add wave -position insertpoint sim:/top_integration_tb/dut/axi_gen/*}
catch {add wave -position insertpoint sim:/top_integration_tb/dut/axi_gen/bank_inst/*}

configure wave -signalnamewidth 1
update
