#!/usr/bin/env sh
# DOS Navigator Revived (DNR) - Zero-dependency POSIX FLOSS build script
# Requires ONLY Free Pascal Compiler (fpc >= 3.2.2).
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
cd "$ROOT"

if [ "${1:-}" = "clean" ]; then
    rm -rf build dist src/pascal/embedded_resources.inc src/pascal/embedded_fonts.inc
    echo "Cleaned build/, dist/, and src/pascal/embedded_resources.inc"
    exit 0
fi

FPC="${FPC:-fpc}"
# The compiler for the target, when that is not the one that builds the host tools
# (tools/macos/build.py sets it to build for macOS on Linux).
CROSS_FPC="${CROSS_FPC:-$FPC}"
if ! command -v "$FPC" >/dev/null 2>&1; then
    echo "ERROR: Free Pascal Compiler (fpc) not found in PATH." >&2
    exit 1
fi

HOST_OS="$("$FPC" -iSO)"
HOST_CPU="$("$FPC" -iSP)"
TARGET_OS="${TARGET_OS:-$("$FPC" -iTO)}"
TARGET_CPU="${TARGET_CPU:-$("$FPC" -iTP)}"
EXTRA_FPCFLAGS="${EXTRA_FPCFLAGS:-}"

HOST_EXT=""
case "$HOST_OS" in win32|win64) HOST_EXT=".exe" ;; esac
EXE_EXT=""
case "$TARGET_OS" in win32|win64) EXE_EXT=".exe" ;; esac

HOST_DIR="build/host-${HOST_OS}-${HOST_CPU}"
UNIT_DIR="build/units-${TARGET_OS}-${TARGET_CPU}"
# Free Pascal's link script has a fixed name next to the output, so targets that are
# compiled at the same time need different directories.
OUT_DIR="${OUT_DIR:-dist}"
OUT_BIN="${OUT_DIR}/dn-${TARGET_OS}-${TARGET_CPU}${EXE_EXT}"

mkdir -p "$HOST_DIR" "$UNIT_DIR" "$OUT_DIR"

# fd, TMSU, ExifTool, ELinks and Himalaya, packed by tools/bundle/build.py, become part of the binary.
TOOLS_DIR="build/tools/${TARGET_OS}-${TARGET_CPU}"
TOOLS_FLAGS=""
if [ -f "${TOOLS_DIR}/fd.pak" ]; then
    # TOOLS_AS assembles for the target, when that is not this system
    if [ "$TARGET_OS" = "darwin" ]; then
        python3 tools/bundle/pack.py macho "$TOOLS_DIR" "${TOOLS_DIR}/dn_tools.s"
        ${TOOLS_AS:-cc -c} -o "${TOOLS_DIR}/dn_tools.o" "${TOOLS_DIR}/dn_tools.s"
    else
        python3 tools/bundle/pack.py elf "$TOOLS_DIR" "${TOOLS_DIR}/dn_tools.s"
        ${TOOLS_AS:-as} -o "${TOOLS_DIR}/dn_tools.o" "${TOOLS_DIR}/dn_tools.s"
    fi
    TOOLS_FLAGS="-dDN_TOOLS -Fo${TOOLS_DIR}"
elif [ "${1:-}" != "resources" ]; then
    echo "NOTE: ${TOOLS_DIR} is empty, so this dn will not carry fd, TMSU, ExifTool, ELinks and Himalaya."
    echo "      tools/bundle/build.py makes them."
fi
# PDFium, from the same place, is linked in
if [ -f "${TOOLS_DIR}/libdnrpdf.a" ]; then
    TOOLS_FLAGS="${TOOLS_FLAGS} -dDN_PDF -Fl${TOOLS_DIR}"
elif [ "${1:-}" != "resources" ]; then
    echo "NOTE: ${TOOLS_DIR}/libdnrpdf.a is missing, so this dn will not show PDF documents."
fi

MACOS_FLAGS=""
if [ "$HOST_OS" = "darwin" ] && command -v xcrun >/dev/null 2>&1; then
    MACOS_SDK="$(xcrun --show-sdk-path 2>/dev/null || true)"
    if [ -n "$MACOS_SDK" ]; then
        MACOS_FLAGS="-XR${MACOS_SDK}"
    fi
fi
if [ "$HOST_OS" = "darwin" ] && [ "$TARGET_CPU" = "x86_64" ]; then
    # Xcode 16+ Mach-O assembler rejects FPC's non-private _$UNIT$_Lj* labels inside .cfi_startproc
    # unless preceded by Mach-O .alt_entry. Wrap clang/as via FPC's -FD directory.
    SHIM_DIR="${ROOT}/${HOST_DIR}/darwin-x64-as"
    mkdir -p "$SHIM_DIR"
    for TOOL in clang as; do
        cat > "${SHIM_DIR}/${TOOL}" <<EOF
#!/bin/sh
for arg in "\$@"; do
    case "\$arg" in
        *.s)
            if [ -f "\$arg" ] && grep -q '^_\\\$' "\$arg" 2>/dev/null; then
                awk '
                    /^[[:space:]]*\\.cfi_startproc/ { incfi=1 }
                    /^[[:space:]]*\\.cfi_endproc/   { incfi=0 }
                    incfi && /^_\\\$[A-Za-z0-9_\$]+:\$/ {
                        sym = substr(\$0, 1, length(\$0)-1)
                        print "\\t.alt_entry " sym
                    }
                    { print }
                ' "\$arg" > "\$arg.tmp" && mv "\$arg.tmp" "\$arg"
            fi
            ;;
    esac
done
exec /usr/bin/${TOOL} "\$@"
EOF
        chmod +x "${SHIM_DIR}/${TOOL}"
    done
    MACOS_FLAGS="${MACOS_FLAGS} -FD${SHIM_DIR}"
    PATH="${SHIM_DIR}:${PATH}"
    export PATH
fi
FPC_COMMON="-Mtp -CPPACKRECORD=1 -Ci- -Sg -Si -O2 -Xs -dDN -dFPC -Fisrc/pascal -Fusrc/pascal -Fusrc/pascal/gui -Fisrc/pascal/gui ${MACOS_FLAGS}"

echo "=== Host: ${HOST_OS}-${HOST_CPU} | Target: ${TARGET_OS}-${TARGET_CPU} | FPC $("$FPC" -iV) ==="

# KEEP_RESOURCES=1 compiles with the includes that "build.sh resources" generated,
# so that several targets can be compiled at the same time.
if [ -z "${KEEP_RESOURCES:-}" ]; then
echo "=== [1/4] Building host resource & help compilers (RCP, TVHC, MKRES) ==="
"$FPC" -O2 -Xs $MACOS_FLAGS -FU"$HOST_DIR" -o"${HOST_DIR}/mkres${HOST_EXT}" src/pascal/MKRES.PAS
# RCP is compiled from the units of dn, and some of them need the fonts
"./${HOST_DIR}/mkres${HOST_EXT}" --fonts RESOURCE/FONTS src/pascal/embedded_fonts.inc
"$FPC" $FPC_COMMON -FU"$HOST_DIR" -o"${HOST_DIR}/rcp${HOST_EXT}" src/pascal/RCP.PAS
"$FPC" $FPC_COMMON -FU"$HOST_DIR" -o"${HOST_DIR}/tvhc${HOST_EXT}" src/pascal/TVHC.PAS

echo "=== [2/4] Compiling English & Russian resources (.DLG, .LNG, .HLP) ==="
"./${HOST_DIR}/rcp${HOST_EXT}"
"./${HOST_DIR}/tvhc${HOST_EXT}" RESOURCE/ENGLISH/DNHELP.HTX build/DN.HLP build/DNHELP.PAS
"./${HOST_DIR}/tvhc${HOST_EXT}" RESOURCE/RUSSIAN/DNHELP.HTX build/DNRUS.HLP build/DNRUSHELP.PAS

echo "=== [3/4] Embedding resources into monolithic Pascal include ==="
"./${HOST_DIR}/mkres${HOST_EXT}" build src/pascal/embedded_resources.inc
fi
if [ "${1:-}" = "resources" ]; then exit 0; fi

echo "=== [4/4] Compiling monolithic DOS Navigator (${OUT_BIN}) ==="
# Free Pascal does not notice that a define changed
rm -f "${UNIT_DIR}"/dngpak.* "${UNIT_DIR}"/dngpdf.*
"$CROSS_FPC" -T"$TARGET_OS" -P"$TARGET_CPU" $FPC_COMMON -dEMBED_RESOURCES $TOOLS_FLAGS $EXTRA_FPCFLAGS -FU"$UNIT_DIR" -o"$OUT_BIN" src/pascal/DN.PAS
cp -f "$OUT_BIN" "build/dn${EXE_EXT}"

echo "=== Build succeeded ==="
ls -lh "$OUT_BIN"
if [ "$TARGET_OS" = "$HOST_OS" ] && [ "$TARGET_CPU" = "$HOST_CPU" ]; then
    "./$OUT_BIN" --version
fi
