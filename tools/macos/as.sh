#!/bin/sh
# Stands in for clang when Free Pascal assembles for macOS; build.py calls it:
#   as.sh ZIG TARGET -x assembler ... -o file.o file.s
zig=$1; target=$2; shift 2
out=; in=
while [ $# -gt 0 ]; do
    case "$1" in
        -o) out="$2"; shift ;;
        *.s) in="$1" ;;
    esac
    shift
done
# Free Pascal labels constants inside functions with names the assembler takes
# for new functions, which .cfi blocks may not contain; .alt_entry says otherwise.
awk '
    /^[[:space:]]*\.cfi_startproc/ { incfi = 1 }
    /^[[:space:]]*\.cfi_endproc/   { incfi = 0 }
    incfi && /^_\$[A-Za-z0-9_$]+:$/ { print "\t.alt_entry " substr($0, 1, length($0) - 1) }
    { print }
' "$in" > "$in.alt.s" || exit 1
"$zig" cc -target "$target" -c -o "$out" "$in.alt.s"
status=$?
rm -f "$in.alt.s"
exit $status
