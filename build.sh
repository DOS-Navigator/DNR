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
OUT_BIN="dist/dn-${TARGET_OS}-${TARGET_CPU}${EXE_EXT}"

mkdir -p "$HOST_DIR" "$UNIT_DIR" dist

MACOS_FLAGS=""
if [ "$TARGET_OS" = "darwin" ] && command -v xcrun >/dev/null 2>&1; then
    MACOS_SDK="$(xcrun --show-sdk-path 2>/dev/null || true)"
    if [ -n "$MACOS_SDK" ]; then
        MACOS_FLAGS="-XR${MACOS_SDK}"
    fi
fi
if [ "$TARGET_OS" = "darwin" ] && [ "$TARGET_CPU" = "x86_64" ]; then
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

echo "=== [1/4] Building host resource & help compilers (RCP, TVHC, MKRES) ==="
"$FPC" $FPC_COMMON -FU"$HOST_DIR" -o"${HOST_DIR}/rcp${HOST_EXT}" src/pascal/RCP.PAS
"$FPC" $FPC_COMMON -FU"$HOST_DIR" -o"${HOST_DIR}/tvhc${HOST_EXT}" src/pascal/TVHC.PAS
"$FPC" -O2 -Xs $MACOS_FLAGS -FU"$HOST_DIR" -o"${HOST_DIR}/mkres${HOST_EXT}" src/pascal/MKRES.PAS

echo "=== [2/4] Compiling English & Russian resources (.DLG, .LNG, .HLP) ==="
"./${HOST_DIR}/rcp${HOST_EXT}"
"./${HOST_DIR}/tvhc${HOST_EXT}" RESOURCE/ENGLISH/DNHELP.HTX build/DN.HLP build/DNHELP.PAS
"./${HOST_DIR}/tvhc${HOST_EXT}" RESOURCE/RUSSIAN/DNHELP.HTX build/DNRUS.HLP build/DNRUSHELP.PAS

echo "=== [3/4] Embedding resources into monolithic Pascal include ==="
"./${HOST_DIR}/mkres${HOST_EXT}" build src/pascal/embedded_resources.inc
"./${HOST_DIR}/mkres${HOST_EXT}" --fonts RESOURCE/FONTS src/pascal/embedded_fonts.inc

echo "=== [4/4] Compiling monolithic DOS Navigator (${OUT_BIN}) ==="
"$FPC" -T"$TARGET_OS" -P"$TARGET_CPU" $FPC_COMMON -dEMBED_RESOURCES $EXTRA_FPCFLAGS -FU"$UNIT_DIR" -o"$OUT_BIN" src/pascal/DN.PAS
cp -f "$OUT_BIN" "build/dn${EXE_EXT}"

echo "=== Build succeeded ==="
ls -lh "$OUT_BIN"
if [ "$TARGET_OS" = "$HOST_OS" ] && [ "$TARGET_CPU" = "$HOST_CPU" ]; then
    "./$OUT_BIN" --version
fi
