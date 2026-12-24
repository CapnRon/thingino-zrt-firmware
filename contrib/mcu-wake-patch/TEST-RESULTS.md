# MCU HTTP wake patch (rev3) + vendor bundle + one-shot overlay flash — 2026-12-24

## Final artifacts
- `fw_update2_wake.bin` — patched CODE2 (raw, 1,834,520 B), md5 `1d8fb972a8a38b8c6129d74bceffd560`
- `mcu_fw_wake.bin` — vendor-format `5a47f210` OTA bundle, 680,984 B, md5 `8453873dc7230ae61556253592e93053`
  - header 0x200; CODE1 zlib 147,374 B (padded to 512); CODE2 zlib 532,966 B (padded to 256); 24-byte `iot_updata_param` footer
  - footer: magic 0x32a7, iot_version 0x66b3, checksum 0x9265, len1 147374, len2 532966
  - compression via vendor `testzlib.exe ... 4096 4096 3` under wine
  - builder self-test: reproduces stock vendor bundle byte-for-byte (`stock_match=True`)
- `archive/fw_update2_wake_rev2_token.bin` — earlier token-trigger rev2

## Bundle format (found by decompiling vendor GUI)
- `bootloader_GUI.exe` `OnBnClickedButtonPackZip`:
  - runs `testzlib.exe <fw> 4096 4096 3` -> `_zip.bin`
  - `combin_iot` builds `iot_updata_param` footer after zero-padding CODE2 zip to 256 B; footer checksum = 16-bit sum of CODE2/CODE1 zip words + footer words (checksum field zero)
  - writes 512-B `OtaFwHeader` (magic `5a47f210`, field 0x14 = padded CODE1 zip len, field 0x18 = fw2_update len), CODE1 zip padded to 512 B, then fw2_update (CODE2 zip + pad + footer)
- An earlier custom bundle that omitted padding/footer was rejected by the MCU at the final update ioctl (`end update err:-1`); rebuilt with the above layout it succeeds.

## SoC-side MCU flash (factory path)
- `mcu_test --upgrade_fw=/etc/mcu_fw_stock.bin` (float test) -> `RTOS`/`mcu_test` rc=0; MCU reset; camera needed power-cycle.
- `mcu_test --upgrade_fw=/etc/mcu_fw_wake.bin` (corrected bundle) -> rc=0, no error/segfault; MCU reset.
- After power-cycle and `AT+NET_WAKE`: +OK, bind 55555; HTTP awake -> 302 to https://192.168.2.128/ confirmed.

## One-shot overlay hook (as shipped on camera)
- `/etc/init.d/S11mcuflash` (overlay `/overlay/etc/init.d/S11mcuflash`, 1120 B, mode 755)
- Bundle placed at `/etc/mcu_fw_wake.bin` (overlay `/overlay/etc/mcu_fw_wake.bin`, 680,984 B)
- Script waits for `mcu_test --version` and `--wdt_disable`, runs `mcu_test --upgrade_fw=$BUNDLE`; on rc=0 removes bundle, syncs, logs, reboots.
- Test (first boot): `/etc/mcu_wake_flash.log` (also copied to `/root/a1-work/logs/mcu-wake-oneshot-test.log`):
  - 16:06:16 found bundle; 16:06:25 `upgrade_fw rc=0`; `flash OK: bundle removed; rebooting`
  - `/etc/mcu_fw_wake.bin` gone; `AT+NET_WAKE` + HTTP 302 still work (patched firmware active)
- Test (second reboot): SSH back in 24 s; log file unchanged (411 B, 9 lines); bundle absent; no reflash.

## Camera state at end
- MCU: patched rev3 active (AT+NET_WAKE + HTTP wake).
- SoC: awake at end of test; pwrman hold removed; overlay hook stays installed for future bundles.
