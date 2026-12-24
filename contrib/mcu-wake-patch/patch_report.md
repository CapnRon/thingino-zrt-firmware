# MCU HTTP-wake patch build report (rev3)

Built offline; nothing was flashed by this script.

## Inputs

- CODE1 `recovery6461/fw_update1.bin` md5 `a9c204e1cf71b009bff521afe09bba6b` (unchanged)
- CODE2 `recovery6461/fw_update2.bin` md5 `3bfea557d0d7e8618e4c62f6bf3b7602` size 1834520

## Outputs

- `fw_update2_wake.bin` size 1834520 md5 `1d8fb972a8a38b8c6129d74bceffd560` sha256 `3a8807712a5b3f46172d06a09f9e91e49e1bcdf6c7e8d6b506cc540694185f8f`
- `mcu_fw_wake.bin` size 680984 md5 `8453873dc7230ae61556253592e93053`
  - vendor layout (rev3 fix): header 0x200 + CODE1 147374 B zlib (padded to 512) + CODE2 532966 B zlib (padded to 256) + 24 B `iot_updata_param` footer; checksum 0x9265, iot_version 0x66b3
  - compression: testzlib / testzlib; stock bundle rebuild byte-identical: True

## Patch points (CODE2 VMA, base 0x140000)

- `0x1994c0` (file 0x594c0): `jal ra, 0x135848` -> `jal ra, 0x1ff900` (word `0xb889c0ef` -> `0x440660ef`)
- `0x1fec28` name_ptr `0x1fcad0` -> `0x1ffa18` (`AT+NET_WAKE`)
- `0x1fec2c` handler_ptr `0x1b8550` -> `0x1ff9c0`
- `0x1ff900`..`0x1ffc0e` (file 0xbf900): stub + response data in zero padding (782 B)

## Stub symbols

- `wake_hook` = `0x1ff900`
- `at_net_wake` = `0x1ff9c0`
- `str_name` = `0x1ffa18`
- `resp_wake` = `0x1ffa24`
- `resp_awake` = `0x1ffb97`
- `resp_wake_end` = `0x1ffb97`
- `resp_awake_end` = `0x1ffc0e`

## HTTP behavior

- Inbound `GET ` payload on the AT socket server (port 55555):
  - if `master_off_check` (0x138f4e) says master is off -> `master_power_on(2)` (0x138de8), then reply `371 B` 200 HTML page with meta refresh `35s` to `https://192.168.2.128/`
  - if master is already on -> reply `119 B` `302 Found` to `https://192.168.2.128/`
- Response sent with `atbmconn_send(linkID, buf, len)` (0x19fd1c).
- Non-`GET ` data passes through to the stock receive callback unchanged.
- `AT+NET_WAKE` arms `SOCKETMUX 1` + `SOCKETSERVER 1 55555` using stack argument buffers.

## Verification

- changed bytes: 749 across only the 3 intended ranges
- CODE2 size unchanged; bundle zlib round-trip verified; disassembly below

### Responses

```http
HTTP/1.1 200 OK
Content-Type: text/html; charset=utf-8
Content-Length: 247
Connection: close
Cache-Control: no-store

<!doctype html><meta charset=utf-8><title>Waking camera</title><meta http-equiv="refresh" content="35;url=https://192.168.2.128/"><h1>Waking camera...</h1><p>Redirecting to the <a href="https://192.168.2.128/">web UI</a> in about 35 seconds...</p>
```
```http
HTTP/1.1 302 Found
Location: https://192.168.2.128/
Content-Length: 0
Connection: close
Cache-Control: no-store


```

### Disassembly

```
wake_stub.elf:     file format elf32-littleriscv


Disassembly of section .text:

001ff900 <wake_hook>:
  1ff900:	fe010113          	addi	sp,sp,-32
  1ff904:	00112e23          	sw	ra,28(sp)
  1ff908:	00a12c23          	sw	a0,24(sp)
  1ff90c:	00912a23          	sw	s1,20(sp)
  1ff910:	01212823          	sw	s2,16(sp)
  1ff914:	00400293          	li	t0,4
  1ff918:	0854e663          	bltu	s1,t0,1ff9a4 <wake_hook+0xa4>
  1ff91c:	00094303          	lbu	t1,0(s2)
  1ff920:	04700393          	li	t2,71
  1ff924:	08731063          	bne	t1,t2,1ff9a4 <wake_hook+0xa4>
  1ff928:	00194303          	lbu	t1,1(s2)
  1ff92c:	04500393          	li	t2,69
  1ff930:	06731a63          	bne	t1,t2,1ff9a4 <wake_hook+0xa4>
  1ff934:	00294303          	lbu	t1,2(s2)
  1ff938:	05400393          	li	t2,84
  1ff93c:	06731463          	bne	t1,t2,1ff9a4 <wake_hook+0xa4>
  1ff940:	00394303          	lbu	t1,3(s2)
  1ff944:	02000393          	li	t2,32
  1ff948:	04731e63          	bne	t1,t2,1ff9a4 <wake_hook+0xa4>
  1ff94c:	01812503          	lw	a0,24(sp)
  1ff950:	ef9350ef          	jal	135848 <atbmconn_get_link_id>
  1ff954:	00a12623          	sw	a0,12(sp)
  1ff958:	df6390ef          	jal	138f4e <master_off_check>
  1ff95c:	02050663          	beqz	a0,1ff988 <wake_hook+0x88>
  1ff960:	00200513          	li	a0,2
  1ff964:	c84390ef          	jal	138de8 <master_power_on>
  1ff968:	00c12503          	lw	a0,12(sp)
  1ff96c:	00000597          	auipc	a1,0x0
  1ff970:	0b858593          	addi	a1,a1,184 # 1ffa24 <resp_wake>
  1ff974:	00000297          	auipc	t0,0x0
  1ff978:	22328293          	addi	t0,t0,547 # 1ffb97 <resp_awake>
  1ff97c:	40b28633          	sub	a2,t0,a1
  1ff980:	b9ca00ef          	jal	19fd1c <atbmconn_send>
  1ff984:	0200006f          	j	1ff9a4 <wake_hook+0xa4>
  1ff988:	00c12503          	lw	a0,12(sp)
  1ff98c:	00000597          	auipc	a1,0x0
  1ff990:	20b58593          	addi	a1,a1,523 # 1ffb97 <resp_awake>
  1ff994:	00000297          	auipc	t0,0x0
  1ff998:	27a28293          	addi	t0,t0,634 # 1ffc0e <resp_awake_end>
  1ff99c:	40b28633          	sub	a2,t0,a1
  1ff9a0:	b7ca00ef          	jal	19fd1c <atbmconn_send>
  1ff9a4:	01412483          	lw	s1,20(sp)
  1ff9a8:	01012903          	lw	s2,16(sp)
  1ff9ac:	01812503          	lw	a0,24(sp)
  1ff9b0:	e99350ef          	jal	135848 <atbmconn_get_link_id>
  1ff9b4:	01c12083          	lw	ra,28(sp)
  1ff9b8:	02010113          	addi	sp,sp,32
  1ff9bc:	00008067          	ret

001ff9c0 <at_net_wake>:
  1ff9c0:	fd010113          	addi	sp,sp,-48
  1ff9c4:	02112623          	sw	ra,44(sp)
  1ff9c8:	00012023          	sw	zero,0(sp)
  1ff9cc:	00012423          	sw	zero,8(sp)
  1ff9d0:	00012623          	sw	zero,12(sp)
  1ff9d4:	00012823          	sw	zero,16(sp)
  1ff9d8:	000032b7          	lui	t0,0x3
  1ff9dc:	12028293          	addi	t0,t0,288 # 3120 <atbmconn_get_link_id-0x132728>
  1ff9e0:	00512023          	sw	t0,0(sp)
  1ff9e4:	352032b7          	lui	t0,0x35203
  1ff9e8:	12028293          	addi	t0,t0,288 # 35203120 <resp_awake_end+0x35003512>
  1ff9ec:	00512423          	sw	t0,8(sp)
  1ff9f0:	353532b7          	lui	t0,0x35353
  1ff9f4:	53528293          	addi	t0,t0,1333 # 35353535 <resp_awake_end+0x35153927>
  1ff9f8:	00512623          	sw	t0,12(sp)
  1ff9fc:	00010513          	mv	a0,sp
  1ffa00:	875990ef          	jal	199274 <at_socketmux>
  1ffa04:	00810513          	addi	a0,sp,8
  1ffa08:	9b7990ef          	jal	1993be <at_socketserver>
  1ffa0c:	02c12083          	lw	ra,44(sp)
  1ffa10:	03010113          	addi	sp,sp,48
  1ffa14:	00008067          	ret
```
