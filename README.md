# e750-mcu feed

OpenWrt package feed for the OLED/battery MCU of the GL.iNet GL-E750 (Mudi V1/V2):

- `e750-mcu`: the daemon that feeds the screen and handles the buttons
- `luci-app-e750-mcu`: its settings page in LuCI

Tested on Mudi V2 (MCU firmware 2.0.8) with OpenWrt 25.12.6.

> [!NOTE]
> This package was created with Claude Opus 5.5 model. It was tested on my real hardware (GL-E750 V2 with EM060K) and works as expected. I would highly appreciate if you could test it on your hardware and report any issues or suggestions for improvement. Thank you!

## Installation ( You can use *one* of the methods below )


  <details> <summary> <span style="font-size: 1.17em; font-weight: bold;">
  (Method 1)  Using the LuCI upload:
  </span> </summary>

  1. In **System → Software**, upload `e750-mcu-*.apk`. Do **not** click Install,
   leave the dialog open.   ( if you mistakenly did reboot the router and do it again )
  2. `ssh root@192.168.1.1`  `#Add your custom IP if you changed it from the default one.`
  2. On the router, over SSH: `apk add --allow-untrusted --no-network /tmp/upload.apk`
  3. Click Cancel in the dialog, then do the same with `luci-app-e750-mcu-*.apk`.
  4. `reboot`
</details>

  <br/>

  <details> <summary> <span style="font-size: 1.17em; font-weight: bold;">
  (Method 2)  Fully using ssh (upload and install):
  </span> </summary>

Copy both files to the router and install them together:

```sh
scp -O e750-mcu-*.apk luci-app-e750-mcu-*.apk root@192.168.1.1:/tmp/
ssh root@192.168.1.1
apk add --allow-untrusted --no-network /tmp/e750-mcu-*.apk /tmp/luci-app-e750-mcu-*.apk
reboot   # frees ttyS0, which the MCU shares with the login console
```
</details>

  <br/>

  <details> <summary> <span style="font-size: 1.17em; font-weight: bold;">
  (Method 3) Install from the package feed:
  </span> </summary>

```sh
wget -O /etc/apk/keys/e750-feed.pem https://RobusTetus.github.io/e750-mcu/e750-feed.pem
echo 'https://RobusTetus.github.io/e750-mcu/packages.adb' >> /etc/apk/repositories.d/customfeeds.list
apk update
apk add luci-app-e750-mcu   # or only e750-mcu, without the LuCI page
reboot
```

The repository list can also be edited in LuCI under
**System → Software → Configure apk.**
</details>

## Uninstall
From LuCI go to   **System → Software**  then look for e750 and press remove 
**or** from ssh:
```sh
apk del luci-app-e750-mcu e750-mcu
reboot   # brings the login console on ttyS0 back
```

This also deletes the settings and undoes the changes to `/etc/inittab` and to
Wi-Fi networks that the side switch turned on or off. If you added the package
feed, remove its line from `customfeeds.list` and delete `/etc/apk/keys/e750-feed.pem`.

## Build the .apk files from source

**1. Set up a build environment**, here in a Fedora or RHEL based container:

```sh
toolbox create owrt && toolbox enter owrt     # or distrobox
sudo dnf install git make gcc gcc-c++ binutils bzip2 diffutils findutils \
  gawk gettext grep patch perl perl-core python3 python3-setuptools rsync unzip \
  wget which file tar xz zstd ncurses-devel zlib-devel openssl-devel
```

**2. Get OpenWrt and add this feed.** Run this in the folder that contains your
copy of this repository (here `e750-mcu-main`):

```sh
umask 022     # OpenWrt refuses to build with a stricter one; set it in every new shell
cd ~/[THE PROJECT ROOT DIR]  # [Download or clone this repo and cd to it] 
FEED="$PWD"
git clone --branch v25.12.7 --depth 1 https://github.com/openwrt/openwrt.git
cd openwrt
cp feeds.conf.default feeds.conf
echo "src-link e750 $FEED" >> feeds.conf
./scripts/feeds update -a
./scripts/feeds install -a
```

**3. Build**, in the `openwrt` folder:

```sh
cat > .config <<'EOF'
CONFIG_TARGET_ath79=y
CONFIG_TARGET_ath79_nand=y
CONFIG_TARGET_ath79_nand_DEVICE_glinet_gl-e750=y
CONFIG_PACKAGE_e750-mcu=y
CONFIG_PACKAGE_luci-app-e750-mcu=y
EOF
make defconfig
grep e750 .config     # must list the device and both packages

make tools/install toolchain/install -j8
make package/luci-app-e750-mcu/compile -j8

ls bin/packages/mips_24kc/e750/     # will list you the final .apk files
```




**4. Note: if you changed the code** after your first build, only the last `make` is needed. If a `Makefile` changed,
run 
   `./scripts/feeds update e750
   ./scripts/feeds install -a` before running `make package/luci-app-e750-mcu/compile -j8`





## Notes

- The MCU shares `/dev/ttyS0` with the serial console. The package comments
  out `::askconsole:` in `/etc/inittab`; uncomment it to get a login shell on
  the UART back (the display will then stop updating).
- Settings: LuCI **Services → Mudi Screen**, or `/etc/config/e750-mcu`. Battery status: `e750-mcu status`.
- LTE signal and operator appear about 10 seconds after the connection is up. The
  modem is not queried before, as that can make the connection fail.
- The side switch can turn selected Wi-Fi networks or a VPN on and off.
- The MCU has no command for brightness or screen timeout. "Keep the screen on"
  works around the timeout by sending a message again before it expires.
- Protocol: https://github.com/gl-inet/GL-E750-MCU-instruction (the MCU drops
  messages that are too long, and newer MCU firmware does not use `mcc`/`mnc`).

