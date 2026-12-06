#!/bin/bash
# Insert the cmcc,rax3000q cases into 11-ath11k-caldata as the first board of
# the IPQ5018 and QCN6122 (b00a040) firmware blocks.  Matching the firmware
# selector instead of patch context survives upstream adding boards nearby.
#
# Raw extract only, no MAC or regdomain patching: this cal blob begins with
# the board's own RF tables, ath11k_patch_mac rewrites bytes 0x0e-0x13 of
# them, the firmware asserts in phyrf_reset.c and never reaches WMI ready.
set -euo pipefail

F="$1/target/linux/qualcommax/ipq50xx/base-files/etc/hotplug.d/firmware/11-ath11k-caldata"

if grep -q 'cmcc,rax3000q)' "$F"; then
    echo "  caldata: cmcc,rax3000q already present, skipping"
    exit 0
fi

awk '
/^"ath11k\/IPQ5018\/hw1\.0\/cal-ahb-c000000\.wifi\.bin"\)/ { off = "0x1000" }
/^"ath11k\/QCN6122\/hw1\.0\/cal-ahb-b00a040\.wifi\.bin"\)/ { off = "0x26800" }
{ print }
off != "" && /^\tcase "\$board" in$/ {
    print "\tcmcc,rax3000q)"
    print "\t\t# Raw extract only: MAC patching breaks this board'\''s cal blob."
    print "\t\tcaldata_extract \"0:art\" " off " 0x20000"
    print "\t\t;;"
    off = ""; n++
}
END { if (n != 2) { print "add-caldata: inserted " n " of 2 cases" > "/dev/stderr"; exit 1 } }
' "$F" > "$F.tmp"
mv "$F.tmp" "$F"
echo "  caldata: cmcc,rax3000q cases added"
