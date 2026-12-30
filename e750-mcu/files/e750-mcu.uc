#!/usr/bin/ucode -S
// SPDX-License-Identifier: GPL-2.0-only
//
// e750-mcu - feed the GL.iNet GL-E750 (Mudi) OLED/battery MCU from OpenWrt
//
// The MCU sits on /dev/ttyS0 (shared with the serial console) at 115200 baud
// and accepts flat JSON objects whose values are all strings. When the
// message contains "mcu_status": "1" it answers "{OK},<pct>,<temp>,<chg>,<cycles>".
// It also sends unsolicited events: {"shut_down": "1"} (long press of the
// power button), Power_Saving_on / Power_Saving_off (standby toggle).
//
// Protocol reference: https://github.com/gl-inet/GL-E750-MCU-instruction

'use strict';

import * as fs from 'fs';

const TTY = '/dev/ttyS0';
const STATUS_FILE = '/var/run/e750-mcu.json';
const FORCE_RESEND = 30;	// seconds; also refreshes battery status
const MODEM_REFRESH = 30;	// seconds between uqmi queries
const MODEM_SETTLE = 10;	// seconds the LTE interface must be up before uqmi is used
const DISPLAY_RESEND = 120;	// seconds after start during which display settings are repeated
const KEEP_ON_RESEND = 15;	// seconds; the MCU shows a "msg" for 20 s
const MODEM_PROTOS = [ 'qmi', 'mbim', 'modemmanager', '3g', 'ncm', 'wwan' ];
const MODEM_MODES = { gsm: '2G', umts: '3G', wcdma: '3G', hspa: '3G', tdscdma: '3G', cdma: '3G', lte: '4G', nr5g: '4G+' };

let ubus = null;
let cfg = {};
let debug = false;
let standby = false;
let modem_cache = null;
let modem_ts = 0;
let battery = null;

function log(msg) {
	system([ 'logger', '-t', 'e750-mcu', msg ]);
}

function dbg(msg) {
	if (debug)
		log(msg);
}

// Seconds since boot. Unlike time() it does not jump when NTP sets the clock.
function uptime() {
	return clock(true)[0];
}

function load_config() {
	let s = {};

	try {
		let uci = require('uci');
		s = uci.cursor().get_all('e750-mcu', 'global') ?? {};
	}
	catch (e) {
		s = {};
	}

	cfg = {
		interval: int(s.interval ?? 5) || 5,
		wifi: s,	// holds the per-AP wifi_<section> options
		wifi_rotate: int(s.wifi_rotate ?? 10) || 10,
		hide_psk: s.hide_psk ?? '0',
		work_mode: s.work_mode ?? 'Router',
		carrier_name: s.carrier_name ?? '',
		clock_12h: s.clock_12h ?? '0',
		keep_on: s.keep_on ?? '0',
		keep_text: s.keep_text ?? '%time%  %battery%',
		display_mask: s.display_mask ?? '1f',
		custom_en: s.custom_en ?? '0',
		content: s.content ?? '',
		modem_device: s.modem_device ?? '/dev/cdc-wdm0',
		modem_iface: s.modem_iface ?? 'wan'
	};

	debug = (s.debug == '1');
}

function ubus_call(obj, method, args) {
	if (!ubus)
		return null;

	return ubus.call(obj, method, args ?? {});
}

// The MCU firmware parses JSON naively: no escapes, no nested braces.
function clean(v, maxlen) {
	v = (v == null) ? '' : ('' + v);
	// only printable ASCII: the OLED font has nothing else
	v = replace(v, /[^ -~]/g, '');
	v = replace(v, /[{}"\\]/g, '');

	if (maxlen && length(v) > maxlen)
		v = substr(v, 0, maxlen);

	return length(v) ? v : ' ';
}

const LIMITS = { ssid: 32, ssid_5g: 32, key: 64, key_5g: 64, carrier: 16, content: 64, msg: 64, vpn_server: 128 };

function encode(obj) {
	let parts = [];

	for (let k, v in obj)
		push(parts, sprintf('"%s": "%s"', k, clean(v, LIMITS[k])));

	return '{ ' + join(', ', parts) + ' }';
}

// Fill in %time%, %battery% etc. in user supplied text.
function expand(text, m) {
	let vars = {
		time: m.clock,
		battery: battery ? battery.battery + '%' : '?',
		temp: battery ? battery.temperature + 'C' : '?',
		clients: m.clients,
		ip: m.lan_ip,
		ssid: m.ssid ?? m.ssid_5g,
		carrier: m.carrier,
		wan: m.method_nw,
		vpn: m.vpn_status
	};

	return replace(text, /%(time|battery|temp|clients|ip|ssid|carrier|wan|vpn)%/g,
		(match, name) => vars[name] ?? '-');
}

// how: 'full', 'partial' (first 3 characters) or 'hidden'
function mask_key(key, how) {
	if (!length(key) || how == 'full')
		return key ?? '';

	return (how == 'partial') ? substr(key, 0, 3) + '*****' : '********';
}

// The MCU has one page per band. If several APs of a band are to be shown,
// they take turns on that page.
function wifi_info(msg) {
	let st = ubus_call('network.wireless', 'status') ?? {};
	let aps = { '': [], '_5g': [] };

	for (let name, radio in st) {
		let rc = radio.config ?? {};
		let band = rc.band ?? ((rc.hwmode == '11a') ? '5g' : '2g');

		if (!radio.up || radio.disabled)
			continue;

		for (let iface in (radio.interfaces ?? [])) {
			let c = iface.config ?? {};
			let how = cfg.wifi['wifi_' + iface.section] ??
				(('guest' in (c.network ?? [])) ? 'off' : (cfg.hide_psk == '1') ? 'hidden' : 'full');

			if (c.mode != 'ap' || c.disabled || how == 'off')
				continue;

			push(aps[(band == '2g') ? '' : '_5g'], {
				ssid: c.ssid,
				key: (c.encryption && c.encryption != 'none') ? mask_key(c.key, how) : ''
			});
		}
	}

	for (let sfx, list in aps) {
		msg['up' + sfx] = length(list) ? '1' : '0';

		if (!length(list))
			continue;

		let ap = list[int(time() / cfg.wifi_rotate) % length(list)];

		msg['ssid' + sfx] = ap.ssid;
		msg['key' + sfx] = ap.key;
	}
}

function has_default_route(i) {
	for (let r in (i.route ?? []))
		if (r.mask == 0 && (r.target == '0.0.0.0' || r.target == '::'))
			return true;

	return false;
}

function find_iface(ifaces, name) {
	for (let i in ifaces)
		if (i.interface == name)
			return i;

	return null;
}

function net_info(msg, ifaces) {
	let lan = find_iface(ifaces, 'lan');

	msg.work_mode = cfg.work_mode;
	msg.lan_ip = lan?.['ipv4-address']?.[0]?.address ?? '';
	msg.method_nw = '';

	for (let i in ifaces) {
		if (!i.up || i.proto == 'wireguard' || !has_default_route(i))
			continue;

		let dev = i.l3_device ?? i.device ?? '';

		if (i.proto in MODEM_PROTOS || match(dev, /^wwan/))
			msg.method_nw = 'modem';
		else if (match(dev, /-sta[0-9]*$/) || match(dev, /^wlan/))
			msg.method_nw = 'repeater';
		else if (match(dev, /^usb/))
			msg.method_nw = 'tethering';
		else
			msg.method_nw = 'cable';

		break;
	}

	msg.vpn_status = 'off';

	for (let i in ifaces) {
		if (i.proto != 'wireguard')
			continue;

		msg.vpn_type = 'wireguard';
		msg.vpn_server = i.interface;
		msg.vpn_status = i.up ? 'connected' : 'off';
		break;
	}

	return lan?.l3_device ?? 'br-lan';
}

function count_clients(landev) {
	let f = fs.open('/proc/net/arp', 'r');
	let n = 0, line;

	if (!f)
		return 0;

	f.read('line');	// header

	while ((line = f.read('line'))) {
		let p = split(trim(line), /[ \t]+/);

		// flags 0x2 = complete entry
		if (p[2] == '0x2' && p[5] == landev)
			n++;
	}

	f.close();

	return n;
}

// Without -t, uqmi waits forever for a lost reply and blocks the daemon.
function uqmi(arg) {
	let p = fs.popen(sprintf("uqmi -s -t 2000 -d '%s' %s 2>/dev/null", cfg.modem_device, arg), 'r');

	if (!p)
		return null;

	let out = p.read('all');
	p.close();

	try {
		return json(out);
	}
	catch (e) {
		return null;
	}
}

function signal_bars(sig) {
	let v = sig?.rsrp, th = [ -115, -105, -95, -85 ];

	if (v == null) {
		v = sig?.rssi;
		th = [ -105, -95, -85, -75 ];
	}

	if (v == null)
		return '0';

	let b = 0;

	for (let t in th)
		if (v >= t)
			b++;

	return '' + b;
}

// GSM 03.38 default alphabet, only the ASCII-compatible part is kept
function gsm7_char(v) {
	switch (v) {
	case 0x00: return '@';
	case 0x02: return '$';
	case 0x11: return '_';
	case 0x0d: return '\r';
	}

	if ((v >= 0x20 && v <= 0x5a && v != 0x24 && v != 0x40) || (v >= 0x61 && v <= 0x7a))
		return chr(v);

	return '?';
}

// uqmi passes the network name through undecoded; operators often send
// it as packed 7-bit GSM (e.g. T-Mobile CZ).
function gsm7_unpack(s) {
	let out = '', carry = 0, bits = 0;

	for (let i = 0; i < length(s); i++) {
		let b = ord(s, i);

		out += gsm7_char(((b << bits) | carry) & 0x7f);
		carry = b >> (7 - bits);

		if (++bits == 7) {
			out += gsm7_char(carry & 0x7f);
			carry = 0;
			bits = 0;
		}
	}

	return replace(out, /[\r@]+$/, '');
}

function carrier_name(srv) {
	let name = srv?.plmn_description ?? '';

	if (match(name, /[^ -~]/)) {
		let dec = gsm7_unpack(name);
		name = (length(dec) && index(dec, '?') < 0) ? dec : '';
	}

	if (!length(trim(name)) && srv?.plmn_mcc != null)
		name = sprintf('%d %02d', srv.plmn_mcc, srv.plmn_mnc);

	return name;
}

// The configured LTE interface or, if that is not a modem, the first one that is.
function find_modem(ifaces) {
	let i = find_iface(ifaces, cfg.modem_iface);

	if (i && i.proto in MODEM_PROTOS)
		return i;

	return filter(ifaces, (i) => i.proto in MODEM_PROTOS)[0];
}

function modem_info(msg, ifaces) {
	let wan = find_modem(ifaces);

	if (!wan)
		return;

	msg.modem_up = wan.up ? '1' : '0';

	// All uqmi processes share one stream of replies, so a query made while
	// netifd is connecting can take its replies and make the connection fail
	// for good. Leave the modem alone until the interface is up.
	if (wan.proto != 'qmi' || !wan.up || wan.uptime < MODEM_SETTLE || !fs.access(cfg.modem_device)) {
		modem_cache = null;
		return;
	}

	let now = uptime();

	if (!modem_cache || now - modem_ts >= MODEM_REFRESH) {
		modem_cache = {
			sig: uqmi('--get-signal-info'),
			srv: uqmi('--get-serving-system')
		};
		modem_ts = now;
	}

	let sig = modem_cache.sig, srv = modem_cache.srv;

	if (srv?.registration && srv.registration != 'registered')
		msg.SIM = 'NO_REG';

	msg.carrier = length(cfg.carrier_name) ? cfg.carrier_name : carrier_name(srv);
	msg.modem_mode = MODEM_MODES[sig?.type] ?? '';
	msg.signal = signal_bars(sig);
}

// Key order follows GL's daemon. The MCU has a small receive buffer, so
// only send what is needed and leave out defaults.
const MSG_ORDER = [
	'ssid_5g', 'up_5g', 'key_5g', 'ssid', 'up', 'key',
	'SIM', 'carrier', 'signal', 'modem_mode', 'modem_up',
	'work_mode', 'lan_ip', 'vpn_type', 'vpn_server', 'vpn_status',
	'clients', 'clock', 'method_nw', 'disk', 'mcu_status'
];

function build_message() {
	let m = {};
	let ifaces = ubus_call('network.interface', 'dump')?.interface ?? [];

	wifi_info(m);
	modem_info(m, ifaces);

	let landev = net_info(m, ifaces);
	let t = localtime();

	m.clients = '' + count_clients(landev);
	m.clock = (t.year < 2025) ? 'unsync' :
		(cfg.clock_12h == '1') ? sprintf('%d:%02d', (t.hour % 12) || 12, t.min) :
		sprintf('%02d:%02d', t.hour, t.min);
	// the microSD slot is a USB card reader (05e3:0752): the card shows up as sdX
	m.disk = length(filter(fs.lsdir('/sys/block') ?? [], (n) => match(n, /^(sd|mmcblk)/))) ? '1' : '0';
	m.mcu_status = '1';

	if (m.disk == '0') delete m.disk;
	if (m.method_nw == '') delete m.method_nw;

	let msg = {};

	for (let k in MSG_ORDER)
		if (m[k] != null)
			msg[k] = m[k];

	return msg;
}

// display settings go in a separate, short message (GL sends them the same way)
function build_display_config(m) {
	let msg = {
		display_mask: cfg.display_mask,
		custom_en: cfg.custom_en
	};

	if (cfg.custom_en == '1')
		msg.content = expand(cfg.content, m);

	return msg;
}

function handle_rx(data) {
	dbg('received: ' + data);

	if (index(data, 'shut_down') >= 0) {
		// The MCU cuts power by itself shortly after; GL's daemon only unmounts.
		log('power button: shutdown requested by MCU');
		system('sync; /etc/init.d/umount stop');
		return;
	}

	// several events may arrive in one read: the last one wins
	let ps_on = rindex(data, 'Power_Saving_on');
	let ps_off = rindex(data, 'Power_Saving_off');

	if (ps_on >= 0 || ps_off >= 0) {
		let want = (ps_on > ps_off);
		let ifaces = ubus_call('network.interface', 'dump')?.interface ?? [];
		let iface = find_modem(ifaces)?.interface ?? cfg.modem_iface;

		if (want && !standby) {
			log('standby on: disabling Wi-Fi and ' + iface);
			system([ 'wifi', 'down' ]);
			system([ 'ifdown', iface ]);
		}
		else if (!want && standby) {
			log('standby off: enabling Wi-Fi and ' + iface);
			system([ 'wifi', 'up' ]);
			system([ 'ifup', iface ]);
		}

		standby = want;
	}

	let m = match(data, /\{OK\},([0-9]+),(-?[0-9.]+),([0-9]+),([0-9]+)/);

	if (m) {
		battery = {
			battery: int(m[1]),
			temperature: +m[2],
			charging: (m[3] != '0'),
			cycles: int(m[4]),
			updated: time()
		};
		fs.writefile(STATUS_FILE, sprintf('%J\n', battery));
	}
}

function tty_setup() {
	// raw mode; reads return after 0.3 s of silence (VMIN=0, VTIME=3)
	return system(sprintf("stty -F '%s' 115200 raw -echo min 0 time 3", TTY)) == 0;
}

// Read what the MCU sent, waiting at most VTIME (0.3 s). A fresh stdio handle
// is used each time: older ucode versions leave the EOF flag set after a
// timed-out read, after which a persistent handle never returns data again.
function tty_read() {
	let f = fs.open(TTY, 'r');

	if (!f)
		return null;

	let d = f.read(256);
	f.close();

	return d;
}

function tty_send(str) {
	let w = fs.open(TTY, 'a');

	if (!w)
		return false;

	w.write(str + '\n');
	w.close();

	return true;
}

// The MCU handles one line at a time, so leave a gap after each.
function tty_send_paced(str) {
	dbg('sending: ' + str);
	tty_send(str);
	sleep(1000);
}

function run_daemon() {
	load_config();

	if (!tty_setup())
		log('warning: stty failed, MCU replies may not be read');

	// kept open for the daemon's lifetime so the port (and its receive
	// buffer) stays active between the short-lived reads in tty_read()
	let keep_open = fs.open(TTY, 'r');

	if (!keep_open) {
		log('cannot open ' + TTY);
		exit(1);
	}

	try {
		ubus = require('ubus').connect();
	}
	catch (e) {
		ubus = null;
	}

	if (!ubus)
		log('warning: no ubus connection');

	signal('TERM', () => exit(0));
	signal('INT', () => exit(0));

	// Drop anything the MCU sent while nobody was listening (replies and
	// old button events), so stale events are not acted upon.
	let stale = '', chunk;

	while ((chunk = tty_read()))
		stale += chunk;

	if (length(stale))
		dbg('discarded stale input: ' + stale);

	log('started');

	let started = uptime();
	let last_msg = '', last_sent = 0, last_tick = 0;
	let last_display = '', last_keep = 0;
	let m = {};

	while (true) {
		let data = tty_read(), chunk;

		if (data) {
			while ((chunk = tty_read()))
				data += chunk;

			handle_rx(data);
		}

		let now = uptime();

		if (now - last_tick >= cfg.interval) {
			last_tick = now;

			m = build_message();

			let msg = encode(m);
			let display = encode(build_display_config(m));

			let refresh = (now - last_sent >= FORCE_RESEND);

			// repeated at first, as the MCU may miss it while booting
			if (display != last_display || (refresh && now - started < DISPLAY_RESEND)) {
				tty_send_paced(display);
				last_display = display;
			}

			if (msg != last_msg || refresh) {
				tty_send_paced(msg);
				last_msg = msg;
				last_sent = now;
			}
		}

		// not tied to the update interval, which may be longer than 20 s
		if (cfg.keep_on == '1' && !standby && now - last_keep >= KEEP_ON_RESEND) {
			tty_send_paced(encode({ msg: expand(cfg.keep_text, m) }));
			last_keep = now;
		}

		sleep(200);
	}
}

function usage() {
	print('Usage: e750-mcu                 run the daemon\n',
	      '       e750-mcu msg <text>      show <text> on the display for 20 s\n',
	      '       e750-mcu send <json>     send a raw JSON object to the MCU\n',
	      '       e750-mcu status          print last battery status\n',
	      '       e750-mcu dump            print the message the daemon would send\n');
}

switch (ARGV[0]) {
case null:
	run_daemon();
	break;

case 'msg':
	exit(tty_send(encode({ msg: join(' ', slice(ARGV, 1)) })) ? 0 : 1);

case 'send':
	exit(tty_send(ARGV[1]) ? 0 : 1);

case 'status':
	print(fs.readfile(STATUS_FILE) ?? '{}\n');
	break;

case 'dump':
	load_config();
	try { ubus = require('ubus').connect(); } catch (e) { ubus = null; }
	try { battery = json(fs.readfile(STATUS_FILE)); } catch (e) { battery = null; }
	let m = build_message(), s = encode(m);
	print(s, '\n', 'length: ', length(s), '\n', encode(build_display_config(m)), '\n');
	break;

default:
	usage();
	exit(1);
}
