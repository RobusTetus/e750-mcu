// SPDX-License-Identifier: GPL-2.0-only
'use strict';
'require view';
'require form';
'require fs';
'require poll';
'require uci';
'require ui';

const PAGES = [ _('Main'), _('Wi-Fi 2.4 GHz'), _('Wi-Fi 5 GHz'), _('LAN address'), _('VPN') ];
const VPN_PROTOS = [ 'wireguard', 'amneziawg', 'openvpn', 'openconnect', 'l2tp', 'pptp', 'sstp', 'vpnc' ];
const PLACEHOLDERS = '%time% %battery% %temp% %clients% %ip% %ssid% %carrier% %wan% %vpn%';

const CSS = `
.mudi { display:flex; flex-wrap:wrap; align-items:center; gap:1.2em 2em; margin:1em 0 1.5em; padding:1.3em 1.6em;
	border-radius:16px; color:#e8f6ff; background:linear-gradient(135deg,#0b0f14,#16283a); }
.mudi b { display:block; font-size:2.4em; line-height:1.1; color:#6fd3ff; }
.mudi small { color:#9fb6c6; }
.mudi-bar { width:9em; height:8px; margin-top:.5em; border-radius:4px; background:#2a3b4a; overflow:hidden; }
.mudi-bar i { display:block; height:100%; background:#6fd3ff; transition:width .5s; }
.mudi-bar i.low { background:#ff6b6b; }
.mudi form { display:flex; flex:1 1 16em; gap:.5em; margin:0; }
.mudi input { flex:1; min-width:0; }`;

function readStatus() {
	return L.resolveDefault(fs.read('/var/run/e750-mcu.json'), '{}').then(JSON.parse).catch(() => ({}));
}

function statusView(st) {
	if (st.battery == null)
		return [ E('small', {}, [ _(' ') ]) ]; //TODO add live view of screen status

	return [
		E('b', {}, [ `${st.battery}%` ]),
		E('small', {}, [ `${st.charging ? _('Charging') : _('On battery')} · ${st.temperature} °C · ${st.cycles} ${_('cycles')}` ]),
		E('div', { 'class': 'mudi-bar' }, [
			E('i', { 'class': st.battery <= 20 ? 'low' : '', 'style': `width:${st.battery}%` })
		])
	];
}

// The screen only knows plain ASCII and cannot handle these characters.
function validateText(section_id, value) {
	return /^[ -~]*$/.test(value) && !/[{}"\\]/.test(value) && value.length <= 64
		|| _('Up to 64 plain English characters, without { } " \\');
}

return view.extend({
	load: function() {
		return Promise.all([
			readStatus(),
			L.resolveDefault(uci.load('wireless')),
			uci.load('network')
		]);
	},

	sendMessage: function(input) {
		const text = input.value.trim();
		const valid = validateText(null, text);

		if (!text || valid !== true)
			return ui.addNotification(null, E('p', {}, [ text ? valid : _('Enter a message first') ]), 'warning');

		return fs.exec('/usr/sbin/e750-mcu', [ 'msg', text ]).then((res) => {
			if (res.code)
				throw new Error(_('The screen could not be reached'));
			input.value = '';
		}).catch((e) => ui.addNotification(null, E('p', {}, [ e.message ]), 'danger'));
	},

	renderHeader: function(st) {
		const status = E('div', {}, statusView(st));
		const input = E('input', { 'type': 'text', 'maxlength': 64, 'placeholder': _('Show a message for 20 seconds') });
		const send = ui.createHandlerFn(this, 'sendMessage', input);

		poll.add(() => readStatus().then((s) => status.replaceChildren(...statusView(s))), 5);

		return E('div', { 'class': 'mudi' }, [
			E('style', {}, [ CSS ]),
			status,
			E('form', { 'submit': (ev) => { ev.preventDefault(); send(ev); } }, [
				input,
				E('button', { 'class': 'btn cbi-button-action' }, [ _('Send') ])
			])
		]);
	},

	render: function([ st ]) {
		const aps = uci.sections('wireless', 'wifi-iface').filter((s) => s.mode == 'ap').map((s) => ({
			id: s['.name'],
			guest: L.toArray(s.network).includes('guest'),
			name: `${s.ssid} (${uci.get('wireless', s.device, 'band') || s.device})`
		}));
		const vpns = uci.sections('network', 'interface').filter((s) => VPN_PROTOS.includes(s.proto));
		const m = new form.Map('e750-mcu');
		const s = m.section(form.NamedSection, 'global', 'mcu');
		let o;

		s.tab('screen', _('Screen'));
		s.tab('wifi', _('Wi-Fi'));
		s.tab('switch', _('Side switch'));

		o = s.taboption('screen', form.Flag, 'enabled', _('Update the screen'));
		o.default = '1';

		o = s.taboption('screen', form.MultiValue, 'display_mask', _('Pages'));
		o.size = PAGES.length;
		PAGES.forEach((name, i) => o.value(String(1 << i), name));
		o.cfgvalue = (id) => {
			const mask = parseInt(uci.get('e750-mcu', id, 'display_mask') || '1f', 16);
			return PAGES.map((name, i) => 1 << i).filter((bit) => mask & bit).map(String);
		};
		o.write = (id, bits) => uci.set('e750-mcu', id, 'display_mask',
			L.toArray(bits).reduce((mask, bit) => mask | bit, 0).toString(16).padStart(2, '0'));
		o.remove = (id) => o.write(id, []);

		o = s.taboption('screen', form.Flag, 'custom_en', _('Page with my own text'));

		o = s.taboption('screen', form.Value, 'content', _('My text'), _('Live values: %s').format(PLACEHOLDERS));
		o.depends('custom_en', '1');
		o.retain = true;
		o.validate = validateText;

		o = s.taboption('screen', form.Flag, 'keep_on', _('Keep the screen on'),
			_('Shows the text below all the time, in front of the other pages. Uses more battery and can wear out the OLED.'));

		o = s.taboption('screen', form.Value, 'keep_text', _('Always-on text'), _('Live values: %s').format(PLACEHOLDERS));
		o.default = '%time%  %battery%';
		o.depends('keep_on', '1');
		o.retain = true;
		o.validate = validateText;

		o = s.taboption('screen', form.Flag, 'clock_12h', _('12-hour clock'));

		o = s.taboption('screen', form.ListValue, 'work_mode', _('Router mode label'));
		[ 'Router', 'AP', 'WDS', 'Extender' ].forEach((mode) => o.value(mode));

		o = s.taboption('screen', form.Value, 'carrier_name', _('Mobile operator name'));
		o.placeholder = _('Automatic');
		o.datatype = 'maxlength(16)';

		o = s.taboption('screen', form.Value, 'interval', _('Refresh every (seconds)'));
		o.placeholder = '5';
		o.datatype = 'range(1,60)';

		aps.forEach((ap) => {
			o = s.taboption('wifi', form.ListValue, `wifi_${ap.id}`, '%h'.format(ap.name));
			o.value('full', _('Name and password'));
			o.value('partial', _('Name and part of the password'));
			o.value('hidden', _('Name only'));
			o.value('off', _('Do not show'));
			o.default = ap.guest ? 'off' : uci.get('e750-mcu', 'global', 'hide_psk') == '1' ? 'hidden' : 'full';
		});

		o = s.taboption('wifi', form.Value, 'wifi_rotate', _('Switch network every (seconds)'),
			_('The screen has one page per band. Networks on the same band take turns.'));
		o.placeholder = '10';
		o.datatype = 'range(5,300)';

		o = s.taboption('switch', form.ListValue, 'switch_action', _('The switch controls'));
		o.value('none', _('Nothing'));
		o.value('wifi', _('Wi-Fi'));
		o.value('vpn', _('VPN'));

		o = s.taboption('switch', form.MultiValue, 'switch_wifi', _('Wi-Fi networks'),
			_('The radio itself must be enabled under Network → Wireless.'));
		aps.forEach((ap) => o.value(ap.id, ap.name));
		o.depends('switch_action', 'wifi');
		o.retain = true;

		o = s.taboption('switch', form.ListValue, 'switch_vpn', _('VPN connection'));
		vpns.forEach((v) => o.value(v['.name']));
		if (!vpns.length)
			o.value('', _('No VPN set up'));
		o.optional = !vpns.length;
		o.depends('switch_action', 'vpn');
		o.retain = true;

		o = s.taboption('switch', form.Flag, 'switch_invert', _('Swap on and off'));
		o.depends('switch_action', 'wifi');
		o.depends('switch_action', 'vpn');
		o.retain = true;

		// The header stays outside of the map, which is rebuilt on every save.
		return m.render().then((map) => E('div', {}, [
			E('h2', {}, [ _('Mudi Screen') ]),
			this.renderHeader(st),
			map
		]));
	}
});
