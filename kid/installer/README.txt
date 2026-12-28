kid-installer: the PC-side tooling for kid mode (muOS 2606.0, RG34XX-H). Source of truth for the
C code is GitHub Eric-CoRona/frontend, branch kid-mode-2606. Nothing here is a binary, a save, a ROM,
a stock muOS file or a credential.

File                         Where it lives on the PC (WSL Ubuntu unless noted)      What it is
install-kid.sh               ~/muos-build/install-kid.sh (copy in ~/muos-build/tools)  the card installer (install / --restore / --kidmode-off)
read-perf.sh                 ~/muos-build/read-perf.sh                               read-only: prints the carousel slide timing from the card
check-lag.sh                 ~/muos-build/check-lag.sh                               read-only: looks for causes of in-game lag, copies game saves to the PC (--fix sets full CPU speed)
build-kid.sh                 ~/muos-build/build-kid.sh                               builds the frontend in the Debian 12 arm64 chroot (~/muos-build/bookworm)
patch_os.py                  ~/muos-build/tools/patch_os.py                          generates the audio.sh, headphone.sh, bright.sh, S75bluetooth.sh, halt.sh, S99muos.sh patches
patch_theme.py               ~/muos-build/tools/patch_theme.py                       generates the theme.sh (SHOW_SPLASH) patch
png2bmp.py                   ~/muos-build/png2bmp.py                                 kid/bootlogo.png -> stock-format 24-bit BMP
os-patches/*.patch           (generated for this zip)                                unified diffs: stock 2606.0 script -> kid script, paths under /opt/muos
stock-2606.sha256            (generated for this zip)                                stock hashes the installer requires before replacing a file (its guard)
kid-previous.sha256          ~/muos-build/kid-previous.sha256                        hashes of earlier kid builds the installer may replace
bootlogo-stock.sha256        ~/muos-build/bootlogo-stock.sha256                      muOS boot logos the installer treats as "stock"
staged-SHA256SUMS.txt        Downloads\kidmode-2606\SHA256SUMS (Windows)             hashes of the 32 files the installer puts on the card
tests/sim3.sh                ~/muos-build/tools/tests/                               offline installer tests A-M against a fake card
tests/limitstest.sh          (repo only)                                            volume and brightness limits, against the real scripts with a fake console
tests/clocktest.sh, voltest.sh, voltest2.sh, cmp.sh                                    clock/volume logic tests, device-library check

Not included (kept only on the PC): stock-backup/ (the card's original files), os-stock/ (stock
muOS scripts), the muOS image, the Debian chroot, build outputs, save backups.

Windows folders: install-kid.sh, read-perf.sh and tests/sim3.sh find your Windows user folder
by looking for Downloads\kidmode-2606 under /mnt/c/Users. Set KID_WIN_HOME=/mnt/c/Users/<you>
to point them somewhere else.

To put these on a new PC: copy install-kid.sh, read-perf.sh, build-kid.sh and png2bmp.py to
~/muos-build/, the rest to ~/muos-build/tools/.
