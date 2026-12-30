# e750-mcu feed

OpenWrt package feed with `e750-mcu`, a daemon for the OLED/battery MCU of the
GL.iNet GL-E750 (Mudi V1/V2). Tested on Mudi V2 (MCU firmware 2.0.8) with
OpenWrt 25.12.6.

> [!NOTE]
> This package was created with Claude Opus 5.5 model. It was tested on my real hardware (GL-E750 V2 with EM060K) and works as expected. I would highly appreciate if you could test it on your hardware and report any issues or suggestions for improvement. Thank you!

## Install on the router

```sh
wget -O /etc/apk/keys/e750-feed.pem https://RobusTetus.github.io/e750-mcu/e750-feed.pem
echo 'https://RobusTetus.github.io/e750-mcu/packages.adb' >> /etc/apk/repositories.d/customfeeds.list
apk update
apk add e750-mcu
reboot   # disables the login console on ttyS0, which the MCU shares
```

## Install on the router via LuCI

1. Open **System → Administration → Repo Public Keys**, paste the URL of the
   feed's public key and click **Add key**:

   ```
   https://raw.githubusercontent.com/RobusTetus/e750-mcu/refs/heads/main/public-key.pem
   ```

   ![Adding the public key of the feed](docs/imgs/adding_pubkey.png)

2. Open **System → Software** and click **Configure apk**.

   ![Configure apk button](docs/imgs/configure_apk.png)

3. Add the feed on a new line in `customfeeds.list` and click **Save**:

   ```
   https://RobusTetus.github.io/e750-mcu/packages.adb
   ```

   ![Feed added to customfeeds.list](docs/imgs/luci_customfeeds.png)

4. Click **Update lists…**, then find `e750-mcu` and install it.
5. Reboot the router in **System → Reboot**. This disables the login console on
   ttyS0, which the MCU shares.

## Upgrading to latest OpenWRT on LuCI

Attended Sysupgrade builds the new image on the OpenWrt server, which does not
have `e750-mcu`. Leave the package out of the image and install it again after
the upgrade. The display does not update in the meantime.

1. The upgrade does not keep the feed's `public-key.pem`. After the upgrade, add
   it again as in step 1 of
   [Install on the router via LuCI](#install-on-the-router-via-luci), before you
   install the package.
2. Open **System → Attended Sysupgrade → Configuration**, tick **Advanced Mode**
   and click **Save & Apply**.

   ![Advanced Mode in the Attended Sysupgrade configuration](docs/imgs/advanced_mode.png)

3. In the **Overview** tab, search for an upgrade and remove `e750-mcu` from
   **Packages**. Leave the other packages as they are.

   ![Removing e750-mcu from the package list](docs/imgs/advanced_mode-untick.png)

4. Request the image and install it with the option to keep settings ticked.
5. After the upgrade, open **System → Software**, click **Update lists…** and
   install `e750-mcu` again. The feed and the package settings are kept.

## Configuration

Settings are stored in `/etc/config/e750-mcu`. Change them with `uci set`, then
save them and restart the service:

```sh
uci set e750-mcu.global.modem_iface='wwan'
uci set e750-mcu.global.hide_psk='1'
uci commit e750-mcu
/etc/init.d/e750-mcu restart
```

| Option | Default | Description |
|---|---|---|
| `enabled` | `1` | `0` = do not start the daemon |
| `interval` | `5` | seconds between updates of the display |
| `hide_psk` | `0` | `1` = do not show Wi-Fi passwords on the display |
| `display_mask` | `1f` | bitmask of the 5 display pages (`1f` = all) |
| `custom_en` | `0` | `1` = show the custom page with the text from `content` |
| `content` | empty | text of the custom page (max 64 characters, ASCII only) |
| `modem_device` | `/dev/cdc-wdm0` | QMI device of the modem |
| `modem_iface` | `wan` | name of the LTE interface |
| `debug` | `0` | `1` = log communication with the MCU (see `logread -e e750-mcu`); the log then contains your Wi-Fi passwords |

> [!IMPORTANT]
> Standby (power button) turns off Wi-Fi and the interface set in `modem_iface`.
> If `wan` is your Ethernet connection, set `modem_iface` to the name of your LTE
> interface, or to an unused name such as `wwan` if you do not use LTE.

## Notes

- The MCU shares `/dev/ttyS0` with the serial console. The package comments
  out `::askconsole:` in `/etc/inittab`; uncomment it to get a login shell on
  the UART back (the display will then stop updating).
- Settings: `/etc/config/e750-mcu`. Battery status: `e750-mcu status`.
- Protocol: https://github.com/gl-inet/GL-E750-MCU-instruction (the MCU drops
  messages that are too long, and newer MCU firmware does not use `mcc`/`mnc`).
