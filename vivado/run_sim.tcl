set proj_dir "./vivado/build"
set xsim_dir "$proj_dir/FPGA-QEC-Decoding.sim/CDR_Simulation/behav/xsim"

open_project "$proj_dir/FPGA-QEC-Decoding.xpr"
current_fileset -simset [get_filesets CDR_Simulation]

file mkdir $xsim_dir
file copy -force ./data/syndromes.txt $xsim_dir/syndromes.txt

launch_simulation -simset CDR_Simulation
run all
close_sim

file copy -force $xsim_dir/fpga_sim_preds.txt ./data/fpga_sim_preds.txt
close_project