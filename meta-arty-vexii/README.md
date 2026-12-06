# meta-arty-vexii

Yocto (scarthgap) layer for VexiiRiscv on the Digilent Arty A7-35: machine
`arty-vexii` (rv32ima, ilp32 soft-float), linux-yocto 6.6 with a bundled
BusyBox initramfs (`arty-image-initramfs`), board DTB from `sw/dts`, and
upstream OpenSBI 1.4 (`generic`) as `fw_payload` with Linux and the DTB
built in. Build: `kas build arty-vexii.yml` in the repository root.

The root file system is the initramfs in RAM: every change made on the
board (files, passwords, keys) is lost at the next boot. Permanent changes
go into the layer or `arty-vexii.yml`, followed by a rebuild.

BusyBox also has `devmem` for register access from the shell, e.g.
`devmem 0x94000008` reads `gpio_0` GPIO2_DATA (the reset/LED bits).

## SSH (dropbear)

`dropbear` is in the image. `/etc/init.d/arty-ssh` (`rcS.d/S50`, after
the network) starts it in the background, so the login prompt on `ttyS0`
is not delayed:

- the host key is **ed25519** only and is created at every boot (it is in
  RAM). RSA is not used: generating an RSA key takes minutes on this core;
- key generation and the server wait until the kernel random number
  generator is initialised (no hardware RNG; a blocking `getrandom()`
  lets the kernel collect timer jitter, a few seconds);
- messages (host key fingerprint, logins, errors), with the uptime at each
  step, go to `/var/log/arty-ssh.log`.

### Login

The board gets its address by DHCP (`/var/log/udhcpc.eth0.log`,
`ip addr show eth0` on the console):

    ssh root@<ip>
    scp -O file root@<ip>:/tmp/

`scp` needs `-O` (the old SCP protocol, served by dropbear's `scp`): since
OpenSSH 9.0 `scp` uses SFTP by default, and the image has no
`sftp-server` (without `-O`: `Connection closed`, rc 255). The only
packaged `sftp-server` (OpenSSH) links against OpenSSL's libcrypto, about
4.6 MB more in the initramfs and over 30 s more of UART loading. `sftp`
and SFTP clients (sshfs, file managers) do not work for the same reason.
Alternatives without `-O`: `ssh root@<ip> 'cat > /tmp/file' < file`, or
`wget` on the board.

The host key is ed25519 only, and only `ssh-ed25519` is offered as host
key algorithm (a backported dropbear fix in
`recipes-core/dropbear/`; dropbear 2022.83 also offered `rsa-sha2-256`
and `ssh-rsa` without an RSA host key, and a client choosing one was
disconnected).

The host key changes at every boot, so `ssh` warns about a changed host
key after a reboot. For a test board:

    ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null root@<ip>

or remove the old key with `ssh-keygen -R <ip>`.

### Empty root password (default: allowed)

`root` has an empty password (image feature `empty-root-password`, needed
for the console login). By default dropbear runs with `-B` and accepts it
over SSH too: **anyone on the LAN gets a root shell without a password.**
This is for a test board on a private network only.

It is controlled by one variable in `arty-vexii.yml` (`local_conf_header`,
block `ssh`):

    ARTY_SSH_ALLOW_EMPTY_PASSWORD = "1"   # default

| Value | Effect |
|---|---|
| `"1"` | image feature `allow-empty-password`: `DROPBEAR_EXTRA_ARGS` in `/etc/default/dropbear` contains `-B`, `ssh root@<ip>` logs in without a password |
| `"0"` | no `-B`: dropbear refuses empty passwords, root logs in over SSH only with a key (or after a password has been set). The console login on `ttyS0` still works without a password |

To turn the empty SSH password off:

1. In `arty-vexii.yml` set `ARTY_SSH_ALLOW_EMPTY_PASSWORD = "0"`.
2. Add your public key (below), otherwise nobody can log in over SSH.
3. `kas build arty-vexii.yml`, then `tools/mk-flash-img.sh` (and write the
   flash) or load `fw_payload.elf` with `tools/uart_load.py`.
4. Check on the board: `grep DROPBEAR_EXTRA_ARGS /etc/default/dropbear`
   shows no `-B`; the console line of `arty-ssh` says
   `empty passwords refused`; `ssh root@<ip>` without a key asks for a
   password and refuses the empty one.

The variable wins over an `allow-empty-password` in `EXTRA_IMAGE_FEATURES`.
The build stops if `/etc/default/dropbear` does not match it (check
`arty_ssh_config` in `recipes-core/images/arty-image-initramfs.bb`).
Values other than `"0"` and `"1"` are rejected.

### Keys instead of a password (authorized_keys)

Permanent (in the image): give a file on the build host with one or more
public keys in `authorized_keys` format:

    ARTY_SSH_AUTHORIZED_KEYS = "/path/to/id_ed25519.pub"

It is installed as `/home/root/.ssh/authorized_keys` (directory 0700, file
0600). The image is rebuilt when the file changes. Keys of any type
supported by dropbear work (ed25519, ecdsa, rsa).

Until the next boot only (while `-B` is still on, or from the console):

    mkdir -p -m 700 ~/.ssh
    cat >> ~/.ssh/authorized_keys      # paste the public key, then Ctrl-D
    chmod 600 ~/.ssh/authorized_keys

or from the host: `ssh-copy-id root@<ip>`.

A root password instead of keys: Yocto `EXTRA_USERS_PARAMS` with
`usermod -p '<hash>' root` (class `extrausers`) and without the image
feature `empty-root-password`; this also changes the console login.

## Reboot and power-off

`reboot` resets the whole SoC: Linux calls the SBI SRST extension
(`CONFIG_RISCV_SBI`), OpenSBI's `syscon-reboot` driver (DT nodes `/reboot`
and `/soc/syscon@94000000`) sets bit 3 of `gpio_0` GPIO2_DATA
(0x9400_0008, read-modify-write, mask 0x8), and the FPGA logic turns that
into the same reset as the reset button. The FPGA keeps its bitstream
(also one loaded over JTAG); the boot ROM starts again and, as after the
reset button, boots from flash (sw[0] = 1) or waits for an image on the
UART (sw[0] = 0). Console: `reboot: Restarting system`, then the boot ROM
banner.

The OpenSBI banner shows `Platform Reboot Device : syscon-reboot` and
`Platform Shutdown Device : ---`.

`poweroff` (and `halt`): the board cannot switch its power off, so there
is no power-off device. Linux stops all processes, prints
`reboot: Power down`, OpenSBI answers SRST SHUTDOWN with "not supported"
(the kernel prints `sbi_srst_reset: type=0x0 reason=0x0 failed`) and the
CPU stays in a `wfi` loop with the system stopped. Start it again with the
reset button (or a reset over the USB-UART DTR / JTAG).

The OpenSBI part needs `CONFIG_FDT_RESET_SYSCON` and
`CONFIG_FDT_REGMAP_SYSCON` (generic defconfig, checked in both builds) and
the backported upstream fix `sw/opensbi/patches/0003-...` (syscon regmap
register stride; without it OpenSBI 1.4 drops the write at offset 0x8 and
`reboot` only hangs). Linux has no reset or syscon drivers
(`CONFIG_POWER_RESET`, `CONFIG_MFD_SYSCON` off), so nothing in Linux uses
`gpio_0`.
