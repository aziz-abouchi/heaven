// vfs.js — VFS simple pour le WASM Heaven.
// Precharge les fichiers .hvn via fetch() puis les sert depuis un cache.
// Interface avec wasm :
//   js_vfs_read_file(ptr, len) -> usize
//   js_vfs_copy_buffer(out_ptr, len) -> void

(function() {
  const VFS = new Map();       // path -> Uint8Array
  let pending = null;          // fichier en cours de copie
  const utf8Decoder = new TextDecoder();

  async function vfsInit(basePath) {
    try {
      const r = await fetch(basePath + '/vfs_manifest.json');
      if (!r.ok) { console.warn('[vfs] manifest introuvable'); return; }
      const list = await r.json();
      await Promise.all(list.map(async p => {
        try {
          const rr = await fetch(basePath + '/' + p);
          if (rr.ok) VFS.set(p, new Uint8Array(await rr.arrayBuffer()));
        } catch (_) {}
      }));
      console.log(`[vfs] ${VFS.size} fichiers charges`);
    } catch (e) {
      console.warn('[vfs] init echoue:', e);
    }
  }

  function readWasmString(memory, ptr, len) {
    return utf8Decoder.decode(new Uint8Array(memory.buffer, ptr, len));
  }

  function makeVfsImports(getMemory) {
    return {
      js_vfs_read_file: (ptr, len) => {
        // A new read invalidates any copy left pending by an interrupted
        // read/copy pair. This also releases the previous cached-file ref.
        pending = null;
        const path = readWasmString(getMemory(), ptr, len);
        const data = VFS.get(path);
        // HEAVEN:VFS_DEBUG (active via window.HEAVEN_VFS_DEBUG)
        if (window.HEAVEN_VFS_DEBUG) console.log('[vfs] read', JSON.stringify(path), '->', data ? data.length + ' bytes' : 'NOT FOUND');
        if (!data) return 0;
        pending = data;
        // Zero is reserved for "not found"; +1 preserves empty files.
        return data.length + 1;
      },
      js_vfs_copy_buffer: (outPtr, len) => {
        if (!pending) return;
        const n = Math.min(pending.length, len);
        new Uint8Array(getMemory().buffer, outPtr, n).set(pending.subarray(0, n));
        pending = null;
      },
    };
  }

  window.HeavenVFS = { vfsInit, makeVfsImports };
})();
