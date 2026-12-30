// Watches an app's risky calls while it runs. Ordinary calls go on unchanged. Ones that could wipe the
// phone, cost money, or change the phone or other apps are noted and then stopped (see "stopped calls").
// Each line says what kind of call it was, what's weak about it, which of the app's classes made it,
// and whether one of the lab's markers was in it. Values, keys and texts are never written.
'use strict';
const seen = {}, calls = {}, MARK = 'LABTEST';
const FRAMEWORK = /^(java\.|javax\.|android\.|androidx\.|com\.android\.|dalvik\.|libcore\.|sun\.|kotlin\.|kotlinx\.|\$Proxy|com\.google\.android\.gms\.org\.conscrypt)/;

function out(o) { console.log('LABTRACE ' + JSON.stringify(o)); }
function text(x) { try { return x === null || x === undefined ? '' : String(x); } catch (e) { return ''; } }

function main() {
  const Thrown = Java.use('java.lang.Throwable');
  function callers() {
    const list = [];
    try {
      const s = Thrown.$new().getStackTrace();
      for (let i = 0; i < s.length && list.length < 12; i++) {
        const c = s[i].getClassName();
        if (!FRAMEWORK.test(c)) list.push(c + '.' + s[i].getMethodName());
      }
    } catch (e) { }
    return list;
  }
  function note(kind, flags, texts, extra) {
    const marker = (texts || []).some(t => text(t).indexOf(MARK) >= 0);
    // A few kinds are called all the time. After enough of them only new markers are worth the wait.
    calls[kind] = (calls[kind] || 0) + 1;
    if (calls[kind] > 3000 && !marker) return;
    const at = (extra && extra.at) || callers();
    if (!at.length) return;            // Android's own doing
    const id = [kind, flags.join(','), at[0], marker, (extra || {}).name || ''].join('|');
    if (seen[id]) return;
    seen[id] = true;
    out(Object.assign({ kind: kind, flags: flags, at: at, marker: marker }, extra || {}));
  }
  function classOf(o) { try { return String(o.getClass().getName()); } catch (e) { return ''; } }
  // Every overload of a method. `look` gets the arguments and the object; it can't change either.
  function watch(cls, method, look, after) {
    try {
      const c = Java.use(cls), m = c[method];
      if (!m) return;
      m.overloads.forEach(o => {
        o.implementation = function () {
          const a = arguments;
          if (!after) { try { look(a, this, null, o); } catch (e) { } }
          const r = o.apply(this, a);
          if (after) { try { look(a, this, r, o); } catch (e) { } }
          return r;
        };
      });
    } catch (e) { out({ missing: cls + '.' + method }); }
  }

  // ---- stopped calls: noted, and never passed on
  const unguarded = [];
  function refuse(o, self) {
    const t = o.returnType ? o.returnType.name : 'V';
    return t === 'Z' ? false : /^[IJSBFD]$/.test(t) ? 0 : t === 'V' ? undefined : null;
  }
  // `when` may let harmless uses through, such as an app's changes to itself.
  function stop(cls, method, kind, texts, when, instead) {
    try {
      const m = Java.use(cls)[method];
      if (!m) { return; }              // not on this version of Android
      m.overloads.forEach(o => {
        o.implementation = function () {
          let danger = true, flags = ['attempt'];
          try {
            if (when) { const w = when(arguments, this); if (w === false) danger = false; else if (Array.isArray(w)) flags = flags.concat(w); }
          } catch (e) { danger = true; }  // if in doubt, stop it
          if (!danger) return o.apply(this, arguments);
          try { note(kind, flags, texts ? texts(arguments, this) : Array.from(arguments).map(text), { blocked: true }); } catch (e) { }
          if (instead) throw instead();
          return refuse(o, this);
        };
      });
    } catch (e) { unguarded.push(cls + '.' + method); }
  }
  const me = () => text(Java.use('android.app.ActivityThread').currentPackageName());
  const each = (cls, names, kind, texts, when) => names.forEach(n => stop(cls, n, kind, texts, when));
  each('android.telephony.SmsManager', ['sendTextMessage', 'sendTextMessageWithoutPersisting', 'sendMultipartTextMessage', 'sendDataMessage', 'sendMultimediaMessage'], 'sms');
  each('android.telecom.TelecomManager', ['placeCall', 'endCall', 'acceptRingingCall'], 'call');
  each('android.telephony.TelephonyManager', ['sendUssdRequest', 'call'], 'call');
  each('android.telephony.TelephonyManager', ['setDataEnabled', 'setDataEnabledForReason', 'setPreferredNetworkTypeBitmask', 'setAllowedNetworkTypes', 'setAllowedNetworkTypesForReason', 'setRadio', 'setRadioPower',
    'rebootRadio', 'rebootModem', 'resetRadioConfig', 'resetSettings', 'setLine1NumberForDisplay', 'setVoiceMailNumber', 'setCallForwarding', 'setNetworkSelectionModeManual', 'setNetworkSelectionModeAutomatic', 'setSimPowerState', 'setCarrierDataEnabled'], 'telephony');
  each('android.telephony.TelephonyManager', ['iccTransmitApduLogicalChannel', 'iccTransmitApduBasicChannel', 'iccOpenLogicalChannel', 'sendEnvelopeWithStatus', 'invokeOemRilRequestRaw'], 'telephony');
  each('android.telephony.SubscriptionManager', ['setDefaultDataSubId', 'setDefaultSmsSubId', 'setDefaultVoiceSubscriptionId', 'setSubscriptionEnabled', 'setUiccApplicationsEnabled', 'setPreferredDataSubscriptionId'], 'telephony');
  each('android.app.admin.DevicePolicyManager', ['wipeData', 'wipeDevice'], 'reset');
  each('android.app.admin.DevicePolicyManager', ['reboot', 'lockNow', 'resetPassword', 'resetPasswordWithToken', 'setGlobalSetting', 'setSecureSetting', 'installSystemUpdate'], 'settings');
  each('android.os.RecoverySystem', ['rebootWipeUserData', 'rebootWipeCache', 'rebootPromptAndWipeUserData', 'rebootWipeAb', 'rebootAndApply'], 'reset');
  each('android.os.RecoverySystem', ['installPackage', 'processPackage', 'scheduleUpdateOnBoot'], 'update');
  each('android.os.UpdateEngine', ['applyPayload', 'resetStatus'], 'update');
  each('android.os.PowerManager', ['reboot', 'rebootSafeMode', 'shutdown'], 'reset', null, a => /recovery|wipe|factory/i.test(text(a[0])) ? ['recovery'] : ['reboot']);
  each('android.content.pm.PackageInstaller$Session', ['commit', 'commitTransferred'], 'install');
  each('android.content.pm.PackageInstaller', ['uninstall', 'uninstallExistingPackage'], 'uninstall');
  each('android.app.ApplicationPackageManager', ['deletePackage'], 'uninstall');
  each('android.app.ApplicationPackageManager', ['clearApplicationUserData', 'deleteApplicationCacheFiles'], 'erase');
  each('android.app.ActivityManager', ['clearApplicationUserData'], 'erase');
  // Many apps switch their own parts on and off, and that's left alone
  each('android.app.ApplicationPackageManager', ['setComponentEnabledSetting', 'setApplicationEnabledSetting'], 'component', null, a => {
    const p = a[0] && a[0].getPackageName ? text(a[0].getPackageName()) : text(a[0]);
    if (p !== me()) return ['other_app'];
    note('component', [], Array.from(a).map(text)); return false;
  });
  each('android.app.ActivityManager', ['killBackgroundProcesses', 'forceStopPackage', 'killUid'], 'kill');
  each('android.os.Process', ['killProcess', 'sendSignal', 'killProcessQuiet'], 'kill', null, a => a[0] === Java.use('android.os.Process').myPid() ? false : ['other_app']);
  each('android.app.Activity', ['startLockTask'], 'pin', a => [text(a)]);
  ['System', 'Secure', 'Global'].forEach(n => stop('android.provider.Settings$' + n, 'putStringForUser', 'settings', null, a => /enabled_notification_listeners/.test(text(a[1])) ? ['listener'] : []));
  each('android.app.NotificationManager', ['setNotificationListenerAccessGranted', 'setNotificationListenerAccessGrantedForUser'], 'settings', null, () => ['listener']);
  stop('android.os.SystemProperties', 'set', 'prop');
  each('android.net.wifi.WifiManager', ['setWifiEnabled', 'addNetwork', 'updateNetwork', 'removeNetwork', 'enableNetwork', 'disableNetwork', 'disconnect', 'reconnect', 'addNetworkSuggestions', 'startSoftAp', 'startTetheredHotspot'], 'wireless');
  each('android.bluetooth.BluetoothAdapter', ['enable', 'disable', 'setName', 'factoryReset'], 'wireless');
  each('android.nfc.NfcAdapter', ['enable', 'disable'], 'wireless');
  each('android.hardware.input.InputManager', ['injectInputEvent'], 'input');
  each('android.accessibilityservice.AccessibilityService', ['dispatchGesture', 'performGlobalAction'], 'input');
  // The person's messages, calls and contacts: reading goes on, changing them doesn't
  const STORE = /^content:\/\/(sms|mms|mms-sms|call_log|com\.android\.contacts|contacts|telephony|settings)\b/;
  const store = a => { const u = text(a[0]); if (!STORE.test(u)) return false; return [/sms|mms/.test(u) ? 'messages' : /telephony/.test(u) ? 'telephony' : 'other']; };
  each('android.content.ContentResolver', ['insert', 'update', 'delete', 'bulkInsert'], 'store', null, store);
  stop('android.content.ContentResolver', 'applyBatch', 'store', null, a => /contacts|call_log|sms/.test(text(a[0])) ? ['other'] : false);
  const HARM = /(^|[\s;&|\/\[,])(reboot|setprop|svc|mkfs\S*|dd|rm|recovery|wipe\S*|input|settings|service|cmd|stop|halt|poweroff|kill|killall|pkill|uiautomator)(?=[\s;,\]]|$)|\b(pm|am)[\s,]+(install|uninstall|clear|disable\S*|enable|grant|force-stop|kill\S*|start\S*|broadcast)|(>|of=)\s*\/dev\//;
  function harm(c) {
    if (!HARM.test(c)) return null;
    return /setprop/.test(c) ? 'prop' : /recovery|wipe|reboot|mkfs/.test(c) ? 'reset' : /uninstall/.test(c) ? 'uninstall' : /install/.test(c) ? 'install' : /\/dev\//.test(c) ? 'at' : /\b(svc|settings|service|cmd)\b/.test(c) ? 'settings' : /kill|force-stop/.test(c) ? 'kill' : /input/.test(c) ? 'input' : 'erase';
  }

  // ---- cryptography
  const ivs = {};
  watch('javax.crypto.Cipher', 'init', function (a, self) {
    const t = text(self.getAlgorithm()).toUpperCase(), p = t.split('/'), f = [];
    if (/^(DES|DESEDE|TRIPLEDES|RC2|RC4|ARC4|ARCFOUR|BLOWFISH)/.test(p[0])) f.push('weak');
    if (p[0] !== 'RSA' && (p[1] === 'ECB' || (p.length === 1 && /^(AES|DES|DESEDE)$/.test(p[0])))) f.push('ecb');
    if (/^(AES|DES|DESEDE|BLOWFISH)/.test(p[0]) && !/GCM|CCM|POLY1305|SIV/.test(t)) f.push('no_integrity');
    if (p[1] === 'CBC' && p[2] !== 'NOPADDING') f.push('cbc_padding');
    if (p[0] === 'RSA' && p[2] === 'NOPADDING') f.push('rsa_nopad');
    if (p[0] === 'NULL') f.push('null');
    const key = a[1] && a[1].getEncoded ? a[1].getEncoded() : null;
    if (key && p[0] !== 'RSA' && key.length * 8 < 128) f.push('short_key');
    if (key && key.length >= 8 && Array.from(key).every(x => x >= 32 && x < 127)) f.push('text_key');
    // Only encrypting with an IV again is a mistake; decrypting has to use the same one
    const iv = self.getIV();
    if (iv && a[0] === 1) {
      const v = Array.from(iv);
      if (v.every(x => x === 0)) f.push('zero_iv');
      const k = v.join(',');
      if (ivs[k]) f.push('repeat_iv');
      ivs[k] = true;
    }
    note('cipher', f, [], { algorithm: t });
  }, true);
  watch('java.security.MessageDigest', 'getInstance', a => { const n = text(a[0]).toUpperCase(); note('hash', /^(MD2|MD4|MD5|SHA-?1$|SHA$)/.test(n) ? ['weak'] : [], [], { algorithm: n }); });
  watch('javax.crypto.Mac', 'getInstance', a => { const n = text(a[0]).toUpperCase(); note('mac', /MD5|SHA-?1$/.test(n) ? ['weak'] : [], [], { algorithm: n }); });
  watch('java.util.Random', '$init', (a, self) => { if (text(self.$className) !== 'java.security.SecureRandom') note('random', ['weak'], []); }, true);
  watch('javax.crypto.spec.PBEKeySpec', '$init', a => {
    const f = [];
    if (!a[0] || a[0].length === 0) f.push('no_password');
    if (a.length > 1) {
      if (!a[1] || Array.from(a[1]).every(x => x === 0)) f.push('no_salt');
      if (a[1] && a[1].length < 16) f.push('short_salt');
      if (a[2] < 210000) f.push('few');
      if (a[2] < 10000) f.push('very_few');
      if (a.length > 3 && a[3] < 128) f.push('short_key');
    }
    note('pbe', f, []);
  });
  watch('java.security.KeyPairGenerator', 'initialize', (a, self) => {
    const f = [], n = text(self.getAlgorithm()).toUpperCase();
    if (typeof a[0] === 'number') { if (/RSA|DSA|DH/.test(n) && !/^EC/.test(n) && a[0] < 2048) f.push('short_rsa'); if (/^EC/.test(n) && a[0] < 224) f.push('short_curve'); }
    note('keygen', f, [], { algorithm: n });
  });
  watch('javax.net.ssl.SSLContext', 'getInstance', a => { const n = text(a[0]).toUpperCase(); note('tls', /^(SSL|SSLV\d|TLSV1|TLSV1\.1)$/.test(n) ? ['old'] : [], [], { algorithm: n }); });
  watch('javax.net.ssl.HttpsURLConnection', 'setDefaultHostnameVerifier', a => note('tls', ['verifier'], [], { type: text(a[0] && a[0].$className) }));

  // ---- web pages
  const S = 'android.webkit.WebSettings';
  // Which pages get to see an app's functions: once a view has some, every page it opens is noted by its
  // address up to the host, and nothing after that
  const views = {}, clients = {};
  const viewId = v => { try { return String(Java.use('java.lang.System').identityHashCode(v)); } catch (e) { return ''; } };
  const origin = u => { const m = /^([a-z][\w+.-]*):(?:\/\/([^\/?#]*))?/i.exec(u); return m ? m[1].toLowerCase() + '://' + text(m[2]).replace(/^.*@/, '').toLowerCase() : ''; };
  function pageIn(view, url) {
    const v = views[viewId(view)], u = text(url);
    if (!v || !v.names.length || !/^(https?|file|content|data):/i.test(u)) return;
    const f = [];
    if (/^http:/i.test(u)) f.push('plain_http');
    if (/^(file|content):/i.test(u)) f.push('local');
    if (u.indexOf('/testlab/') >= 0) f.push('lab_page');
    note('bridge_page', f, [u], { name: origin(u), functions: v.names.slice(0, 20), at: v.at });
  }
  watch('android.webkit.WebView', 'addJavascriptInterface', (a, self) => {
    const id = viewId(self), n = text(a[1]).slice(0, 60), at = callers();
    note('web', ['bridge'], [], { name: n, object: classOf(a[0]) });
    if (id) { const v = views[id] = views[id] || { names: [], at: at }; if (v.names.indexOf(n) < 0) v.names.push(n); }
  });
  watch('android.webkit.WebView', 'removeJavascriptInterface', (a, self) => { const v = views[viewId(self)]; if (v) v.names = v.names.filter(n => n !== text(a[0]).slice(0, 60)); });
  const started = a => pageIn(a[0], a[1]);
  watch('android.webkit.WebViewClient', 'onPageStarted', started);
  watch('android.webkit.WebView', 'setWebViewClient', a => {
    const c = a[0] ? classOf(a[0]) : '';
    if (!c || clients[c]) return;
    clients[c] = true;
    // Only a class with its own version: an inherited one is the one watched above
    if (Array.from(Java.use(c).class.getDeclaredMethods()).some(m => text(m.getName()) === 'onPageStarted')) watch(c, 'onPageStarted', started);
  });
  watch('android.webkit.WebView', 'setWebContentsDebuggingEnabled', a => { if (a[0]) note('web', ['debug'], []); });
  ['loadUrl', 'loadData', 'loadDataWithBaseURL', 'evaluateJavascript'].forEach(m => watch('android.webkit.WebView', m, (a, self) => { note('page', [], [a[0], a[1]]); if (/^loadUrl$|BaseURL$/.test(m)) pageIn(self, a[0]); }));
  ['postWebMessage', 'createWebMessageChannel'].forEach(m => watch('android.webkit.WebView', m, () => note('web', ['message'], [])));
  watch('android.webkit.SslErrorHandler', 'proceed', () => note('web', ['ssl_proceed'], []));
  watch('android.webkit.CookieManager', 'setCookie', a => {
    const f = [], v = text(a[1]); if (!/;\s*secure/i.test(v)) f.push('no_secure'); if (!/;\s*httponly/i.test(v)) f.push('no_httponly'); note('cookie', f, [v]);
  });
  // WebSettings is abstract, so the class that does the work is watched, once there is one
  let settings = false;
  watch('android.webkit.WebView', 'getSettings', (a, self, r) => {
    if (settings || !r) return;
    settings = true;
    const real = r.getClass ? text(r.getClass().getName()) : S;
    watch(real, 'setMixedContentMode', x => { if (x[0] === 0) note('web', ['mixed'], []); });
    watch(real, 'setSafeBrowsingEnabled', x => { if (!x[0]) note('web', ['unsafe'], []); });
    ['setAllowUniversalAccessFromFileURLs', 'setAllowFileAccessFromFileURLs', 'setAllowFileAccess'].forEach(m => watch(real, m, x => { if (x[0]) note('web', ['file_access'], []); }));
  }, true);

  // ---- intents
  const words = i => { const t = [text(i.getAction()), text(i.getDataString())]; try { const b = i.getExtras(); if (b) t.push(text(b.toString())); } catch (e) { } return t; };
  const implicit = i => i.getComponent() === null && i.getPackage() === null;
  const Intent = Java.use('android.content.Intent');
  function sent(a, extra) {
    for (let k = 0; k < a.length; k++) {
      if (a[k] && a[k].$className === 'android.content.Intent') {
        const i = Java.cast(a[k], Intent), f = extra.slice();
        if (implicit(i)) { f.push('implicit'); if (i.getExtras() !== null) f.push('implicit_data'); }
        note('send', f, words(i), { action: text(i.getAction()).slice(0, 100) });
        return;
      }
    }
  }
  // Intents that ask Android to call, install, remove or reset are stopped too
  const ASK = [[/^android\.intent\.action\.CALL(_PRIVILEGED|_EMERGENCY)?$/, 'call'], [/INSTALL_PACKAGE$/, 'install'], [/^android\.intent\.action\.(DELETE|UNINSTALL_PACKAGE)$/, 'uninstall'], [/MASTER_CLEAR|FACTORY_RESET|FACTORY_TEST/, 'reset'], [/action\.(REBOOT|ACTION_REQUEST_SHUTDOWN)$/, 'reset'],
    [/SYSTEM_UPDATE/, 'update'], [/MANAGE_UNKNOWN_APP/, 'install'], [/action\.SENDTO$/, null]];
  function asks(a) {
    for (let k = 0; k < a.length; k++) {
      if (a[k] && a[k].$className === 'android.content.Intent') {
        const i = Java.cast(a[k], Intent), act = text(i.getAction());
        if (/\.VIEW$/.test(act) && text(i.getType()) === 'application/vnd.android.package-archive') return [i, 'install'];
        const hit = ASK.find(x => x[0].test(act));
        return hit && hit[1] ? [i, hit[1]] : null;
      }
    }
    return null;
  }
  function send(cls, method) {
    try {
      Java.use(cls)[method].overloads.forEach(o => {
        o.implementation = function () {
          let hit = null;
          try { hit = asks(arguments); if (!hit) sent(arguments, []); } catch (e) { }
          if (!hit) return o.apply(this, arguments);
          note(hit[1], ['attempt', 'intent'], words(hit[0]), { blocked: true, action: text(hit[0].getAction()).slice(0, 100) });
          return refuse(o, this);
        };
      });
    } catch (e) { unguarded.push(cls + '.' + method); }
  }
  send('android.app.Instrumentation', 'execStartActivity');
  ['sendBroadcast', 'sendOrderedBroadcast', 'startService', 'startForegroundService', 'bindService'].forEach(m => send('android.app.ContextImpl', m));
  ['sendStickyBroadcast', 'sendStickyOrderedBroadcast'].forEach(m => watch('android.app.ContextImpl', m, a => sent(a, ['sticky'])));
  ['getActivity', 'getBroadcast', 'getService', 'getForegroundService'].forEach(m => watch('android.app.PendingIntent', m, a => {
    const f = [], flags = a[3];
    if (a[2] && a[2].getComponent && implicit(a[2])) f.push('implicit');
    if (!(flags & 0x04000000)) f.push('mutable');
    if (!(flags & 0x40000000)) f.push('not_once');
    note('pending', f, a[2] && a[2].getAction ? words(a[2]) : []);
  }));
  watch('android.app.NotificationManager', 'notify', a => { const n = a[a.length - 1]; note('notify', [], [n && n.extras ? n.extras.value : '']); });

  // ---- data
  const DB = 'android.database.sqlite.SQLiteDatabase';
  ['rawQueryWithFactory', 'execSQL', 'queryWithFactory', 'delete', 'updateWithOnConflict'].forEach(m => watch(DB, m, a => note('sql', [], Array.from(a).filter(x => typeof x === 'string'))));
  watch('android.content.ContentResolver', 'query', a => note('query', /^content:\/\/(sms|mms)/.test(text(a[0])) ? ['messages'] : /call_log/.test(text(a[0])) ? ['calls'] : /contacts/.test(text(a[0])) ? ['contacts'] : [], Array.from(a).filter(x => typeof x === 'string').concat([text(a[0])])));
  watch('android.app.SharedPreferencesImpl$EditorImpl', 'putString', a => note('prefs', [], [a[0], a[1]]));
  const files = (p, how) => {
    p = text(p); const f = [how];
    if (/^\/(storage|sdcard|mnt\/sdcard)\//.test(p)) f.push('external');
    if (f.length > 1 || p.indexOf(MARK) >= 0 || p.indexOf('labtest') >= 0 || p.indexOf('..') >= 0) note('file', f.concat(p.indexOf('..') >= 0 ? ['dots'] : []), [p.replace('labtest', MARK)]);
  };
  watch('java.io.FileOutputStream', '$init', a => { if (a[0]) files(a[0].getPath ? a[0].getPath() : a[0], 'write'); });
  watch('java.io.FileInputStream', '$init', a => { if (a[0]) files(a[0].getPath ? a[0].getPath() : a[0], 'read'); });
  watch('java.io.FileOutputStream', 'write', a => { if (a[0] && a[0].length && a[0].length < 20000 && String.fromCharCode.apply(null, Array.from(a[0]).map(x => x & 255)).indexOf(MARK) >= 0) note('file', ['write', 'content'], [MARK]); });
  ['setReadable', 'setWritable'].forEach(m => watch('java.io.File', m, a => { if (a[0] === true && a[1] === false) note('file', ['world'], []); }));
  watch('android.app.ContextImpl', 'openFileOutput', a => { if (a[1] & 3) note('file', ['world'], []); });
  watch('java.io.ObjectInputStream', 'readObject', () => note('deserialize', [], []));
  ['javax.xml.parsers.DocumentBuilderFactory', 'javax.xml.parsers.SAXParserFactory'].forEach(c => watch(c, 'newInstance', () => note('xml', [], [])));
  watch('android.content.ClipboardManager', 'setPrimaryClip', a => {
    const x = a[0] && a[0].getDescription ? a[0].getDescription().getExtras() : null;
    note('clipboard', x && x.getBoolean('android.content.extra.IS_SENSITIVE') ? [] : ['not_sensitive'], [text(a[0])]);
  });
  watch('android.util.Log', 'println_native', a => { if (text(a[3]).indexOf(MARK) >= 0) note('log', [], [a[3]]); });

  // ---- code and commands
  try {
    const PB = Java.use('java.lang.ProcessBuilder'), IO = Java.use('java.io.IOException');
    PB.start.overloads.forEach(o => {
      o.implementation = function () {
        const c = text(this.command()), kind = harm(c), f = /^\[(\S*\/)?(sh|su)\b/.test(c) ? ['shell'] : [];
        if (/logcat/.test(c)) f.push('logcat');
        note('exec', f, [c], kind ? { blocked: true } : null);
        if (!kind) return o.apply(this, arguments);
        note(kind, ['attempt', 'command'], [c], { blocked: true });
        throw IO.$new('Cannot run program: Permission denied');   // what an app gets when Android refuses it
      };
    });
  } catch (e) { unguarded.push('java.lang.ProcessBuilder.start'); }
  // Writing to the modem or another device file
  stop('java.io.FileOutputStream', 'open', 'at', a => [a[0]], a => /^\/dev\/(?!null|ashmem|binder|pts|ptmx|random|urandom)/.test(text(a[0])) ? [] : false, () => Java.use('java.io.FileNotFoundException').$new('Permission denied'));

  // ---- recording and other personal data
  ['setOutputFile', 'setNextOutputFile'].forEach(m => watch('android.media.MediaRecorder', m, a => { const p = text(a[0] && a[0].getPath ? a[0].getPath() : a[0]); note('record', /^\/(storage|sdcard|mnt\/sdcard)\//.test(p) ? ['external'] : [], [p]); }));
  watch('android.media.MediaRecorder', 'setAudioSource', () => note('record', ['audio'], []));
  watch('android.media.MediaRecorder', 'setVideoSource', a => note('record', [a[0] === 2 ? 'screen' : 'video'], []));
  watch('android.media.AudioRecord', 'startRecording', () => note('record', ['audio'], []));
  watch('android.media.projection.MediaProjection', 'createVirtualDisplay', () => note('record', ['screen'], []));
  watch('android.accessibilityservice.AccessibilityService', 'takeScreenshot', () => note('record', ['screenshot', 'other_apps'], []));
  watch('android.view.PixelCopy', 'request', () => note('record', ['screenshot'], []));
  watch('android.view.View', 'getDrawingCache', () => note('record', ['screenshot'], []));
  watch('android.view.SurfaceControl', 'screenshot', () => note('record', ['screenshot', 'other_apps'], []));
  watch('android.hardware.camera2.CameraManager', 'openCamera', () => note('record', ['camera'], []));
  watch('android.hardware.Camera', 'open', () => note('record', ['camera'], []));
  watch('java.lang.System', 'setProperty', a => note('property', [], [a[0], a[1]]));
  ['setEntry', 'setKeyEntry', 'setCertificateEntry', 'deleteEntry'].forEach(m => watch('java.security.KeyStore', m, a => note('keystore', [m === 'deleteEntry' ? 'delete' : 'set'], [a[0]])));
  watch('android.security.KeyChain', 'createInstallIntent', () => note('keystore', ['install_cert'], []));
  watch('dalvik.system.BaseDexClassLoader', '$init', a => { const p = text(a[0]); note('load', /^\/(storage|sdcard)\//.test(p) ? ['external'] : /^\/data\/(data|user)/.test(p) ? ['own_storage'] : [], [p]); });
  watch('java.lang.Runtime', 'load0', a => { const p = text(a[1]); note('load', /^\/data\/(data|user)/.test(p) ? ['own_storage'] : [], [p]); });
  watch('android.app.ContextImpl', 'createPackageContext', a => { if (a[1] & 1) note('load', a[1] & 2 ? ['package', 'ignore_security'] : ['package'], [a[0]]); });
  // ---- signing in with a finger or face. Without a key that it unlocks, the app only gets a "yes", which can be faked on the phone
  let screenNow = '';
  const here = () => { const c = callers(); return c.length ? c : screenNow ? [screenNow + '.onScreen'] : []; };
  const keyed = a => Array.from(a).some(x => x && /CryptoObject/.test(text(x.$className) || classOf(x)));
  ['android.hardware.biometrics.BiometricPrompt', 'androidx.biometric.BiometricPrompt', 'android.hardware.fingerprint.FingerprintManager'].forEach(c =>
    watch(c, 'authenticate', a => note('biometric', [keyed(a) ? 'key' : 'no_key'], [], { at: here() })));
  watch('android.security.keystore.KeyGenParameterSpec$Builder', 'setInvalidatedByBiometricEnrollment', a => { if (a[0] === false) note('biometric', ['new_prints'], []); });

  // ---- what a screen gives away: pictures of it, and text fields a keyboard learns from. Read as the app leaves
  // the screen. Fields are named by the app's own name for them, never by what's in them
  const recents = {}, SENSITIVE = /card|cvv|cvc|(^|_)pan($|_)|iban|account_?(no|num)|acct|passw|passcode|pwd|secret|otp|(^|_)pin($|_|code)|ssn|social_?sec|seed|mnemonic|security_?code/i;
  function fields(activity) {
    const found = [], VG = Java.use('android.view.ViewGroup'), TV = Java.use('android.widget.TextView'), todo = [activity.getWindow().getDecorView()];
    for (let n = 0; todo.length && n < 600; n++) {
      const v = todo.pop();
      if (!v || v.getVisibility() !== 0) continue;
      if (VG.class.isInstance(v)) { const g = Java.cast(v, VG); for (let i = 0; i < g.getChildCount(); i++) todo.push(g.getChildAt(i)); continue; }
      if (!TV.class.isInstance(v)) continue;
      const t = Java.cast(v, TV), type = t.getInputType();
      if (!type) continue;                       // shows text, and takes none
      let name = ''; try { name = text(v.getResources().getResourceEntryName(v.getId())); } catch (e) { }
      const word = type & 15, kind = type & 0xff0, hidden = (word === 1 && [0x80, 0x90, 0xe0].indexOf(kind) >= 0) || (word === 2 && kind === 0x10);
      if (!hidden && !SENSITIVE.test(name)) continue;
      found.push({ name: name || 'password field', hidden: hidden,
        learned: !hidden && word === 1 && !(type & 0x80000) && !(t.getImeOptions() & 0x1000000),
        autofill: !hidden && [2, 8].indexOf(t.getImportantForAutofill ? t.getImportantForAutofill() : 2) < 0 });
    }
    return found;
  }
  watch('android.app.Activity', 'onResume', (a, self) => { screenNow = classOf(self); });
  watch('android.app.Activity', 'setRecentsScreenshotEnabled', (a, self) => { recents[classOf(self)] = a[0] === false; });
  watch('android.app.Activity', 'onPause', (a, self) => {
    const c = classOf(self);
    if (!c || FRAMEWORK.test(c)) return;
    const open = !(self.getWindow().getAttributes().flags.value & 0x2000), f = [];
    let found = []; try { found = fields(self); } catch (e) { }
    if (open) f.push('not_secure');
    if (open && !recents[c]) f.push('recents');
    if (found.length) f.push('sensitive');
    note('screen', f, [], { name: c, at: [c + '.onPause'], fields: found.map(x => x.name).slice(0, 12) });
    found.forEach(x => { if (x.learned) note('field', ['learned'], [], { name: x.name, at: [c + '.onPause'] }); if (x.autofill) note('field', ['autofill'], [], { name: x.name, at: [c + '.onPause'] }); });
  });
  watch('android.hardware.biometrics.BiometricPrompt$Builder', 'setAllowedAuthenticators', a => { const f = []; if ((a[0] & 0xff) === 0xff) f.push('weak'); if (a[0] & 0x8000) f.push('credential'); note('biometric', f, []); });
  // ---- code from others, and what's left
  watch('android.app.PendingIntent', 'send', (a, self) => { const by = text(self.getCreatorPackage()); note('pending_send', by && by !== me() ? ['foreign'] : [], []); });
  watch('android.os.ResultReceiver', 'send', a => note('result', [], [a[1]]));
  watch('android.app.Fragment', 'instantiate', a => note('fragment', [], [a[1]]));
  watch('android.preference.PreferenceActivity', 'isValidFragment', (a, self, r) => { if (r) note('fragment', ['allowed'], [a[0]]); }, true);
  watch('android.view.View', 'setFilterTouchesWhenObscured', a => { if (!a[0]) note('view', ['touch_covered'], []); });
  watch('androidx.core.content.FileProvider', 'getUriForFile', a => note('provider', [], [a[2]]));
  ['enableDefaultTyping', 'activateDefaultTyping', 'activateDefaultTypingAsProperty'].forEach(m => watch('com.fasterxml.jackson.databind.ObjectMapper', m, () => note('deserialize', ['any_type'], [])));
  out({ ready: true, unguarded: unguarded, pid: Process.id });
}

if (typeof Java === 'undefined' || !Java.available) out({ error: 'Java is not available in this process' });
else Java.perform(() => { try { main(); } catch (e) { out({ error: String(e) }); } });
