## Clock 100 MHz
set_property -dict { PACKAGE_PIN W5 IOSTANDARD LVCMOS33 } [get_ports { CLK100MHZ }]
create_clock -add -name sys_clk_pin -period 10.00 -waveform {0 5} [get_ports { CLK100MHZ }]

## Buton central pentru reset
set_property -dict { PACKAGE_PIN U18 IOSTANDARD LVCMOS33 } [get_ports { RESET_BTN }]

## PC TX -> FPGA RX
set_property -dict { PACKAGE_PIN B18 IOSTANDARD LVCMOS33 } [get_ports { UART_RXD_OUT }]

## FPGA TX -> PC RX
set_property -dict { PACKAGE_PIN A18 IOSTANDARD LVCMOS33 } [get_ports { UART_TXD_IN }]

## Configurare tensiune FPGA
set_property CONFIG_VOLTAGE 3.3 [current_design]
set_property CFGBVS VCCO [current_design]