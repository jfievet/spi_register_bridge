from pathlib import Path
from vunit import VUnit

ROOT = Path(__file__).parent / "../../"

VU = VUnit.from_argv()
VU.add_vhdl_builtins()
VU.add_random()
VU.add_verification_components()

LIB = VU.add_library("lib")
LIB.add_source_files( ROOT / "rtl_common" / "src" / "*.vhd")
LIB.add_source_files( ROOT / "src" / "*.vhd")
LIB.add_source_files( ROOT / "tb" / "axi_spi_master.vhd")
LIB.add_source_files( ROOT / "tb" / "register_mode" / "top_integration_tb.vhd")

VU.set_sim_option('modelsim.init_files.after_load', [str(ROOT / 'sim' / 'register_mode' / 'wave_top_integration_tb.do')])
VU.set_sim_option('modelsim.vsim_flags', ["-voptargs=\"+acc\""])

TB = LIB.test_bench("top_integration_tb")
TB.add_config(name="async_reset", generics={"G_SYNC_RESET": False})
TB.add_config(name="sync_reset", generics={"G_SYNC_RESET": True})

VU.main()
