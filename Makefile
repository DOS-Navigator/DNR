# DOS Navigator Revived (DNR) - Cross-Platform FLOSS Build (Free Pascal only)
# Requires ONLY Free Pascal Compiler (fpc >= 3.2.2) -- zero NASM, zero Python, zero ncurses.

FPC       ?= fpc
TARGET_OS ?= $(shell $(FPC) -iTO)
TARGET_CPU ?= $(shell $(FPC) -iTP)

HOST_OS   := $(shell $(FPC) -iSO)
HOST_CPU  := $(shell $(FPC) -iSP)
HOST_EXT  := $(if $(filter win32 win64,$(HOST_OS)),.exe,)

BUILD_DIR := build
DIST_DIR  := dist
HOST_DIR  := $(BUILD_DIR)/host-$(HOST_OS)-$(HOST_CPU)
UNIT_DIR  := $(BUILD_DIR)/units-$(TARGET_OS)-$(TARGET_CPU)

EXE_EXT   := $(if $(filter win32 win64,$(TARGET_OS)),.exe,)

OUT_NAME  := dn-$(TARGET_OS)-$(TARGET_CPU)$(EXE_EXT)
OUT_BIN   := $(DIST_DIR)/$(OUT_NAME)

FPC_COMMON := -Mtp -CPPACKRECORD=1 -Ci- -Sg -Si -O2 -Xs -dDN -dFPC -Fisrc/pascal -Fusrc/pascal
FPC_TARGET := -T$(TARGET_OS) -P$(TARGET_CPU) $(FPC_COMMON) -dEMBED_RESOURCES -FU$(UNIT_DIR) $(EXTRA_FPCFLAGS)

.PHONY: all clean verify resources

all: $(OUT_BIN)

$(HOST_DIR)/rcp$(HOST_EXT): src/pascal/RCP.PAS
	@mkdir -p $(HOST_DIR)
	$(FPC) $(FPC_COMMON) -FU$(HOST_DIR) -o$@ $<

$(HOST_DIR)/tvhc$(HOST_EXT): src/pascal/TVHC.PAS
	@mkdir -p $(HOST_DIR)
	$(FPC) $(FPC_COMMON) -FU$(HOST_DIR) -o$@ $<

$(HOST_DIR)/mkres$(HOST_EXT): src/pascal/MKRES.PAS
	@mkdir -p $(HOST_DIR)
	$(FPC) -O2 -Xs -FU$(HOST_DIR) -o$@ $<

$(BUILD_DIR)/DN.DLG $(BUILD_DIR)/DN.LNG $(BUILD_DIR)/DNRUS.DLG $(BUILD_DIR)/DNRUS.LNG: $(HOST_DIR)/rcp$(HOST_EXT) RCP.INI RESOURCE/ENGLISH/DN.DNL RESOURCE/ENGLISH/DN.DNR RESOURCE/RUSSIAN/DN.DNL RESOURCE/RUSSIAN/DN.DNR
	@mkdir -p $(BUILD_DIR)
	./$(HOST_DIR)/rcp$(HOST_EXT)

$(BUILD_DIR)/DN.HLP: $(HOST_DIR)/tvhc$(HOST_EXT) RESOURCE/ENGLISH/DNHELP.HTX
	@mkdir -p $(BUILD_DIR)
	./$(HOST_DIR)/tvhc$(HOST_EXT) RESOURCE/ENGLISH/DNHELP.HTX $(BUILD_DIR)/DN.HLP $(BUILD_DIR)/DNHELP.PAS

$(BUILD_DIR)/DNRUS.HLP: $(HOST_DIR)/tvhc$(HOST_EXT) RESOURCE/RUSSIAN/DNHELP.HTX
	@mkdir -p $(BUILD_DIR)
	./$(HOST_DIR)/tvhc$(HOST_EXT) RESOURCE/RUSSIAN/DNHELP.HTX $(BUILD_DIR)/DNRUS.HLP $(BUILD_DIR)/DNRUSHELP.PAS

src/pascal/embedded_resources.inc: $(HOST_DIR)/mkres$(HOST_EXT) $(BUILD_DIR)/DN.DLG $(BUILD_DIR)/DN.LNG $(BUILD_DIR)/DNRUS.DLG $(BUILD_DIR)/DNRUS.LNG $(BUILD_DIR)/DN.HLP $(BUILD_DIR)/DNRUS.HLP
	./$(HOST_DIR)/mkres$(HOST_EXT) $(BUILD_DIR) src/pascal/embedded_resources.inc

resources: src/pascal/embedded_resources.inc

$(OUT_BIN): src/pascal/embedded_resources.inc src/pascal/DN.PAS src/pascal/DNPLAT.PAS
	@mkdir -p $(UNIT_DIR) $(DIST_DIR)
	$(FPC) $(FPC_TARGET) -o$@ src/pascal/DN.PAS
	cp -f $@ $(BUILD_DIR)/dn$(EXE_EXT)
	@ls -lh $@

verify: $(OUT_BIN)
	./$(OUT_BIN) --version
	./$(OUT_BIN) --help

clean:
	rm -rf $(BUILD_DIR) $(DIST_DIR) src/pascal/embedded_resources.inc
