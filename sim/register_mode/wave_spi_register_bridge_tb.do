if {[llength [find instances -recursive /*spi_bank_bridge_tb*]] > 0} {
catch {add wave -noupdate -divider {spi_bank_bridge_tb}}
catch {add wave -position insertpoint sim:/spi_bank_bridge_tb/*}

catch {add wave -noupdate -divider {i_spi_master}}
catch {add wave -position insertpoint sim:/spi_bank_bridge_tb/i_spi_master/*}

catch {add wave -noupdate -divider {dut}}
catch {add wave -position insertpoint sim:/spi_bank_bridge_tb/dut/*}

catch {add wave -noupdate -divider {slave_inst}}
catch {add wave -position insertpoint sim:/spi_bank_bridge_tb/dut/slave_inst/*}

catch {add wave -noupdate -divider {slave_inst}}
catch {add wave -position insertpoint sim:/spi_bank_bridge_tb/dut/slave_inst/*}

catch {add wave -noupdate -divider {framing_inst}}
catch {add wave -position insertpoint sim:/spi_bank_bridge_tb/dut/framing_inst/*}

catch {add wave -noupdate -divider {framing register_gen}}

configure wave -signalnamewidth 1
update

}
