// Loaded next to trace.js when a finding is about native memory: notes when one of the app's own libraries asks
// for memory it can both write and run, or for memory at an address it chose. The calls go on unchanged.
// Each library's own link to the call is changed, not the call itself: Frida uses mmap too, and could wait for itself.
'use strict';
(function () {
  const had = {}, keep = [];
  const say = o => console.log('LABTRACE ' + JSON.stringify(o));
  let app = null;
  function mine(m) {
    if (m.path.indexOf('/data/') !== 0) return false;
    if (app === null) { try { app = String.fromCharCode.apply(null, new Uint8Array(File.readAllBytes('/proc/self/cmdline'))).split('\0')[0].split(':')[0]; } catch (e) { return false; } }
    if (app.indexOf('.') < 0) { app = null; return false; }   // not named after the app yet
    return m.path.indexOf(app) >= 0;
  }
  const look = { mmap: ['pointer', ['pointer', 'size_t', 'int', 'int', 'int', 'int64'], 2], mmap64: ['pointer', ['pointer', 'size_t', 'int', 'int', 'int', 'int64'], 2], mprotect: ['int', ['pointer', 'size_t', 'int'], 2] };
  // 32-bit mmap takes a 32-bit offset
  if (Process.pointerSize === 4) look.mmap = ['pointer', ['pointer', 'size_t', 'int', 'int', 'int', 'int32'], 2];
  function added(m, tries) {
    let later = false;
    try {
      if (!mine(m)) return;
      m.enumerateImports().forEach(i => {
        const l = look[i.name];
        if (!l || !i.slot || i.slot.isNull()) return;
        const at = Module.findGlobalExportByName(i.name);
        if (at === null || had[i.slot]) return;
        if (!i.slot.readPointer().equals(at)) { later = true; return; }   // Android hasn't filled in the link yet
        had[i.slot] = true;
        const real = new SystemFunction(at, l[0], l[1]);
        const own = new NativeCallback(function () {
          const a = arguments, f = [];
          if ((a[l[2]] & 6) === 6) f.push('write_exec');
          if (i.name !== 'mprotect' && !a[0].isNull()) f.push('explicit');
          const id = m.name + f;
          if (f.length && !had[id]) { had[id] = true; say({ kind: 'memory', flags: f, at: ['native.' + m.name], module: m.name, marker: false }); }
          const r = real.apply(null, a);
          this.errno = r.errno;
          return r.value;
        }, l[0], l[1]);
        keep.push(own);
        Memory.protect(i.slot, Process.pointerSize, 'rw-');
        i.slot.writePointer(own);
      });
    } catch (e) { say({ missing: m.name + ' memory calls' }); }
    if (later && tries < 40) setTimeout(() => added(m, tries + 1), 50);
  }
  try { Process.attachModuleObserver({ onAdded: m => added(m, 0) }); say({ native: true }); } catch (e) { say({ missing: 'native memory calls' }); }
})();
