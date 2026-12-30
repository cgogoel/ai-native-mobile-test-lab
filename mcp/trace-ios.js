// Watches an iPhone app's risky calls while it runs, like trace.js does on Android. It only looks: every call goes on
// unchanged, and nothing is stopped. Works for apps signed for development, which Frida can join without a jailbreak.
// Each line says what kind of call it was, what's weak about it, which of the app's functions made it, and whether one of
// the lab's markers was in it. Values, keys and texts are never written.
'use strict';
const seen = {}, count = {}, MARK = 'LABTEST';
const out = o => console.log('LABTRACE ' + JSON.stringify(o));
const text = x => { try { return x === null || x === undefined || (x.isNull && x.isNull()) ? '' : String(x); } catch (e) { return ''; } };

// "-[PayView go:]" and Swift's "$s4Shop7PayViewC2goyyF" both become "PayView.go"
function named(s) {
  const o = /^[-+]\[(\S+?)(?:\(\w*\))? ([^:\]]+)/.exec(s);
  if (o) return o[1].split('.').pop() + '.' + o[2];
  if (!/^_?\$[sS]/.test(s)) return /^[A-Za-z_]\w*$/.test(s) ? s : '';
  const parts = [];
  let i = s.search(/\d/);
  while (i >= 0 && i < s.length && parts.length < 4) {
    const m = /^(\d+)/.exec(s.slice(i));
    if (!m) { if (/[A-Za-z_]/.test(s[i]) && /^[A-Za-z_]{1,3}\d/.test(s.slice(i))) { i += s.slice(i).search(/\d/); continue; } break; }
    const from = i + m[1].length, n = parseInt(m[1], 10);
    parts.push(s.slice(from, from + n)); i = from + n;
  }
  return parts.length > 1 ? parts.slice(1).join('.') : parts.join('.');   // without the module's name
}

function main() {
  const NS = ObjC.classes, own = {};
  const inApp = a => {
    const m = Process.findModuleByAddress(a);
    if (!m) return null;
    if (own[m.path] === undefined) own[m.path] = /\.app\//.test(m.path) && !/frida|gadget/i.test(m.path);
    return own[m.path] ? m : null;
  };
  function callers(ctx) {
    const list = [];
    try {
      const all = Thread.backtrace(ctx, Backtracer.ACCURATE);
      for (let i = 0; i < all.length && list.length < 10; i++) {
        const m = inApp(all[i]);
        if (!m) continue;
        list.push(named(text(DebugSymbol.fromAddress(all[i]).name)) || m.name + '.at_0x' + all[i].sub(m.base).toString(16));
      }
    } catch (e) { }
    return list;
  }
  function note(ctx, kind, flags, texts, extra) {
    const marker = (texts || []).some(t => text(t).indexOf(MARK) >= 0);
    count[kind] = (count[kind] || 0) + 1;
    if (count[kind] > 2000 && !marker) return;
    const at = (extra && extra.at) || callers(ctx);
    if (!at.length) return;                    // iOS's own doing
    const id = [kind, flags.join(','), at[0], marker, (extra || {}).name || ''].join('|');
    if (seen[id]) return;
    seen[id] = true;
    out(Object.assign({ kind: kind, flags: flags, at: at, marker: marker }, extra || {}));
  }
  const find = n => { try { return Module.findGlobalExportByName(n); } catch (e) { return null; } };
  function c(name, look) {                     // a C function
    const a = find(name);
    if (!a) return;                            // not loaded, so not used
    try { Interceptor.attach(a, { onEnter(args) { try { look.call(this, args, this.context); } catch (e) { } } }); } catch (e) { out({ missing: name }); }
  }
  const o = p => p.isNull() ? null : new ObjC.Object(p);
  const hooked = {};
  function m(cls, sel, look) {                 // a method. args[2] is its first argument
    try {
      const f = NS[cls] && NS[cls][sel];
      if (!f || hooked[f.implementation]) return;
      hooked[f.implementation] = true;
      Interceptor.attach(f.implementation, { onEnter(args) { try { look.call(this, args, this.context, args[0]); } catch (e) { } } });
    } catch (e) { out({ missing: cls + ' ' + sel }); }
  }

  // ---- cryptography
  const ivs = {}, ALG = { 0: 'AES', 1: 'DES', 2: '3DES', 3: 'CAST', 4: 'RC4', 5: 'RC2', 6: 'BLOWFISH' };
  function crypt(ctx, op, alg, options, key, size, iv, mode) {
    const f = [], ecb = mode === undefined ? (options & 2) !== 0 : mode === 1, n = ALG[alg] || 'cipher ' + alg;
    if (alg !== 0) f.push('weak');
    if (ecb && alg !== 4) f.push('ecb');
    f.push('no_integrity');                    // CommonCrypto's ordinary modes have none
    if (!ecb && (options & 1)) f.push('cbc_padding');
    if (size * 8 < 128) f.push('short_key');
    const k = key.isNull() ? [] : Array.from(new Uint8Array(key.readByteArray(Math.min(size, 64))));
    if (k.length >= 8 && k.every(x => x >= 32 && x < 127)) f.push('text_key');
    if (!ecb && op === 0 && alg !== 4) {
      const v = iv.isNull() ? [] : Array.from(new Uint8Array(iv.readByteArray(alg === 0 ? 16 : 8)));
      if (v.every(x => x === 0)) f.push('zero_iv');   // none given means zeros
      const id = v.join(','); if (ivs[id]) f.push('repeat_iv'); ivs[id] = true;
    }
    note(ctx, 'cipher', f, [], { algorithm: n + (ecb ? '/ECB' : alg === 4 ? '' : '/CBC') });
  }
  c('CCCrypt', function (a, x) { crypt(x, a[0].toInt32(), a[1].toInt32(), a[2].toInt32(), a[3], a[4].toInt32(), a[5]); });
  c('CCCryptorCreate', function (a, x) { crypt(x, a[0].toInt32(), a[1].toInt32(), a[2].toInt32(), a[3], a[4].toInt32(), a[5]); });
  ['CC_MD5', 'CC_MD5_Init', 'CC_SHA1', 'CC_SHA1_Init', 'CC_MD4', 'CC_MD2'].forEach(n => c(n, (a, x) => note(x, 'hash', ['weak'], [], { algorithm: n.split('_')[1] })));
  c('CCHmac', (a, x) => { const g = a[0].toInt32(); note(x, 'mac', g < 2 ? ['weak'] : [], [], { algorithm: g === 0 ? 'SHA1' : g === 1 ? 'MD5' : 'SHA2' }); });
  c('CCKeyDerivationPBKDF', (a, x) => { const f = [], n = a[6].toUInt32(), salt = a[4].toInt32(); if (a[2].toInt32() === 0) f.push('no_password'); if (salt === 0) f.push('no_salt'); if (salt < 16) f.push('short_salt'); if (n < 210000) f.push('few'); if (n < 10000) f.push('very_few'); if (a[8].toInt32() < 16) f.push('short_key'); note(x, 'pbe', f, []); });
  ['rand', 'random', 'srand', 'drand48'].forEach(n => c(n, function (a, x) { if (inApp(this.returnAddress)) note(x, 'random', ['weak'], []); }));

  // ---- what's kept on the phone
  const ANY = /^(dk|dku|kSecAttrAccessibleAlways)/;
  const keychain = (a, x, i) => {
    const d = o(a[i]); if (!d) return;
    const how = text(d.objectForKey_('pdmn')), guard = d.objectForKey_('accc') !== null, f = [];
    if (ANY.test(how)) f.push('always');
    if (how && !/u$/.test(how)) f.push('leaves_phone');   // goes into a backup and on to another phone
    if (guard) f.push('guarded');
    note(x, 'keychain', f, [], guard ? null : { name: how || 'the default' });
    if (guard) keyedAt = Date.now();
  };
  let keyedAt = 0;
  c('SecItemAdd', (a, x) => keychain(a, x, 0));
  c('SecItemUpdate', (a, x) => keychain(a, x, 1));
  ['- setObject:forKey:', '- setValue:forKey:'].forEach(s => m('NSUserDefaults', s, (a, x) => note(x, 'prefs', [], [o(a[2]), o(a[3])])));
  m('NSData', '- writeToFile:options:error:', (a, x) => { const w = a[3].toInt32() & 0xf0000000, p = text(o(a[2])); note(x, 'file', ['write'].concat(w === 0x10000000 ? ['no_protection'] : []), [p]); });
  ['sqlite3_exec', 'sqlite3_prepare_v2', 'sqlite3_prepare_v3'].forEach(n => c(n, (a, x) => note(x, 'sql', [], [a[1].readUtf8String()])));
  ['- setString:', '- setStrings:', '- setItems:', '- setURL:'].forEach(s => m('UIPasteboard', s, (a, x) => note(x, 'clipboard', ['not_sensitive'], [o(a[2])])));
  m('UIPasteboard', '- setItems:options:', (a, x) => { const p = o(a[3]), k = p ? text(p.allKeys()) : ''; note(x, 'clipboard', /LocalOnly|ExpirationDate/i.test(k) ? [] : ['not_sensitive'], [o(a[2])]); });
  c('NSLog', function (a, x) { const t = text(o(a[0])); if (t.indexOf(MARK) >= 0) note(x, 'log', [], [t]); });

  // ---- signing in with a finger or face. On its own it only gives the app a "yes", which can be faked on the phone.
  // A key or keychain item behind it can't be
  m('LAContext', '- evaluatePolicy:localizedReason:reply:', (a, x) => note(x, 'biometric', ['no_key'].concat(a[2].toInt32() === 2 ? ['credential'] : []), []));
  m('LAContext', '- evaluateAccessControl:operation:localizedReason:reply:', (a, x) => note(x, 'biometric', ['key'], []));
  c('SecAccessControlCreateWithFlags', (a, x) => { const f = a[2].toInt32(); if (f & 0xb) note(x, 'biometric', [f & 2 ? 'new_prints' : f & 1 ? 'credential' : 'key'], []); });   // any finger, now or later

  // ---- web pages, and which of them can see the app's functions
  const pages = {};
  const origin = u => { const h = /^([a-z][\w+.-]*):(?:\/\/([^\/?#]*))?/i.exec(u); return h ? h[1].toLowerCase() + '://' + text(h[2]).replace(/^.*@/, '').toLowerCase() : ''; };
  function pageIn(ctx, view, url) {
    const u = text(url), p = pages[text(view.configuration().userContentController().handle)];
    if (!p || !p.names.length || !/^(https?|file|data):/i.test(u)) return;
    const f = [];
    if (/^http:/i.test(u)) f.push('plain_http');
    if (/^file:/i.test(u)) f.push('local');
    if (u.indexOf('/testlab/') >= 0) f.push('lab_page');
    note(ctx, 'bridge_page', f, [u], { name: origin(u), functions: p.names.slice(0, 20), at: p.at });
  }
  const handler = (a, x, self) => { const id = text(self), n = text(o(a[3])).slice(0, 60), p = pages[id] = pages[id] || { names: [], at: callers(x) }; if (p.names.indexOf(n) < 0) p.names.push(n); note(x, 'web', ['bridge'], [], { name: n }); };
  m('WKUserContentController', '- addScriptMessageHandler:name:', handler);
  m('WKUserContentController', '- removeScriptMessageHandlerForName:', (a, x, self) => { const p = pages[text(self)]; if (p) p.names = p.names.filter(n => n !== text(o(a[2])).slice(0, 60)); });
  m('WKWebView', '- loadRequest:', (a, x) => { const u = text(o(a[2]).URL().absoluteString()); note(x, 'page', [], [u]); pageIn(x, o(a[0]), u); });
  m('WKWebView', '- loadHTMLString:baseURL:', (a, x) => note(x, 'page', [], [o(a[2])]));
  m('WKWebView', '- evaluateJavaScript:completionHandler:', (a, x) => note(x, 'page', [], [o(a[2])]));
  m('WKWebView', '- setInspectable:', (a, x) => { if (a[2].toInt32() & 1) note(x, 'web', ['debug'], []); });
  // The class that hears about new pages is the app's own, so it's watched once it's known
  m('WKWebView', '- setNavigationDelegate:', a => { const d = o(a[2]); if (d) m(d.$className, '- webView:didCommitNavigation:', (b, x) => { const v = o(b[2]), u = v.URL(); if (u) pageIn(x, v, u.absoluteString()); }); });

  // ---- links to other apps
  m('UIApplication', '- openURL:options:completionHandler:', (a, x) => { const u = text(o(a[2]).absoluteString()); note(x, 'send', /^(https?|tel|mailto|sms|facetime|itms|app-settings):/i.test(u) ? [] : ['implicit'], [u], { action: u.split(':')[0].slice(0, 60) }); });

  // ---- text fields the keyboard learns from, read as the app leaves a screen. Named by the app's own name for them
  const SENSITIVE = /card|cvv|cvc|iban|account ?(no|num)|passw|passcode|pwd|secret|otp|\bpin\b|ssn|seed|mnemonic|security ?code/i;
  m('UIViewController', '- viewWillDisappear:', function (a, x) {
    const self = o(a[0]), cls = self.$className;
    if (!inApp(ObjC.classes[cls] ? ObjC.classes[cls].handle : a[0]) || !self.isViewLoaded()) return;
    const todo = [self.view()], at = [cls.split('.').pop() + '.viewWillDisappear'];
    for (let n = 0; todo.length && n < 500; n++) {
      const v = todo.pop(); if (!v) continue;
      if (v.isKindOfClass_(NS.UITextField) || v.isKindOfClass_(NS.UITextView)) {
        if (v.isSecureTextEntry()) continue;
        const says = [v.accessibilityIdentifier(), v.isKindOfClass_(NS.UITextField) ? v.placeholder() : null].map(text).find(t => SENSITIVE.test(t));
        if (says && v.autocorrectionType() !== 1 && [4, 5, 8, 11].indexOf(v.keyboardType()) < 0) note(x, 'field', ['learned'], [], { name: says.slice(0, 40), at: at });
        continue;
      }
      const s = v.subviews(); for (let i = 0; i < s.count(); i++) todo.push(s.objectAtIndex_(i));
    }
  });
  // ---- code from elsewhere
  c('dlopen', function (a, x) { if (a[0].isNull()) return; const p = a[0].readUtf8String(); if (/\/(Documents|Library|tmp)\//.test(p)) note(x, 'load', ['own_storage'], [p]); });
  out({ ready: true, unguarded: [], pid: Process.id, platform: 'ios' });
}

if (typeof ObjC === 'undefined' || !ObjC.available) out({ error: 'Objective-C is not available in this process' });
else { try { main(); } catch (e) { out({ error: String(e) }); } }
