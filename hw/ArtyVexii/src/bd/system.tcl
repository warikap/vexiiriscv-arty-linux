
################################################################
# This is a generated script based on design: system
#
# Though there are limitations about the generated script,
# the main purpose of this utility is to make learning
# IP Integrator Tcl commands easier.
################################################################

namespace eval _tcl {
proc get_script_folder {} {
   set script_path [file normalize [info script]]
   set script_folder [file dirname $script_path]
   return $script_folder
}
}
variable script_folder
set script_folder [_tcl::get_script_folder]

################################################################
# Check if script is running in correct Vivado version.
################################################################
set scripts_vivado_version 2024.2
set current_vivado_version [version -short]

if { [string first $scripts_vivado_version $current_vivado_version] == -1 } {
   puts ""
   common::send_gid_msg -ssname BD::TCL -id 2040 -severity "CRITICAL WARNING" "This script was generated using Vivado <$scripts_vivado_version> without IP versions in the create_bd_cell commands, but is now being run in <$current_vivado_version> of Vivado. There may have been changes to the IP between Vivado <$scripts_vivado_version> and <$current_vivado_version>, which could impact the functionality and configuration of the design."

}

################################################################
# START
################################################################

# To test this script, run the following commands from Vivado Tcl console:
# source system_script.tcl

# If there is no project opened, this script will create a
# project, but make sure you do not have an existing project
# <./myproj/project_1.xpr> in the current working folder.

set list_projs [get_projects -quiet]
if { $list_projs eq "" } {
   create_project project_1 myproj -part xc7a35ticsg324-1L
}


# CHANGE DESIGN NAME HERE
variable design_name
set design_name system

# If you do not already have an existing IP Integrator design open,
# you can create a design using the following command:
#    create_bd_design $design_name

# Creating design if needed
set errMsg ""
set nRet 0

set cur_design [current_bd_design -quiet]
set list_cells [get_bd_cells -quiet]

if { ${design_name} eq "" } {
   # USE CASES:
   #    1) Design_name not set

   set errMsg "Please set the variable <design_name> to a non-empty value."
   set nRet 1

} elseif { ${cur_design} ne "" && ${list_cells} eq "" } {
   # USE CASES:
   #    2): Current design opened AND is empty AND names same.
   #    3): Current design opened AND is empty AND names diff; design_name NOT in project.
   #    4): Current design opened AND is empty AND names diff; design_name exists in project.

   if { $cur_design ne $design_name } {
      common::send_gid_msg -ssname BD::TCL -id 2001 -severity "INFO" "Changing value of <design_name> from <$design_name> to <$cur_design> since current design is empty."
      set design_name [get_property NAME $cur_design]
   }
   common::send_gid_msg -ssname BD::TCL -id 2002 -severity "INFO" "Constructing design in IPI design <$cur_design>..."

} elseif { ${cur_design} ne "" && $list_cells ne "" && $cur_design eq $design_name } {
   # USE CASES:
   #    5) Current design opened AND has components AND same names.

   set errMsg "Design <$design_name> already exists in your project, please set the variable <design_name> to another value."
   set nRet 1
} elseif { [get_files -quiet ${design_name}.bd] ne "" } {
   # USE CASES: 
   #    6) Current opened design, has components, but diff names, design_name exists in project.
   #    7) No opened design, design_name exists in project.

   set errMsg "Design <$design_name> already exists in your project, please set the variable <design_name> to another value."
   set nRet 2

} else {
   # USE CASES:
   #    8) No opened design, design_name not in project.
   #    9) Current opened design, has components, but diff names, design_name not in project.

   common::send_gid_msg -ssname BD::TCL -id 2003 -severity "INFO" "Currently there is no design <$design_name> in project, so creating one..."

   create_bd_design $design_name

   common::send_gid_msg -ssname BD::TCL -id 2004 -severity "INFO" "Making design <$design_name> as current_bd_design."
   current_bd_design $design_name

}

common::send_gid_msg -ssname BD::TCL -id 2005 -severity "INFO" "Currently the variable <design_name> is equal to \"$design_name\"."

if { $nRet != 0 } {
   catch {common::send_gid_msg -ssname BD::TCL -id 2006 -severity "ERROR" $errMsg}
   return $nRet
}

set bCheckIPsPassed 1
##################################################################
# CHECK IPs
##################################################################
set bCheckIPs 1
if { $bCheckIPs == 1 } {
   set list_check_ips "\ 
xilinx.com:ip:clk_wiz:*\
xilinx.com:ip:mig_7series:*\
xilinx.com:ip:util_vector_logic:*\
xilinx.com:ip:proc_sys_reset:*\
user.org:user:vexii_axi:*\
xilinx.com:ip:axi_crossbar:*\
xilinx.com:ip:axi_bram_ctrl:*\
xilinx.com:ip:axi_gpio:*\
xilinx.com:ip:xlconcat:*\
xilinx.com:ip:xlconstant:*\
xilinx.com:ip:axi_uart16550:*\
xilinx.com:ip:axi_quad_spi:*\
xilinx.com:ip:axi_ethernetlite:*\
"

   set list_ips_missing ""
   common::send_gid_msg -ssname BD::TCL -id 2011 -severity "INFO" "Checking if the following IPs exist in the project's IP catalog: $list_check_ips ."

   foreach ip_vlnv $list_check_ips {
      set ip_obj [get_ipdefs -all $ip_vlnv]
      if { $ip_obj eq "" } {
         lappend list_ips_missing $ip_vlnv
      }
   }

   if { $list_ips_missing ne "" } {
      catch {common::send_gid_msg -ssname BD::TCL -id 2012 -severity "ERROR" "The following IPs are not found in the IP Catalog:\n  $list_ips_missing\n\nResolution: Please add the repository containing the IP(s) to the project." }
      set bCheckIPsPassed 0
   }

}

if { $bCheckIPsPassed != 1 } {
  common::send_gid_msg -ssname BD::TCL -id 2023 -severity "WARNING" "Will not continue with creation of design due to the error(s) above."
  return 3
}


##################################################################
# MIG PRJ FILE TCL PROCs
##################################################################

proc write_mig_file_system_mig_7series_0_0 { str_mig_prj_filepath } {

   file mkdir [ file dirname "$str_mig_prj_filepath" ]
   set mig_prj_file [open $str_mig_prj_filepath  w+]

   puts $mig_prj_file {<?xml version="1.0" encoding="UTF-8" standalone="no" ?>}
   puts $mig_prj_file {<!--}
   puts $mig_prj_file {  MIG 7 Series configuration for the Digilent Arty A7-35 (Rev. D/E) DDR3L,}
   puts $mig_prj_file {  MT41K128M16XX-15E x16, 256 MB, bank 34, FPGA xc7a35ticsg324-1L.}
   puts $mig_prj_file {  Source: Digilent board files, https://github.com/Digilent/vivado-boards}
   puts $mig_prj_file {    file   new/board_files/arty-a7-35/E.0/1.1/mig.prj}
   puts $mig_prj_file {    commit 28d72cf3427bc3a144da6a2a6e179dbfe7802130 (2022-02-11, last change of the file;}
   puts $mig_prj_file {           repository HEAD at download d8d43ed9f3f7e367ee3de82782ed601d88305677)}
   puts $mig_prj_file {  Pinout, memory part, timing and mode register values are taken verbatim.}
   puts $mig_prj_file {  Local changes against the Digilent file:}
   puts $mig_prj_file {    - SystemClock "No Buffer", InputClkFreq 199.995 (= 200 MHz, MIG notation for}
   puts $mig_prj_file {      3077 ps * 13 / 8), ReferenceClock "Use System Clock": a single 200 MHz clock from}
   puts $mig_prj_file {      a clk_wiz in the block design drives sys_clk_i and the IDELAYCTRL reference}
   puts $mig_prj_file {      (the Digilent file uses a single-ended 100 MHz clock on E3 and loops ref_clk back}
   puts $mig_prj_file {      from ui_addn_clk_0); System_Clock pin section removed.}
   puts $mig_prj_file {      Note: 166.667 MHz is not a valid MIG input clock for tCK 3077 ps (Vivado 2024.2}
   puts $mig_prj_file {      accepts only 324.991 / 199.995 / 162.495 / 99.997 / 81.247 MHz, CRITICAL WARNING}
   puts $mig_prj_file {      Mig7series 79-144 otherwise); 166.667 MHz belongs to tCK 3000 ps (Digilent 1.0).}
   puts $mig_prj_file {    - UIExtraClocks 0: no ui_addn_clk_*, the whole SoC (CPU, interconnect, peripherals,}
   puts $mig_prj_file {      MIG S_AXI) runs on ui_clk = 81.25 MHz (single clock domain, no clock converter).}
   puts $mig_prj_file {      MMCM_VCO 649 / MMCMClkOut0..4 are kept from the biRISC-V configuration (there:}
   puts $mig_prj_file {      UIExtraClocks 1, ui_addn_clk_0 = MMCM VCO / 16 = 40.625 MHz); unused with 0 extra clocks}
   puts $mig_prj_file {    - AXI data width 32 bit (VexiiRiscv mBus is 32 bit; MIG upsizes to the 128 bit native port),}
   puts $mig_prj_file {      narrow bursts supported, ID width 4, address width 28 (256 MB)}
   puts $mig_prj_file {    - ModuleName / Version for MIG 4.2 (Vivado 2024.2)}
   puts $mig_prj_file {  Memory clock 3077 ps (325 MHz, DDR3-650), PHY 4:1, ui_clk = 81.25 MHz.}
   puts $mig_prj_file {  sys_rst polarity ACTIVE LOW (as Digilent), internal Vref, no DCI cascade, debug off.}
   puts $mig_prj_file {-->}
   puts $mig_prj_file {<Project NoOfControllers="1">}
   puts $mig_prj_file {  <ModuleName>mig_7series_0</ModuleName>}
   puts $mig_prj_file {  <dci_inouts_inputs>1</dci_inouts_inputs>}
   puts $mig_prj_file {  <dci_inputs>1</dci_inputs>}
   puts $mig_prj_file {  <Debug_En>OFF</Debug_En>}
   puts $mig_prj_file {  <DataDepth_En>1024</DataDepth_En>}
   puts $mig_prj_file {  <LowPower_En>ON</LowPower_En>}
   puts $mig_prj_file {  <XADC_En>Enabled</XADC_En>}
   puts $mig_prj_file {  <TargetFPGA>xc7a35ti-csg324/-1L</TargetFPGA>}
   puts $mig_prj_file {  <Version>4.2</Version>}
   puts $mig_prj_file {  <SystemClock>No Buffer</SystemClock>}
   puts $mig_prj_file {  <ReferenceClock>Use System Clock</ReferenceClock>}
   puts $mig_prj_file {  <SysResetPolarity>ACTIVE LOW</SysResetPolarity>}
   puts $mig_prj_file {  <BankSelectionFlag>FALSE</BankSelectionFlag>}
   puts $mig_prj_file {  <InternalVref>1</InternalVref>}
   puts $mig_prj_file {  <dci_hr_inouts_inputs>50 Ohms</dci_hr_inouts_inputs>}
   puts $mig_prj_file {  <dci_cascade>0</dci_cascade>}
   puts $mig_prj_file {  <Controller number="0">}
   puts $mig_prj_file {    <MemoryDevice>DDR3_SDRAM/Components/MT41K128M16XX-15E</MemoryDevice>}
   puts $mig_prj_file {    <TimePeriod>3077</TimePeriod>}
   puts $mig_prj_file {    <VccAuxIO>1.8V</VccAuxIO>}
   puts $mig_prj_file {    <PHYRatio>4:1</PHYRatio>}
   puts $mig_prj_file {    <InputClkFreq>199.995</InputClkFreq>}
   puts $mig_prj_file {    <UIExtraClocks>0</UIExtraClocks>}
   puts $mig_prj_file {    <MMCM_VCO>649</MMCM_VCO>}
   puts $mig_prj_file {    <MMCMClkOut0>16.000</MMCMClkOut0>}
   puts $mig_prj_file {    <MMCMClkOut1>1</MMCMClkOut1>}
   puts $mig_prj_file {    <MMCMClkOut2>1</MMCMClkOut2>}
   puts $mig_prj_file {    <MMCMClkOut3>1</MMCMClkOut3>}
   puts $mig_prj_file {    <MMCMClkOut4>1</MMCMClkOut4>}
   puts $mig_prj_file {    <DataWidth>16</DataWidth>}
   puts $mig_prj_file {    <DeepMemory>1</DeepMemory>}
   puts $mig_prj_file {    <DataMask>1</DataMask>}
   puts $mig_prj_file {    <ECC>Disabled</ECC>}
   puts $mig_prj_file {    <Ordering>Normal</Ordering>}
   puts $mig_prj_file {    <BankMachineCnt>4</BankMachineCnt>}
   puts $mig_prj_file {    <CustomPart>FALSE</CustomPart>}
   puts $mig_prj_file {    <NewPartName/>}
   puts $mig_prj_file {    <RowAddress>14</RowAddress>}
   puts $mig_prj_file {    <ColAddress>10</ColAddress>}
   puts $mig_prj_file {    <BankAddress>3</BankAddress>}
   puts $mig_prj_file {    <MemoryVoltage>1.35V</MemoryVoltage>}
   puts $mig_prj_file {    <C0_MEM_SIZE>268435456</C0_MEM_SIZE>}
   puts $mig_prj_file {    <UserMemoryAddressMap>BANK_ROW_COLUMN</UserMemoryAddressMap>}
   puts $mig_prj_file {    <PinSelection>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="SSTL135" PADName="R2" SLEW="" VCCAUX_IO="" name="ddr3_addr[0]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="SSTL135" PADName="R6" SLEW="" VCCAUX_IO="" name="ddr3_addr[10]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="SSTL135" PADName="U6" SLEW="" VCCAUX_IO="" name="ddr3_addr[11]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="SSTL135" PADName="T6" SLEW="" VCCAUX_IO="" name="ddr3_addr[12]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="SSTL135" PADName="T8" SLEW="" VCCAUX_IO="" name="ddr3_addr[13]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="SSTL135" PADName="M6" SLEW="" VCCAUX_IO="" name="ddr3_addr[1]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="SSTL135" PADName="N4" SLEW="" VCCAUX_IO="" name="ddr3_addr[2]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="SSTL135" PADName="T1" SLEW="" VCCAUX_IO="" name="ddr3_addr[3]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="SSTL135" PADName="N6" SLEW="" VCCAUX_IO="" name="ddr3_addr[4]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="SSTL135" PADName="R7" SLEW="" VCCAUX_IO="" name="ddr3_addr[5]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="SSTL135" PADName="V6" SLEW="" VCCAUX_IO="" name="ddr3_addr[6]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="SSTL135" PADName="U7" SLEW="" VCCAUX_IO="" name="ddr3_addr[7]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="SSTL135" PADName="R8" SLEW="" VCCAUX_IO="" name="ddr3_addr[8]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="SSTL135" PADName="V7" SLEW="" VCCAUX_IO="" name="ddr3_addr[9]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="SSTL135" PADName="R1" SLEW="" VCCAUX_IO="" name="ddr3_ba[0]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="SSTL135" PADName="P4" SLEW="" VCCAUX_IO="" name="ddr3_ba[1]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="SSTL135" PADName="P2" SLEW="" VCCAUX_IO="" name="ddr3_ba[2]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="SSTL135" PADName="M4" SLEW="" VCCAUX_IO="" name="ddr3_cas_n"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="DIFF_SSTL135" PADName="V9" SLEW="" VCCAUX_IO="" name="ddr3_ck_n[0]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="DIFF_SSTL135" PADName="U9" SLEW="" VCCAUX_IO="" name="ddr3_ck_p[0]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="SSTL135" PADName="N5" SLEW="" VCCAUX_IO="" name="ddr3_cke[0]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="SSTL135" PADName="U8" SLEW="" VCCAUX_IO="" name="ddr3_cs_n[0]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="SSTL135" PADName="L1" SLEW="" VCCAUX_IO="" name="ddr3_dm[0]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="SSTL135" PADName="U1" SLEW="" VCCAUX_IO="" name="ddr3_dm[1]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="SSTL135" PADName="K5" SLEW="" VCCAUX_IO="" name="ddr3_dq[0]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="SSTL135" PADName="U4" SLEW="" VCCAUX_IO="" name="ddr3_dq[10]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="SSTL135" PADName="V5" SLEW="" VCCAUX_IO="" name="ddr3_dq[11]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="SSTL135" PADName="V1" SLEW="" VCCAUX_IO="" name="ddr3_dq[12]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="SSTL135" PADName="T3" SLEW="" VCCAUX_IO="" name="ddr3_dq[13]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="SSTL135" PADName="U3" SLEW="" VCCAUX_IO="" name="ddr3_dq[14]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="SSTL135" PADName="R3" SLEW="" VCCAUX_IO="" name="ddr3_dq[15]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="SSTL135" PADName="L3" SLEW="" VCCAUX_IO="" name="ddr3_dq[1]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="SSTL135" PADName="K3" SLEW="" VCCAUX_IO="" name="ddr3_dq[2]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="SSTL135" PADName="L6" SLEW="" VCCAUX_IO="" name="ddr3_dq[3]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="SSTL135" PADName="M3" SLEW="" VCCAUX_IO="" name="ddr3_dq[4]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="SSTL135" PADName="M1" SLEW="" VCCAUX_IO="" name="ddr3_dq[5]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="SSTL135" PADName="L4" SLEW="" VCCAUX_IO="" name="ddr3_dq[6]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="SSTL135" PADName="M2" SLEW="" VCCAUX_IO="" name="ddr3_dq[7]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="SSTL135" PADName="V4" SLEW="" VCCAUX_IO="" name="ddr3_dq[8]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="SSTL135" PADName="T5" SLEW="" VCCAUX_IO="" name="ddr3_dq[9]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="DIFF_SSTL135" PADName="N1" SLEW="" VCCAUX_IO="" name="ddr3_dqs_n[0]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="DIFF_SSTL135" PADName="V2" SLEW="" VCCAUX_IO="" name="ddr3_dqs_n[1]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="DIFF_SSTL135" PADName="N2" SLEW="" VCCAUX_IO="" name="ddr3_dqs_p[0]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="DIFF_SSTL135" PADName="U2" SLEW="" VCCAUX_IO="" name="ddr3_dqs_p[1]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="SSTL135" PADName="R5" SLEW="" VCCAUX_IO="" name="ddr3_odt[0]"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="SSTL135" PADName="P3" SLEW="" VCCAUX_IO="" name="ddr3_ras_n"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="SSTL135" PADName="K6" SLEW="" VCCAUX_IO="" name="ddr3_reset_n"/>}
   puts $mig_prj_file {      <Pin IN_TERM="" IOSTANDARD="SSTL135" PADName="P5" SLEW="" VCCAUX_IO="" name="ddr3_we_n"/>}
   puts $mig_prj_file {    </PinSelection>}
   puts $mig_prj_file {    <System_Control>}
   puts $mig_prj_file {      <Pin Bank="Select Bank" PADName="No connect" name="sys_rst"/>}
   puts $mig_prj_file {      <Pin Bank="Select Bank" PADName="No connect" name="init_calib_complete"/>}
   puts $mig_prj_file {      <Pin Bank="Select Bank" PADName="No connect" name="tg_compare_error"/>}
   puts $mig_prj_file {    </System_Control>}
   puts $mig_prj_file {    <TimingParameters>}
   puts $mig_prj_file {      <Parameters tcke="5.625" tfaw="45" tras="36" trcd="13.5" trefi="7.8" trfc="160" trp="13.5" trrd="7.5" trtp="7.5" twtr="7.5"/>}
   puts $mig_prj_file {    </TimingParameters>}
   puts $mig_prj_file {    <mrBurstLength name="Burst Length">8 - Fixed</mrBurstLength>}
   puts $mig_prj_file {    <mrBurstType name="Read Burst Type and Length">Sequential</mrBurstType>}
   puts $mig_prj_file {    <mrCasLatency name="CAS Latency">5</mrCasLatency>}
   puts $mig_prj_file {    <mrMode name="Mode">Normal</mrMode>}
   puts $mig_prj_file {    <mrDllReset name="DLL Reset">No</mrDllReset>}
   puts $mig_prj_file {    <mrPdMode name="DLL control for precharge PD">Slow Exit</mrPdMode>}
   puts $mig_prj_file {    <emrDllEnable name="DLL Enable">Enable</emrDllEnable>}
   puts $mig_prj_file {    <emrOutputDriveStrength name="Output Driver Impedance Control">RZQ/6</emrOutputDriveStrength>}
   puts $mig_prj_file {    <emrMirrorSelection name="Address Mirroring">Disable</emrMirrorSelection>}
   puts $mig_prj_file {    <emrCSSelection name="Controller Chip Select Pin">Enable</emrCSSelection>}
   puts $mig_prj_file {    <emrRTT name="RTT (nominal) - On Die Termination (ODT)">RZQ/6</emrRTT>}
   puts $mig_prj_file {    <emrPosted name="Additive Latency (AL)">0</emrPosted>}
   puts $mig_prj_file {    <emrOCD name="Write Leveling Enable">Disabled</emrOCD>}
   puts $mig_prj_file {    <emrDQS name="TDQS enable">Enabled</emrDQS>}
   puts $mig_prj_file {    <emrRDQS name="Qoff">Output Buffer Enabled</emrRDQS>}
   puts $mig_prj_file {    <mr2PartialArraySelfRefresh name="Partial-Array Self Refresh">Full Array</mr2PartialArraySelfRefresh>}
   puts $mig_prj_file {    <mr2CasWriteLatency name="CAS write latency">5</mr2CasWriteLatency>}
   puts $mig_prj_file {    <mr2AutoSelfRefresh name="Auto Self Refresh">Enabled</mr2AutoSelfRefresh>}
   puts $mig_prj_file {    <mr2SelfRefreshTempRange name="High Temparature Self Refresh Rate">Normal</mr2SelfRefreshTempRange>}
   puts $mig_prj_file {    <mr2RTTWR name="RTT_WR - Dynamic On Die Termination (ODT)">Dynamic ODT off</mr2RTTWR>}
   puts $mig_prj_file {    <PortInterface>AXI</PortInterface>}
   puts $mig_prj_file {    <AXIParameters>}
   puts $mig_prj_file {      <C0_C_RD_WR_ARB_ALGORITHM>RD_PRI_REG</C0_C_RD_WR_ARB_ALGORITHM>}
   puts $mig_prj_file {      <C0_S_AXI_ADDR_WIDTH>28</C0_S_AXI_ADDR_WIDTH>}
   puts $mig_prj_file {      <C0_S_AXI_DATA_WIDTH>32</C0_S_AXI_DATA_WIDTH>}
   puts $mig_prj_file {      <C0_S_AXI_ID_WIDTH>4</C0_S_AXI_ID_WIDTH>}
   puts $mig_prj_file {      <C0_S_AXI_SUPPORTS_NARROW_BURST>1</C0_S_AXI_SUPPORTS_NARROW_BURST>}
   puts $mig_prj_file {    </AXIParameters>}
   puts $mig_prj_file {  </Controller>}
   puts $mig_prj_file {</Project>}

   close $mig_prj_file
}
# End of write_mig_file_system_mig_7series_0_0()



##################################################################
# DESIGN PROCs
##################################################################



# Procedure to create entire design; Provide argument to make
# procedure reusable. If parentCell is "", will use root.
proc create_root_design { parentCell } {

  variable script_folder
  variable design_name

  if { $parentCell eq "" } {
     set parentCell [get_bd_cells /]
  }

  # Get object for parentCell
  set parentObj [get_bd_cells $parentCell]
  if { $parentObj == "" } {
     catch {common::send_gid_msg -ssname BD::TCL -id 2090 -severity "ERROR" "Unable to find parent cell <$parentCell>!"}
     return
  }

  # Make sure parentObj is hier blk
  set parentType [get_property TYPE $parentObj]
  if { $parentType ne "hier" } {
     catch {common::send_gid_msg -ssname BD::TCL -id 2091 -severity "ERROR" "Parent <$parentObj> has TYPE = <$parentType>. Expected to be <hier>."}
     return
  }

  # Save current instance; Restore later
  set oldCurInst [current_bd_instance .]

  # Set parent object as current
  current_bd_instance $parentObj


  # Create interface ports
  set DDR3 [ create_bd_intf_port -mode Master -vlnv xilinx.com:interface:ddrx_rtl:1.0 DDR3 ]

  set rom [ create_bd_intf_port -mode Master -vlnv xilinx.com:interface:bram_rtl:1.0 rom ]
  set_property -dict [ list \
   CONFIG.MASTER_TYPE {BRAM_CTRL} \
   CONFIG.READ_WRITE_MODE {READ_WRITE} \
   ] $rom

  set MII [ create_bd_intf_port -mode Master -vlnv xilinx.com:interface:mii_rtl:1.0 MII ]

  set MDIO [ create_bd_intf_port -mode Master -vlnv xilinx.com:interface:mdio_rtl:1.0 MDIO ]


  # Create ports
  set CLK100MHZ [ create_bd_port -dir I -type clk -freq_hz 100000000 CLK100MHZ ]
  set ck_rst [ create_bd_port -dir I -type rst ck_rst ]
  set_property -dict [ list \
   CONFIG.POLARITY {ACTIVE_LOW} \
 ] $ck_rst
  set uart_txd [ create_bd_port -dir O uart_txd ]
  set uart_rxd [ create_bd_port -dir I uart_rxd ]
  set gpio_led [ create_bd_port -dir O -from 2 -to 0 gpio_led ]
  set sw [ create_bd_port -dir I -from 3 -to 0 sw ]
  set init_calib_complete [ create_bd_port -dir O init_calib_complete ]
  set ui_clk [ create_bd_port -dir O -type clk ui_clk ]
  set qspi_io0_o [ create_bd_port -dir O qspi_io0_o ]
  set qspi_io0_t [ create_bd_port -dir O qspi_io0_t ]
  set qspi_io1_o [ create_bd_port -dir O qspi_io1_o ]
  set qspi_io1_t [ create_bd_port -dir O qspi_io1_t ]
  set qspi_ss_t [ create_bd_port -dir O qspi_ss_t ]
  set qspi_ss_o [ create_bd_port -dir O -from 0 -to 0 qspi_ss_o ]
  set qspi_io0_i [ create_bd_port -dir I qspi_io0_i ]
  set qspi_io1_i [ create_bd_port -dir I qspi_io1_i ]
  set qspi_ss_i [ create_bd_port -dir I qspi_ss_i ]
  set eth_ref_clk_25 [ create_bd_port -dir O -type clk eth_ref_clk_25 ]

  # Create instance: clk_wiz_0, and set properties
  set clk_wiz_0 [ create_bd_cell -type ip -vlnv xilinx.com:ip:clk_wiz clk_wiz_0 ]
  set_property -dict [list \
    CONFIG.CLKOUT1_REQUESTED_OUT_FREQ {200.000} \
    CONFIG.CLKOUT1_USED {true} \
    CONFIG.CLKOUT2_REQUESTED_OUT_FREQ {25.000} \
    CONFIG.CLKOUT2_USED {true} \
    CONFIG.CLK_OUT1_PORT {clk_200} \
    CONFIG.CLK_OUT2_PORT {clk_25} \
    CONFIG.PRIM_IN_FREQ {100.000} \
    CONFIG.PRIM_SOURCE {Single_ended_clock_capable_pin} \
    CONFIG.USE_LOCKED {true} \
    CONFIG.USE_RESET {false} \
  ] $clk_wiz_0


  # Create instance: mig_7series_0, and set properties
  set mig_7series_0 [ create_bd_cell -type ip -vlnv xilinx.com:ip:mig_7series mig_7series_0 ]

  # Generate the PRJ File for MIG
  set str_mig_folder [get_property IP_DIR [ get_ips [ get_property CONFIG.Component_Name $mig_7series_0 ] ] ]
  set str_mig_file_name mig_a7.prj
  set str_mig_file_path ${str_mig_folder}/${str_mig_file_name}
  write_mig_file_system_mig_7series_0_0 $str_mig_file_path

  set_property -dict [list \
    CONFIG.BOARD_MIG_PARAM {Custom} \
    CONFIG.MIG_DONT_TOUCH_PARAM {Custom} \
    CONFIG.RESET_BOARD_INTERFACE {Custom} \
    CONFIG.XML_INPUT_FILE {mig_a7.prj} \
  ] $mig_7series_0


  # Create instance: and_sys_rst, and set properties
  set and_sys_rst [ create_bd_cell -type ip -vlnv xilinx.com:ip:util_vector_logic and_sys_rst ]
  set_property -dict [list \
    CONFIG.C_OPERATION {and} \
    CONFIG.C_SIZE {1} \
  ] $and_sys_rst


  # Create instance: rst_ui, and set properties
  set rst_ui [ create_bd_cell -type ip -vlnv xilinx.com:ip:proc_sys_reset rst_ui ]

  # Create instance: vexii_0, and set properties
  set vexii_0 [ create_bd_cell -type ip -vlnv user.org:user:vexii_axi vexii_0 ]

  # Create instance: periph_xbar, and set properties
  set periph_xbar [ create_bd_cell -type ip -vlnv xilinx.com:ip:axi_crossbar periph_xbar ]
  set_property -dict [list \
    CONFIG.DATA_WIDTH {32} \
    CONFIG.NUM_MI {5} \
    CONFIG.NUM_SI {1} \
    CONFIG.PROTOCOL {AXI4LITE} \
  ] $periph_xbar


  # Create instance: rom_ctrl, and set properties
  set rom_ctrl [ create_bd_cell -type ip -vlnv xilinx.com:ip:axi_bram_ctrl rom_ctrl ]
  set_property -dict [list \
    CONFIG.PROTOCOL {AXI4LITE} \
    CONFIG.SINGLE_PORT_BRAM {1} \
  ] $rom_ctrl


  # Create instance: gpio_0, and set properties
  set gpio_0 [ create_bd_cell -type ip -vlnv xilinx.com:ip:axi_gpio gpio_0 ]
  set_property -dict [list \
    CONFIG.C_ALL_INPUTS {1} \
    CONFIG.C_ALL_OUTPUTS_2 {1} \
    CONFIG.C_GPIO2_WIDTH {3} \
    CONFIG.C_GPIO_WIDTH {4} \
    CONFIG.C_INTERRUPT_PRESENT {0} \
    CONFIG.C_IS_DUAL {1} \
  ] $gpio_0


  # Create instance: irq_concat, and set properties
  set irq_concat [ create_bd_cell -type ip -vlnv xilinx.com:ip:xlconcat irq_concat ]
  set_property -dict [list \
    CONFIG.IN0_WIDTH {1} \
    CONFIG.IN1_WIDTH {30} \
    CONFIG.NUM_PORTS {2} \
  ] $irq_concat


  # Create instance: irq_zero, and set properties
  set irq_zero [ create_bd_cell -type ip -vlnv xilinx.com:ip:xlconstant irq_zero ]
  set_property -dict [list \
    CONFIG.CONST_VAL {0} \
    CONFIG.CONST_WIDTH {30} \
  ] $irq_zero


  # Create instance: uart_0, and set properties
  set uart_0 [ create_bd_cell -type ip -vlnv xilinx.com:ip:axi_uart16550 uart_0 ]
  set_property -dict [list \
    CONFIG.C_HAS_EXTERNAL_XIN {0} \
    CONFIG.C_IS_A_16550 {16550} \
    CONFIG.C_USE_MODEM_PORTS {0} \
    CONFIG.C_USE_USER_PORTS {0} \
  ] $uart_0


  # Create instance: qspi_0, and set properties
  set qspi_0 [ create_bd_cell -type ip -vlnv xilinx.com:ip:axi_quad_spi qspi_0 ]
  set_property -dict [list \
    CONFIG.Async_Clk {0} \
    CONFIG.C_FIFO_DEPTH {256} \
    CONFIG.C_NUM_TRANSFER_BITS {32} \
    CONFIG.C_SCK_RATIO {4} \
    CONFIG.C_SPI_MODE {0} \
    CONFIG.C_TYPE_OF_AXI4_INTERFACE {0} \
    CONFIG.C_USE_STARTUP {1} \
    CONFIG.C_XIP_MODE {0} \
  ] $qspi_0


  # Create instance: eth_0, and set properties
  set eth_0 [ create_bd_cell -type ip -vlnv xilinx.com:ip:axi_ethernetlite eth_0 ]
  set_property -dict [list \
    CONFIG.C_INCLUDE_GLOBAL_BUFFERS {1} \
    CONFIG.C_INCLUDE_INTERNAL_LOOPBACK {0} \
    CONFIG.C_INCLUDE_MDIO {1} \
    CONFIG.C_RX_PING_PONG {1} \
    CONFIG.C_S_AXI_PROTOCOL {AXI4LITE} \
    CONFIG.C_TX_PING_PONG {1} \
  ] $eth_0


  # Create instance: irq_edge_zero_lo, and set properties
  set irq_edge_zero_lo [ create_bd_cell -type ip -vlnv xilinx.com:ip:xlconstant irq_edge_zero_lo ]
  set_property -dict [list \
    CONFIG.CONST_VAL {0} \
    CONFIG.CONST_WIDTH {2} \
  ] $irq_edge_zero_lo


  # Create instance: irq_edge_zero_hi, and set properties
  set irq_edge_zero_hi [ create_bd_cell -type ip -vlnv xilinx.com:ip:xlconstant irq_edge_zero_hi ]
  set_property -dict [list \
    CONFIG.CONST_VAL {0} \
    CONFIG.CONST_WIDTH {28} \
  ] $irq_edge_zero_hi


  # Create instance: irq_edge_concat, and set properties
  set irq_edge_concat [ create_bd_cell -type ip -vlnv xilinx.com:ip:xlconcat irq_edge_concat ]
  set_property -dict [list \
    CONFIG.IN0_WIDTH {2} \
    CONFIG.IN1_WIDTH {1} \
    CONFIG.IN2_WIDTH {28} \
    CONFIG.NUM_PORTS {3} \
  ] $irq_edge_concat


  # Create interface connections
  connect_bd_intf_net -intf_net eth_0_MDIO [get_bd_intf_pins eth_0/MDIO] [get_bd_intf_ports MDIO]
  connect_bd_intf_net -intf_net eth_0_MII [get_bd_intf_pins eth_0/MII] [get_bd_intf_ports MII]
  connect_bd_intf_net -intf_net mig_7series_0_DDR3 [get_bd_intf_ports DDR3] [get_bd_intf_pins mig_7series_0/DDR3]
  connect_bd_intf_net -intf_net periph_xbar_M00_AXI [get_bd_intf_pins periph_xbar/M00_AXI] [get_bd_intf_pins rom_ctrl/S_AXI]
  connect_bd_intf_net -intf_net periph_xbar_M01_AXI [get_bd_intf_pins periph_xbar/M01_AXI] [get_bd_intf_pins uart_0/S_AXI]
  connect_bd_intf_net -intf_net periph_xbar_M02_AXI [get_bd_intf_pins periph_xbar/M02_AXI] [get_bd_intf_pins gpio_0/S_AXI]
  connect_bd_intf_net -intf_net periph_xbar_M03_AXI [get_bd_intf_pins periph_xbar/M03_AXI] [get_bd_intf_pins qspi_0/AXI_LITE]
  connect_bd_intf_net -intf_net periph_xbar_M04_AXI [get_bd_intf_pins periph_xbar/M04_AXI] [get_bd_intf_pins eth_0/S_AXI]
  connect_bd_intf_net -intf_net rom_ctrl_BRAM_PORTA [get_bd_intf_pins rom_ctrl/BRAM_PORTA] [get_bd_intf_ports rom]
  connect_bd_intf_net -intf_net vexii_0_m_axi_mem [get_bd_intf_pins vexii_0/m_axi_mem] [get_bd_intf_pins mig_7series_0/S_AXI]
  connect_bd_intf_net -intf_net vexii_0_m_axi_periph [get_bd_intf_pins vexii_0/m_axi_periph] [get_bd_intf_pins periph_xbar/S00_AXI]

  # Create port connections
  connect_bd_net -net CLK100MHZ_1  [get_bd_ports CLK100MHZ] \
  [get_bd_pins clk_wiz_0/clk_in1]
  connect_bd_net -net and_sys_rst_Res  [get_bd_pins and_sys_rst/Res] \
  [get_bd_pins mig_7series_0/sys_rst]
  connect_bd_net -net ck_rst_1  [get_bd_ports ck_rst] \
  [get_bd_pins and_sys_rst/Op1]
  connect_bd_net -net clk_wiz_0_clk_25  [get_bd_pins clk_wiz_0/clk_25] \
  [get_bd_ports eth_ref_clk_25]
  connect_bd_net -net clk_wiz_0_clk_200  [get_bd_pins clk_wiz_0/clk_200] \
  [get_bd_pins mig_7series_0/sys_clk_i]
  connect_bd_net -net clk_wiz_0_locked  [get_bd_pins clk_wiz_0/locked] \
  [get_bd_pins and_sys_rst/Op2]
  connect_bd_net -net eth_0_ip2intc_irpt  [get_bd_pins eth_0/ip2intc_irpt] \
  [get_bd_pins irq_edge_concat/In1]
  connect_bd_net -net gpio_0_gpio2_io_o  [get_bd_pins gpio_0/gpio2_io_o] \
  [get_bd_ports gpio_led]
  connect_bd_net -net irq_concat_dout  [get_bd_pins irq_concat/dout] \
  [get_bd_pins vexii_0/irq]
  connect_bd_net -net irq_edge_concat_dout  [get_bd_pins irq_edge_concat/dout] \
  [get_bd_pins vexii_0/irq_edge]
  connect_bd_net -net irq_edge_zero_hi_dout  [get_bd_pins irq_edge_zero_hi/dout] \
  [get_bd_pins irq_edge_concat/In2]
  connect_bd_net -net irq_edge_zero_lo_dout  [get_bd_pins irq_edge_zero_lo/dout] \
  [get_bd_pins irq_edge_concat/In0]
  connect_bd_net -net irq_zero_dout  [get_bd_pins irq_zero/dout] \
  [get_bd_pins irq_concat/In1]
  connect_bd_net -net mig_7series_0_init_calib_complete  [get_bd_pins mig_7series_0/init_calib_complete] \
  [get_bd_pins rst_ui/dcm_locked] \
  [get_bd_ports init_calib_complete]
  connect_bd_net -net mig_7series_0_ui_clk  [get_bd_pins mig_7series_0/ui_clk] \
  [get_bd_pins rst_ui/slowest_sync_clk] \
  [get_bd_pins vexii_0/aclk] \
  [get_bd_pins periph_xbar/aclk] \
  [get_bd_pins rom_ctrl/s_axi_aclk] \
  [get_bd_pins gpio_0/s_axi_aclk] \
  [get_bd_pins uart_0/s_axi_aclk] \
  [get_bd_ports ui_clk] \
  [get_bd_pins qspi_0/s_axi_aclk] \
  [get_bd_pins qspi_0/ext_spi_clk] \
  [get_bd_pins eth_0/s_axi_aclk]
  connect_bd_net -net mig_7series_0_ui_clk_sync_rst  [get_bd_pins mig_7series_0/ui_clk_sync_rst] \
  [get_bd_pins rst_ui/ext_reset_in]
  connect_bd_net -net qspi_0_io0_o  [get_bd_pins qspi_0/io0_o] \
  [get_bd_ports qspi_io0_o]
  connect_bd_net -net qspi_0_io0_t  [get_bd_pins qspi_0/io0_t] \
  [get_bd_ports qspi_io0_t]
  connect_bd_net -net qspi_0_io1_o  [get_bd_pins qspi_0/io1_o] \
  [get_bd_ports qspi_io1_o]
  connect_bd_net -net qspi_0_io1_t  [get_bd_pins qspi_0/io1_t] \
  [get_bd_ports qspi_io1_t]
  connect_bd_net -net qspi_0_ss_o  [get_bd_pins qspi_0/ss_o] \
  [get_bd_ports qspi_ss_o]
  connect_bd_net -net qspi_0_ss_t  [get_bd_pins qspi_0/ss_t] \
  [get_bd_ports qspi_ss_t]
  connect_bd_net -net qspi_io0_i_1  [get_bd_ports qspi_io0_i] \
  [get_bd_pins qspi_0/io0_i]
  connect_bd_net -net qspi_io1_i_1  [get_bd_ports qspi_io1_i] \
  [get_bd_pins qspi_0/io1_i]
  connect_bd_net -net qspi_ss_i_1  [get_bd_ports qspi_ss_i] \
  [get_bd_pins qspi_0/ss_i]
  connect_bd_net -net rst_ui_peripheral_aresetn  [get_bd_pins rst_ui/peripheral_aresetn] \
  [get_bd_pins mig_7series_0/aresetn] \
  [get_bd_pins vexii_0/aresetn] \
  [get_bd_pins periph_xbar/aresetn] \
  [get_bd_pins rom_ctrl/s_axi_aresetn] \
  [get_bd_pins gpio_0/s_axi_aresetn] \
  [get_bd_pins uart_0/s_axi_aresetn] \
  [get_bd_pins qspi_0/s_axi_aresetn] \
  [get_bd_pins eth_0/s_axi_aresetn]
  connect_bd_net -net sw_1  [get_bd_ports sw] \
  [get_bd_pins gpio_0/gpio_io_i]
  connect_bd_net -net uart_0_ip2intc_irpt  [get_bd_pins uart_0/ip2intc_irpt] \
  [get_bd_pins irq_concat/In0]
  connect_bd_net -net uart_0_sout  [get_bd_pins uart_0/sout] \
  [get_bd_ports uart_txd]
  connect_bd_net -net uart_rxd_1  [get_bd_ports uart_rxd] \
  [get_bd_pins uart_0/sin]

  # Create address segments
  assign_bd_address -offset 0x80000000 -range 0x10000000 -target_address_space [get_bd_addr_spaces vexii_0/m_axi_mem] [get_bd_addr_segs mig_7series_0/memmap/memaddr] -force
  assign_bd_address -offset 0x95000000 -range 0x00010000 -target_address_space [get_bd_addr_spaces vexii_0/m_axi_periph] [get_bd_addr_segs eth_0/S_AXI/Reg] -force
  assign_bd_address -offset 0x94000000 -range 0x00010000 -target_address_space [get_bd_addr_spaces vexii_0/m_axi_periph] [get_bd_addr_segs gpio_0/S_AXI/Reg] -force
  assign_bd_address -offset 0x93000000 -range 0x00010000 -target_address_space [get_bd_addr_spaces vexii_0/m_axi_periph] [get_bd_addr_segs qspi_0/AXI_LITE/Reg] -force
  assign_bd_address -offset 0x00000000 -range 0x00008000 -target_address_space [get_bd_addr_spaces vexii_0/m_axi_periph] [get_bd_addr_segs rom_ctrl/S_AXI/Mem0] -force
  assign_bd_address -offset 0x92000000 -range 0x00010000 -target_address_space [get_bd_addr_spaces vexii_0/m_axi_periph] [get_bd_addr_segs uart_0/S_AXI/Reg] -force


  # Restore current instance
  current_bd_instance $oldCurInst

  validate_bd_design
  save_bd_design
}
# End of create_root_design()


##################################################################
# MAIN FLOW
##################################################################

create_root_design ""


