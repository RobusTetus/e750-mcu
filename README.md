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

The repository list can also be edited in LuCI under
**System → Software → Configure apk.**

## Notes

- The MCU shares `/dev/ttyS0` with the serial console. The package comments
  out `::askconsole:` in `/etc/inittab`; uncomment it to get a login shell on
  the UART back (the display will then stop updating).
- Settings: `/etc/config/e750-mcu`. Battery status: `e750-mcu status`.
- Protocol: https://github.com/gl-inet/GL-E750-MCU-instruction (the MCU drops
  messages that are too long, and newer MCU firmware does not use `mcc`/`mnc`).
