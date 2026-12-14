/* ===================== Team workspace (Supabase) =====================
   Loaded after app.js. app.js keeps working on its in-memory `db` and localStorage exactly as before;
   this file signs the person in, loads the shared leads/tasks, pushes every saved change, applies
   other people's changes live, and adds the team bits: who did what, assignment, and who is on a call.

   Sync model: each lead, task and shared setting is one row. `base` remembers a hash of the version
   this device last agreed with the server, so a record whose hash differs has unsent local edits.
   Local edits win over a remote edit to the same record (last write wins); everything else merges. */
(() => {
  const CFG = window.LEADMATE_TEAM;
  if (!CFG || !CFG.url || !window.supabase) { document.documentElement.classList.remove('team-locked'); return; }

  const BASE_KEY = 'leadmate-team-base', VIEW_KEY = 'leadmate-team-view';
  const WS_FIELDS = ['context', 'scripts', 'settings', 'templates'];
  const KINDS = ['leads', 'tasks'];
  const sb = window.supabase.createClient(CFG.url, CFG.key, { auth: { persistSession: true, autoRefreshToken: true } });

  const T = {
    me: null, people: new Map(), ready: false,
    base: { leads: new Map(), tasks: new Map(), ws: new Map() },     // id → {h: hash, v: server version}
    obj: { leads: new Map(), tasks: new Map() },                    // id → the server copy that base describes
    meta: { leads: new Map(), tasks: new Map() },      // id → {by, at} from the server
    pushing: false, again: false, retry: null, queue: [], online: {}, myCall: null,
    view: localStorage.getItem(VIEW_KEY) || 'mine'
  };

  /* ---------- helpers ---------- */
  const h = s => { let a = 0xdeadbeef, b = 0x41c6ce57; for (let i = 0; i < s.length; i++) { let c = s.charCodeAt(i); a = Math.imul(a ^ c, 2654435761); b = Math.imul(b ^ c, 1597334677) } a = Math.imul(a ^ (a >>> 16), 2246822507) ^ Math.imul(b ^ (b >>> 13), 3266489909); b = Math.imul(b ^ (b >>> 16), 2246822507) ^ Math.imul(a ^ (a >>> 13), 3266489909); return (4294967296 * (2097151 & b) + (a >>> 0)).toString(36) };
  /* Key order and the defaults normalizeDb fills in must not make a record look edited. */
  const stable = v => Array.isArray(v) ? '[' + v.map(stable).join(',') + ']' : v && typeof v === 'object' ? '{' + Object.keys(v).sort().filter(k => v[k] !== undefined).map(k => JSON.stringify(k) + ':' + stable(v[k])).join(',') + '}' : JSON.stringify(v === undefined ? null : v);
  const norm = (k, x) => { let w = normalizeDb({ leads: k === 'leads' ? [x] : [], tasks: k === 'tasks' ? [x] : [] }); return w && w[k][0] ? JSON.parse(JSON.stringify(w[k][0])) : JSON.parse(JSON.stringify(x)) };
  const hashRec = (k, x) => h(stable(norm(k, x)));
  const hashOf = x => h(stable(x));
  const same = (a, b) => stable(a) === stable(b);
  const nameOf = uid => uid ? (T.people.get(uid)?.display_name || 'Someone') : '';
  const firstName = uid => nameOf(uid).split(' ')[0];
  const ago = iso => { if (!iso) return ''; let s = (Date.now() - new Date(iso)) / 1000; return s < 60 ? 'just now' : s < 3600 ? `${Math.floor(s / 60)}m ago` : s < 86400 ? `${Math.floor(s / 3600)}h ago` : `${Math.floor(s / 86400)}d ago` };
  const sheetOpen = () => $('#sheet').classList.contains('open');
  const dirtyRec = (k, x) => { let b = T.base[k].get(x.id); return !b || b.h !== hashRec(k, x) };
  /* Persist hashes/versions for every record, and the agreed server copy only for records with unsent edits (needed to merge them later). */
  const saveBase = () => {
    try {
      let objs = {}; for (let k of KINDS) objs[k] = db[k].filter(x => T.base[k].has(x.id) && dirtyRec(k, x)).map(x => [x.id, T.obj[k].get(x.id)]).filter(e => e[1]);
      localStorage.setItem(BASE_KEY, JSON.stringify({ v: 2, url: CFG.url, leads: [...T.base.leads], tasks: [...T.base.tasks], ws: [...T.base.ws], objs }));
    } catch { }
  };
  const loadBase = () => { try { let b = JSON.parse(localStorage.getItem(BASE_KEY) || 'null'); if (!b || b.url !== CFG.url || b.v !== 2) return null; return { leads: new Map(b.leads), tasks: new Map(b.tasks), ws: new Map(b.ws), obj: { leads: new Map(b.objs?.leads || []), tasks: new Map(b.objs?.tasks || []) } } } catch { return null } };
  /* Write db to this browser's cache without triggering another push. */
  const writeLocal = () => { try { lastWritten = JSON.stringify(db); localStorage.setItem(KEY, lastWritten) } catch { } snapshotDb() };
  let rt = null, rtSettings = false; const rerender = settings => { if (settings) rtSettings = true; clearTimeout(rt); rt = setTimeout(() => { render(); renderDemos(); renderClients(); if (rtSettings && !$('#settingsView').contains(document.activeElement)) renderTextingSettings(); rtSettings = false; paintBar() }, 120) };
  const clone = x => JSON.parse(JSON.stringify(x));
  /* db must never share objects with the server copies in T.obj: app.js edits db records in place. */
  const replaceInPlace = (obj, next) => { next = clone(next); for (let k of Object.keys(obj)) delete obj[k]; Object.assign(obj, next) };
  async function fetchAll(table, cols) {
    let out = [], from = 0;
    for (; ;) { let { data, error } = await sb.from(table).select(cols).order('id').range(from, from + 999); if (error) throw error; out.push(...data); if (data.length < 1000) return out; from += 1000 }
  }
  /* Three-way merge of one record: fields only I changed keep my value, fields only they changed take theirs,
     fields both changed keep mine, except the interaction history, which keeps everyone's entries. */
  function merge3(base, mine, theirs) {
    base = base || {}; let out = {};
    for (let f of new Set([...Object.keys(mine), ...Object.keys(theirs)])) {
      let iMine = !same(mine[f], base[f]), iTheirs = !same(theirs[f], base[f]);
      let v = !iMine ? theirs[f] : !iTheirs ? mine[f] : f === 'interactions' && Array.isArray(mine[f]) && Array.isArray(theirs[f]) ? mergeList(base[f] || [], mine[f], theirs[f]) : mine[f];
      if (v !== undefined) out[f] = v;
    }
    return out;
  }
  function mergeList(base, mine, theirs) {
    let b = new Map(base.map(x => [x.id, x])), m = new Map(mine.map(x => [x.id, x])), t = new Set(theirs.map(x => x.id));
    let out = theirs.filter(x => !(b.has(x.id) && !m.has(x.id))).map(x => m.has(x.id) && !same(m.get(x.id), b.get(x.id)) ? m.get(x.id) : x);
    for (let x of mine) if (!t.has(x.id) && !b.has(x.id)) out.push(x);
    return out.sort((x, y) => String(x.date || '').localeCompare(String(y.date || '')));
  }

  /* ---------- status bar ---------- */
  function setStatus(s) { T.status = s; paintBar() }
  function paintBar() {
    let bar = $('#teamBar'); if (!bar || !T.me) return;
    let others = Object.values(T.online).filter(p => p.uid !== T.me.id);
    let dot = { synced: ['ok', 'Saved'], saving: ['busy', 'Saving…'], offline: ['bad', 'Offline · will sync'], loading: ['busy', 'Loading…'] }[T.status] || ['busy', ''];
    bar.innerHTML = `<span class="sync-dot ${dot[0]}" title="${esc(dot[1])}"></span><span class="sync-text">${esc(dot[1])}</span>` +
      others.map(p => `<span class="team-face${p.leadId ? ' on-call' : ''}" title="${esc(p.name)}${p.leadId ? ' · on a call' : ' · online'}">${esc(initials(p.name))}</span>`).join('') +
      `<span class="team-face me" title="You: ${esc(T.me.display_name)}">${esc(initials(T.me.display_name))}</span>`;
  }

  /* ---------- sign in ---------- */
  function showLogin(msg) {
    document.documentElement.classList.add('team-locked');
    let el = $('#teamLogin');
    if (!el) {
      el = document.createElement('div'); el.id = 'teamLogin';
      el.innerHTML = `<form class="login-card" id="teamLoginForm"><div class="brand"><span class="brand-mark">L</span><span>LeadMate</span></div><h1>Sign in</h1><p class="muted">Use the username and password your admin gave you.</p><div class="field"><label for="tlUser">Username</label><input id="tlUser" autocomplete="username" autocapitalize="none" spellcheck="false" required></div><div class="field"><label for="tlPass">Password</label><input id="tlPass" type="password" autocomplete="current-password" required></div><p class="login-error" id="tlErr" role="alert"></p><button class="primary" id="tlGo">Sign in</button></form>`;
      document.body.appendChild(el);
      $('#teamLoginForm').onsubmit = async e => {
        e.preventDefault();
        let u = $('#tlUser').value.trim().toLowerCase(), email = u.includes('@') ? u : `${u}@${CFG.domain}`;
        $('#tlGo').disabled = true; $('#tlErr').textContent = '';
        let { error } = await sb.auth.signInWithPassword({ email, password: $('#tlPass').value });
        $('#tlGo').disabled = false;
        if (error) { $('#tlErr').textContent = /invalid/i.test(error.message) ? 'Wrong username or password.' : error.message; return }
        $('#tlPass').value = '';
        start();
      };
    }
    $('#tlErr').textContent = msg || '';
    setTimeout(() => $('#tlUser')?.focus(), 50);
  }
  function hideLogin() { document.documentElement.classList.remove('team-locked'); $('#teamLogin')?.remove() }

  async function start() {
    let { data: { session } } = await sb.auth.getSession();
    if (!session) { showLogin(); return }
    let { data: people, error } = await sb.from('profiles').select('id,username,display_name,is_admin,active');
    if (error) { showLogin('Could not reach the team workspace. Check your connection and try again.'); return }
    T.people = new Map(people.map(p => [p.id, p]));
    T.me = T.people.get(session.user.id);
    if (!T.me || !T.me.active) { await sb.auth.signOut(); showLogin('This account is not active. Ask your admin.'); return }
    hideLogin(); installUI(); setStatus('loading');
    await load();
  }

  async function load() {
    try { await initialLoad() } catch (e) { console.warn(e); setStatus('offline'); if (!T.warned) { T.warned = true; toast('Could not load team data. Showing what this device has; retrying…') } setTimeout(load, 10000); return }
    subscribe();
  }

  /* ---------- first load: reconcile this device with the server ---------- */
  const COLS = 'id,data,deleted,version,updated_at,updated_by';
  async function initialLoad() {
    let [leads, tasks, ws] = await Promise.all([fetchAll('leads', COLS), fetchAll('tasks', COLS), sb.from('workspace').select('key,value').then(r => { if (r.error) throw r.error; return r.data })]);
    let server = { leads, tasks }, stored = loadBase(), live = n => server[n].filter(r => !r.deleted).length;
    let serverEmpty = !live('leads') && !live('tasks');

    if (serverEmpty && !stored && (db.leads.length || db.tasks.length)) {
      /* First person in: offer to share this device's data. */
      if (confirm(`The team workspace is empty. Upload this device's ${db.leads.length} leads and ${db.tasks.length} tasks so the team can use them?\n\nCancel keeps them out of the team workspace (a backup file is downloaded first).`)) markLegacy(db);
      else { exportData(); db.leads = []; db.tasks = [] }
    } else {
      let stray = { leads: [], tasks: [] };
      for (let k of KINDS) {
        let order = new Map(db[k].map((x, i) => [x.id, i])), mine = new Map(db[k].map(x => [x.id, x])), out = [], seen = new Set(), sb_ = stored?.[k];
        for (let r of server[k]) {
          seen.add(r.id); T.meta[k].set(r.id, { by: r.updated_by, at: r.updated_at });
          let local = mine.get(r.id), was = sb_?.get(r.id), dirty = local && sb_ && (!was || was.h !== hashRec(k, local));
          if (r.deleted) { if (dirty) out.push(local); continue }                    // deleted remotely, unless edited here since
          if (!local) { if (was && was.v === r.version) continue; out.push(clone(r.data)); continue } // deleted here while offline, or new remotely
          if (!dirty || (was && was.v === r.version)) { out.push(dirty ? local : clone(r.data)); continue }
          out.push(clone(merge3(stored.obj[k].get(r.id), local, r.data)));                // both changed while apart
        }
        let extras = db[k].filter(x => !seen.has(x.id));                             // never reached the server
        if (stored) out.push(...extras); else stray[k] = extras;
        if (k === 'leads') out.sort((a, b) => (order.get(a.id) ?? -1) - (order.get(b.id) ?? -1));
        db[k] = out;
      }
      if (!stored && (stray.leads.length || stray.tasks.length)) {
        if (confirm(`This device has ${stray.leads.length} lead(s) and ${stray.tasks.length} task(s) that are not in the team workspace yet. Add them for the team?\n\nCancel removes them from this device (a backup file is downloaded first).`)) { markLegacy(stray); db.leads.unshift(...stray.leads); db.tasks.push(...stray.tasks) }
        else exportData();
      }
      for (let row of ws) { if (!stored || hashOf(db[row.key] ?? null) === stored.ws.get(row.key)) { if (row.value === null) delete db[row.key]; else db[row.key] = clone(row.value) } }
    }
    /* base = what the server holds now; anything that differs is pushed. */
    for (let k of KINDS) { T.base[k] = new Map(); T.obj[k] = new Map(); for (let r of server[k]) if (!r.deleted) { T.base[k].set(r.id, { h: hashRec(k, r.data), v: r.version }); T.obj[k].set(r.id, r.data) } }
    T.base.ws = new Map(ws.map(r => [r.key, hashOf(r.value)]));
    normalizeDb(db); T.ready = true; stamp(); writeLocal(); saveBase();
    render(); renderDemos(); renderClients(); renderTextingSettings();
    await push(); if (T.status === 'loading') setStatus('synced');
  }
  /* Data from before the team workspace: leave "who" blank instead of crediting whoever uploads it. */
  function markLegacy(x) {
    x.leads.forEach(l => { if (!('addedBy' in l)) l.addedBy = null; if (!('assignedTo' in l)) l.assignedTo = null; (l.interactions || []).forEach(i => { if (!('by' in i)) i.by = null }) });
    x.tasks.forEach(t => { if (!('createdBy' in t)) t.createdBy = null });
  }

  /* ---------- stamping: who did what ---------- */
  function stamp() {
    if (!T.ready || !T.me) return;
    let me = T.me.id;
    for (let l of db.leads) {
      if (!('addedBy' in l)) { l.addedBy = me; if (!('assignedTo' in l)) l.assignedTo = me }
      for (let i of l.interactions || []) if (!('by' in i)) i.by = me;
    }
    for (let t of db.tasks) if (!('createdBy' in t)) t.createdBy = me;
  }

  /* ---------- push local changes ---------- */
  async function push() {
    if (!T.ready) return;
    if (T.pushing) { T.again = true; return }
    T.pushing = true; clearTimeout(T.retry);
    let merged = false;
    try {
      for (let round = 0; round < 6; round++) {
        T.again = false;
        let work = [];
        for (let k of KINDS) {
          let ids = new Set(), up = [];
          for (let x of db[k]) { ids.add(x.id); if (x.draft) continue; let d = norm(k, x), hh = h(stable(d)), b = T.base[k].get(x.id); if (!b || b.h !== hh) up.push({ row: { id: x.id, data: d, version: b ? b.v : null }, hh }) }
          let gone = [...T.base[k].keys()].filter(id => !ids.has(id));
          if (up.length || gone.length) work.push({ k, up, gone });
        }
        let wsUp = WS_FIELDS.map(f => [f, db[f] === undefined ? null : db[f]]).filter(([f, v]) => T.base.ws.get(f) !== hashOf(v) && !(v === null && !T.base.ws.has(f)));
        if (!work.length && !wsUp.length) break;
        setStatus('saving');
        for (let { k, up, gone } of work) {
          for (let i = 0; i < up.length; i += 200) {
            let chunk = up.slice(i, i + 200), { data: res, error } = await sb.rpc('save_records', { p_kind: k, p_rows: chunk.map(c => c.row) });
            if (error) throw error;
            res.forEach((r, j) => {
              let { row, hh } = chunk[j]; T.meta[k].set(r.id, { by: r.updated_by, at: r.updated_at });
              if (r.ok) { T.base[k].set(r.id, { h: hh, v: r.version }); T.obj[k].set(r.id, row.data); return }
              /* Someone saved this record first: merge their copy with ours and send again next round. */
              let local = db[k].find(x => x.id === r.id); if (!local) return;
              if (r.version == null) { T.base[k].delete(r.id); T.obj[k].delete(r.id); T.again = true; return }
              if (!r.deleted) replaceInPlace(local, merge3(T.obj[k].get(r.id), norm(k, local), r.data));
              T.base[k].set(r.id, { h: r.deleted ? '' : hashRec(k, r.data), v: r.version }); if (!r.deleted) T.obj[k].set(r.id, r.data);
              merged = T.again = true;
            });
          }
          if (gone.length) { let { error } = await sb.from(k).update({ deleted: true }).in('id', gone); if (error) throw error; gone.forEach(id => { T.base[k].delete(id); T.obj[k].delete(id) }) }
        }
        if (wsUp.length) { let { error } = await sb.from('workspace').upsert(wsUp.map(([key, value]) => ({ key, value }))); if (error) throw error; wsUp.forEach(([f, v]) => T.base.ws.set(f, hashOf(v))) }
        if (merged) { writeLocal(); rerender() }
        saveBase();
        if (!T.again) break;
      }
      setStatus('synced');
    } catch (e) {
      console.warn('LeadMate sync failed', e);
      if (/jwt/i.test(e?.message || '')) await sb.auth.refreshSession().catch(() => { });
      setStatus('offline'); T.retry = setTimeout(push, 8000);
    } finally { T.pushing = false; if (T.again) queuePush() }
  }
  let pt = null; const queuePush = () => { clearTimeout(pt); pt = setTimeout(push, 350) };

  /* ---------- live changes from teammates ---------- */
  function subscribe() {
    let ch = sb.channel('leadmate-data');
    for (let k of KINDS) ch.on('postgres_changes', { event: '*', schema: 'public', table: k }, p => p.new?.id && remote(k, p.new));
    ch.on('postgres_changes', { event: '*', schema: 'public', table: 'workspace' }, p => p.new?.key && remote('ws', p.new));
    ch.on('postgres_changes', { event: '*', schema: 'public', table: 'profiles' }, p => { if (p.new?.id) { T.people.set(p.new.id, p.new); if (p.new.id === T.me.id) T.me = p.new; rerender() } });
    ch.subscribe(s => { if (s === 'SUBSCRIBED' && T.wasDown) { T.wasDown = false; resync() } if (s === 'CHANNEL_ERROR' || s === 'TIMED_OUT' || s === 'CLOSED') T.wasDown = true });

    let pres = sb.channel('leadmate-presence', { config: { presence: { key: T.me.id } } });
    pres.on('presence', { event: 'sync' }, () => {
      let st = pres.presenceState(); T.online = {};
      for (let [uid, metas] of Object.entries(st)) { let m = metas[metas.length - 1]; T.online[uid] = { uid, name: nameOf(uid) || m.name, leadId: m.leadId || null } }
      paintBar(); paintCallers();
    });
    pres.subscribe(s => { if (s === 'SUBSCRIBED') { T.pres = pres; trackCall(true) } });
    setInterval(() => trackCall(false), 1500);
    window.addEventListener('online', () => { push(); resync() });
    document.addEventListener('visibilitychange', () => { if (!document.hidden) resync() });
  }
  /* After being offline or in the background, catch up on anything missed. */
  let lastResync = 0;
  async function resync() {
    if (!T.ready || Date.now() - lastResync < 20000) return; lastResync = Date.now();
    try {
      let since = new Date(Date.now() - 36e5 * 24 * 3).toISOString();  // recent changes are enough: older ones were already seen live or on load
      for (let k of KINDS) { let { data, error } = await sb.from(k).select(COLS).gt('updated_at', since); if (error) throw error; data.forEach(r => remote(k, r)) }
      let { data } = await sb.from('workspace').select('key,value'); (data || []).forEach(r => remote('ws', r));
    } catch { }
  }
  function remote(k, row) {
    if (sheetOpen()) { T.queue.push([k, row]); return }
    applyRemote(k, row); writeLocal(); saveBase(); rerender(k === 'ws');
  }
  function applyRemote(k, row) {
    if (k === 'ws') {
      let b = T.base.ws.get(row.key);
      if (b === undefined || hashOf(db[row.key] ?? null) === b) { if (row.value === null) delete db[row.key]; else db[row.key] = clone(row.value) }
      T.base.ws.set(row.key, hashOf(row.value)); return;
    }
    T.meta[k].set(row.id, { by: row.updated_by, at: row.updated_at });
    let b = T.base[k].get(row.id), local = db[k].find(x => x.id === row.id);
    if (b && row.version != null && b.v >= row.version) return;                    // our own save echoing back, or older news
    let dirty = local && (!b || b.h !== hashRec(k, local));
    if (row.deleted) {
      T.base[k].delete(row.id); T.obj[k].delete(row.id);
      if (local && !dirty) db[k] = db[k].filter(x => x.id !== row.id);               // an edited record survives and is saved again
      return;
    }
    if (local && dirty && b) replaceInPlace(local, merge3(T.obj[k].get(row.id), norm(k, local), row.data));
    else if (local && !dirty) replaceInPlace(local, row.data);
    else if (!local) { if (k === 'leads') db.leads.unshift(clone(row.data)); else db.tasks.push(clone(row.data)) }
    T.base[k].set(row.id, { h: hashRec(k, row.data), v: row.version }); T.obj[k].set(row.id, row.data);
    if (local && dirty) queuePush();
  }
  function flushQueue() {
    if (!T.queue.length) return;
    let q = T.queue; T.queue = []; q.forEach(([k, r]) => applyRemote(k, r)); writeLocal(); saveBase(); rerender(q.some(([k]) => k === 'ws'));
  }

  /* ---------- who is on a call ---------- */
  function trackCall(force) {
    if (!T.pres) return;
    let leadId = sheetOpen() && window.activeInteractionLead || null;
    if (!force && leadId === T.myCall) return;
    let was = T.myCall; T.myCall = leadId;
    T.pres.track({ name: T.me.display_name, leadId, at: Date.now() });
    if (leadId && leadId !== was) { let o = callersOf(leadId); if (o.length) toast(`${o.join(' and ')} ${o.length > 1 ? 'are' : 'is'} already on a call with this lead.`) }
  }
  const callersOf = leadId => Object.values(T.online).filter(p => p.leadId === leadId && p.uid !== T.me.id).map(p => p.name.split(' ')[0]);
  function paintCallers() { if (!sheetOpen()) rerender() }

  /* ---------- UI hooks used by app.js ---------- */
  const isMine = l => !!l && l.assignedTo === T.me?.id;
  window.teamUI = {
    isMine,
    showTask(t) {
      if (!T.me || T.view === 'team') return true;
      if (!t.leadId) return !t.createdBy || t.createdBy === T.me.id;   // personal to-dos stay personal
      let l = lead(t.leadId); return !l || !l.assignedTo || l.assignedTo === T.me.id;
    },
    callBadge(leadId) { let o = leadId ? callersOf(leadId) : []; return o.length ? `<span class="on-call-badge">📞 ${esc(o.join(', '))} on call</span>` : '' },
    leadMeta(l) {
      let bits = [], m = T.meta.leads.get(l.id);
      if (l.assignedTo) bits.push(l.assignedTo === T.me?.id ? 'Yours' : firstName(l.assignedTo)); else bits.push('Unassigned');
      if (m?.by) bits.push(`updated by ${m.by === T.me?.id ? 'you' : firstName(m.by)} ${ago(m.at)}`);
      return `<span class="team-meta">${esc(bits.join(' · '))}</span>${this.callBadge(l.id)}`;
    },
    byLine(x) { return x && x.by ? ` · ${esc(x.by === T.me?.id ? 'you' : firstName(x.by))}` : '' },
    get active() { return !!T.me },
    get myFirstName() { return T.me ? T.me.display_name.split(' ')[0] : '' }
  };

  function installUI() {
    if (T.ui) return; T.ui = true;
    /* top bar: sync state + who is online */
    let bar = document.createElement('div'); bar.id = 'teamBar'; bar.className = 'team-bar';
    $('.topbar').insertBefore(bar, $('#globalAdd'));
    /* Today: Mine / Team */
    let seg = document.createElement('div'); seg.className = 'team-seg'; seg.id = 'teamView';
    seg.innerHTML = `<button type="button" data-v="mine">My work</button><button type="button" data-v="team">Whole team</button>`;
    $('#taskSummary').before(seg);
    const paintSeg = () => $$('#teamView button').forEach(b => b.classList.toggle('active', b.dataset.v === T.view));
    seg.onclick = e => { let v = e.target.dataset?.v; if (!v) return; T.view = v; localStorage.setItem(VIEW_KEY, v); paintSeg(); render() }; paintSeg();
    /* People: "Mine" chip */
    let chip = document.createElement('button'); chip.className = 'chip'; chip.dataset.leadFilter = 'mine'; chip.textContent = 'Assigned to me';
    $('.chip[data-lead-filter="active"]').after(chip);
    chip.onclick = () => { $$('.chip').forEach(x => x.classList.remove('active')); chip.classList.add('active'); window.lf = 'mine'; render() };
    /* Settings: team card, and remove whole-database actions that would wipe everyone's data */
    let card = document.createElement('section'); card.className = 'settings-card'; card.id = 'teamCard';
    $('#settingsView .page-title').after(card); paintTeamCard();
    let danger = $('#clearData')?.closest('.two-buttons'); if (danger) danger.remove();
    let dataCard = $('#exportData')?.closest('.settings-card'); if (dataCard) dataCard.querySelector('p').textContent = 'Your team’s leads live in the shared workspace and sync to everyone automatically. Export keeps a personal backup file; Import adds or updates leads from a backup without removing anything.';
    let how = [...$$('#settingsView .settings-card.subtle')].pop(); if (how) how.querySelector('p').textContent = 'Everything syncs to your team workspace as you save. If you go offline, changes wait on this device and send when you are back. Overdue tasks stay in Today until completed or rescheduled.';
    $('.nav[data-view="settingsView"]').addEventListener('click', loadActivity);
    window.addEventListener('beforeunload', e => { if (T.status === 'saving' || T.status === 'offline') { push(); e.preventDefault(); e.returnValue = '' } });
  }
  function paintTeamCard() {
    let c = $('#teamCard'); if (!c) return;
    let people = [...T.people.values()].filter(p => p.active);
    c.innerHTML = `<h2>Team</h2><p>Signed in as <b>${esc(T.me.display_name)}</b> (${esc(T.me.username)})${T.me.is_admin ? ' · admin' : ''}.</p>
      <div class="field"><label for="teamName">Your name shown to the team</label><input id="teamName" value="${esc(T.me.display_name)}" maxlength="40"></div>
      <div class="two-buttons"><button class="secondary" id="teamSaveName">Save name</button><button class="secondary" id="teamSignOut">Sign out</button></div>
      <h3 class="settings-sub">Change your password</h3><div class="field"><input id="teamPass" type="password" autocomplete="new-password" placeholder="New password (8+ characters)"></div><button class="secondary" id="teamSavePass">Change password</button>
      <h3 class="settings-sub">Members</h3><p>${people.map(p => esc(p.display_name)).join(', ')}</p>
      <h3 class="settings-sub">Recent activity</h3><div id="teamActivity" class="activity-list"><p class="muted">Loading…</p></div>`;
    $('#teamSaveName').onclick = async () => {
      let v = $('#teamName').value.trim(); if (!v) return;
      let { error } = await sb.from('profiles').update({ display_name: v }).eq('id', T.me.id);
      if (error) { toast('Could not save your name.'); return } T.me.display_name = v; T.people.set(T.me.id, { ...T.me }); T.pres?.track({ name: v, leadId: T.myCall, at: Date.now() }); paintTeamCard(); paintBar(); toast('Name saved.');
    };
    $('#teamSignOut').onclick = signOut;
    $('#teamSavePass').onclick = async () => {
      let v = $('#teamPass').value; if (v.length < 8) { toast('Use at least 8 characters.'); return }
      let { error } = await sb.auth.updateUser({ password: v });
      if (error) { toast(/same/i.test(error.message) ? 'That is already your password.' : 'Could not change password: ' + error.message); return }
      $('#teamPass').value = ''; toast('Password changed.');
    };
  }
  async function loadActivity() {
    let box = $('#teamActivity'); if (!box) return;
    let { data, error } = await sb.from('activity').select('at,user_id,kind,action,summary,record_id').order('at', { ascending: false }).limit(40);
    if (error) { box.innerHTML = '<p class="muted">Could not load activity.</p>'; return }
    let kind = { lead: 'lead', task: 'task', workspace: 'settings:' };
    box.innerHTML = data.length ? data.map(a => `<div class="activity-row"><span class="team-face sm">${esc(initials(nameOf(a.user_id) || '?'))}</span><span><b>${esc(a.user_id === T.me.id ? 'You' : nameOf(a.user_id))}</b> ${esc(a.action)} ${esc(kind[a.kind] || a.kind)}${a.summary ? ` <i>${esc(a.summary)}</i>` : ''}<small>${esc(ago(a.at))}</small></span></div>`).join('') : '<p class="muted">Nothing yet.</p>';
  }
  async function signOut() {
    await push();
    if (T.status === 'offline' && !confirm('Some changes have not reached the team workspace yet and will be lost if you sign out now. Sign out anyway?')) return;
    if (!confirm('Sign out? LeadMate’s copy of the team data is removed from this device.')) return;
    try { [KEY, OLD, BASE_KEY].forEach(k => localStorage.removeItem(k)) } catch { }
    clearFlow();
    await sb.auth.signOut(); location.reload();
  }

  /* ---------- wrap app.js functions ---------- */
  window.teamSync = { beforeSave: stamp, afterSave: queuePush };
  const _close = closeSheet; closeSheet = function (...a) { let r = _close.apply(this, a); flushQueue(); trackCall(false); return r };
  /* Profile sheet: assignment + who last changed it + live call warning. */
  const _profile = profile; profile = function (i, ...a) {
    let r = _profile.call(this, i, ...a), l = lead(i);
    if (!T.me || !l || !sheetOpen()) return r;
    let st = $('#profileStatus')?.closest('.field'); if (!st) return r;
    let f = document.createElement('div'); f.className = 'field';
    let opts = [`<option value="">Unassigned</option>`, ...[...T.people.values()].filter(p => p.active || p.id === l.assignedTo).map(p => `<option value="${p.id}" ${p.id === l.assignedTo ? 'selected' : ''}>${esc(p.display_name)}${p.id === T.me.id ? ' (you)' : ''}</option>`)];
    let m = T.meta.leads.get(l.id), who = [l.addedBy ? `Added by ${nameOf(l.addedBy)}` : '', m?.by ? `last updated by ${nameOf(m.by)} ${ago(m.at)}` : ''].filter(Boolean).join(' · ');
    f.innerHTML = `<label>Assigned to</label><select id="profileAssign">${opts.join('')}</select>${who ? `<p class="team-meta" style="margin:6px 0 0">${esc(who)}</p>` : ''}${window.teamUI.callBadge(l.id)}`;
    st.after(f);
    $('#profileAssign').onchange = e => { l.assignedTo = e.target.value || null; save(); render(); toast(e.target.value ? `Assigned to ${nameOf(e.target.value)}.` : 'Unassigned.') };
    return r;
  };
  /* Import in team mode adds/updates records instead of replacing everyone's data. */
  importData = function (f) {
    let rd = new FileReader();
    rd.onload = () => {
      try {
        let x = normalizeDb(JSON.parse(rd.result)); if (!x) throw 0;
        if (!confirm(`Add or update ${x.leads.length} leads and ${x.tasks.length} tasks from this backup in the team workspace? Nothing is deleted.`)) return;
        markLegacy(x);
        for (let k of KINDS) { let byId = new Map(db[k].map(r => [r.id, r])); for (let r of x[k]) { let cur = byId.get(r.id); if (cur) replaceInPlace(cur, r); else db[k].push(r) } }
        save(); render(); renderDemos(); renderClients(); toast('Backup merged into the team workspace.');
      } catch { toast('Invalid LeadMate backup.') }
    };
    rd.readAsText(f);
  };

  sb.auth.onAuthStateChange(ev => { if (ev === 'SIGNED_OUT' && T.me) location.reload() });
  start();
})();
