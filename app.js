const KEY='leadmate-v2',OLD='leadmate-v1',$=s=>document.querySelector(s),$$=s=>[...document.querySelectorAll(s)];
const day=(d=new Date())=>{d=new Date(d);d.setMinutes(d.getMinutes()-d.getTimezoneOffset());return d.toISOString().slice(0,10)};let today=()=>day();const add=n=>{let d=new Date(`${today()}T12:00:00`);d.setDate(d.getDate()+n);return day(d)},id=()=>crypto.randomUUID(),esc=s=>(s==null||s===false?'':String(s)).replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#039;'}[c]));
/* Today + n months, clamped to the month's last day (Jan 31 + 1 → Feb 28/29, not Mar 3). */
const addMonths=n=>{let d=new Date(`${today()}T12:00:00`),dd=d.getDate();d.setDate(1);d.setMonth(d.getMonth()+n);d.setDate(Math.min(dd,new Date(d.getFullYear(),d.getMonth()+1,0).getDate()));return day(d)};
/* The caller's first name in call scripts: whoever is signed in to the team workspace. */
const callerName=()=>window.teamUI?.myFirstName||'Kanishk';
const blank=()=>({version:2,context:'',scripts:{},leads:[],tasks:[]});
/* Repairs a stored or restored database so every lead/task has the fields the app relies on. Returns null if it is not a LeadMate file. */
function normalizeDb(x){if(!x||!Array.isArray(x.leads)||!Array.isArray(x.tasks))return null;x.version=2;x.leads=x.leads.filter(x=>x?.id).map(x=>({...x,name:String(x.name||'Unnamed'),contact:String(x.contact||''),interactions:Array.isArray(x.interactions)?x.interactions:[],converted:!!x.converted,dnc:!!x.dnc,noReply:!!x.noReply}));x.tasks=x.tasks.filter(x=>x?.id).map(x=>({...x,date:/^\d{4}-\d{2}-\d{2}$/.test(x.date||'')?x.date:today(),done:!!x.done,archived:!!x.archived}));return x}
/* A contact still marked draft at startup was being added when the tab closed (e.g. the phone switched to the dialer): keep it. */
let db=(()=>{try{let d=normalizeDb(JSON.parse(localStorage.getItem(KEY)||localStorage.getItem(OLD)||'null'))||blank();d.leads.forEach(l=>delete l.draft);return d}catch{return blank()}})();today=()=>/^\d{4}-\d{2}-\d{2}$/.test(db.developerDate||'')?db.developerDate:day();
/* Several tabs can have LeadMate open. Before writing, merge in whatever another tab saved since this
   tab last loaded or saved: per lead/task, a local change wins, otherwise the other tab's copy is used. */
const TOP_FIELDS=['context','scripts','settings','templates','developerDate'];
let lastWritten=(()=>{try{return localStorage.getItem(KEY)}catch{return null}})(),syncBase=null;
function snapshotDb(){syncBase={leads:new Map(db.leads.map(x=>[x.id,JSON.stringify(x)])),tasks:new Map(db.tasks.map(x=>[x.id,JSON.stringify(x)])),top:Object.fromEntries(TOP_FIELDS.map(f=>[f,JSON.stringify(db[f])]))}}
function mergeFromStorage(){let raw;try{raw=localStorage.getItem(KEY)}catch{return false}if(!raw||raw===lastWritten||!syncBase)return false;let other;try{other=normalizeDb(JSON.parse(raw))}catch{return false}if(!other)return false;
  for(let k of ['leads','tasks']){let mine=new Map(db[k].map(x=>[x.id,x])),base=syncBase[k],out=[],fresh=[];
    for(let o of other[k]){let m=mine.get(o.id);if(m){if(JSON.stringify(m)===base.get(o.id)){for(let p of Object.keys(m))delete m[p];Object.assign(m,o)}out.push(m);mine.delete(o.id)}else if(!base.has(o.id))out.push(o)}/* missing here but known before: deleted in this tab */
    for(let [id,m] of mine)if(!base.has(id)||JSON.stringify(m)!==base.get(id))fresh.push(m);/* unchanged here and missing there: deleted in the other tab */
    db[k]=k==='leads'?[...fresh,...out]:[...out,...fresh]}
  TOP_FIELDS.forEach(f=>{if(JSON.stringify(db[f])===syncBase.top[f]){if(other[f]===undefined)delete db[f];else db[f]=other[f]}});return true}
const save=()=>{try{window.teamSync?.beforeSave();let merged=mergeFromStorage();lastWritten=JSON.stringify(db);localStorage.setItem(KEY,lastWritten);snapshotDb();window.teamSync?.afterSave();if(merged)setTimeout(()=>{render();renderDemos();renderClients()},0)}catch{toast('Saving failed. Export a backup now.')}},lead=i=>db.leads.find(x=>x.id===i),active=l=>!!l&&isOpenStatus(lmStatus(l)),done=(t,r='completed')=>{t.done=true;t.closedReason=r;t.completedAt=new Date().toISOString()};
snapshotDb();
function toast(s){$('#toast').textContent=s;$('#toast').classList.add('show');clearTimeout(window._toastTimer);window._toastTimer=setTimeout(()=>$('#toast').classList.remove('show'),2400)}
/* Editable call scripts: every SAY block becomes a textarea. Edits are stored per original script
   (the doctor's name is swapped for {name}) and reused on every later call. */
function decodeHtml(s){let d=document.createElement('textarea');d.innerHTML=s;return d.value}
function scriptKey(t){let h=0;for(let c of t)h=(h*31+c.charCodeAt(0))|0;return 'say:'+(h>>>0).toString(36)}
function scriptName(){let l=lead(window.activeInteractionLead),n=l?.name&&l.name!=='Unnamed lead'?l.name.replace(/^Dr\.?\s*/i,''):'';return n.length>=3?n:''}
function sheet(h){let nm=scriptName(),norm=t=>nm?t.split(nm).join('{name}'):t,fill=t=>nm?t.split('{name}').join(nm):t;db.scripts=db.scripts&&typeof db.scripts==='object'?db.scripts:{};$('#sheetContent').innerHTML=h.replace(/<p class="notice">(?:<b>SAY<\/b><br>|SAY:\s*)([\s\S]*?)<\/p>/gi,(m,raw)=>{let base=norm(decodeHtml(raw.replace(/<br\s*\/?>/gi,'\n').replace(/<[^>]*>/g,'')).trim()),key=scriptKey(base),text=typeof db.scripts[key]==='string'?db.scripts[key]:base;return `<div class="notice"><b>SAY</b><br><textarea class="inline-script" data-say-editor data-key="${key}">${esc(fill(text))}</textarea></div>`});$('#modalBackdrop').classList.add('open');$('#sheet').classList.add('open');$$('[data-say-editor]').forEach(x=>{x.oninput=()=>{db.scripts[x.dataset.key]=norm(x.value);save()}})}function closeSheet(){$('#modalBackdrop').classList.remove('open');$('#sheet').classList.remove('open');clearFlow();purgeDrafts();refreshFromOtherTab()}
/* Unfinished call and message forms are saved as you go, so if the tab is closed mid-call (the phone
   switching to the dialer, say) the next start offers to resume. Saving the interaction or cancelling clears it. */
const FLOW_KEY='leadmate-flow';
function persistFlow(kind,leadId,state){if(!state)return;try{localStorage.setItem(FLOW_KEY,JSON.stringify({kind,leadId,state,textTomorrow:!!window._textTomorrow,at:Date.now()}))}catch{}}
function clearFlow(){window._flowSave=null;try{localStorage.removeItem(FLOW_KEY)}catch{}}
['input','change','click'].forEach(ev=>document.addEventListener(ev,()=>{if(window._flowSave)setTimeout(()=>window._flowSave?.(),0)}));
/* Snapshot of the open form: the chosen option in every option row, plus every named field. */
function formState(){let f=$('#sheetContent form');if(!f)return null;return {opts:Object.fromEntries($$('#sheetContent .option-row[id]').map(r=>[r.id,r.querySelector('.selected')?.dataset.v]).filter(x=>x[1]!=null)),fields:Object.fromEntries([...f.elements].filter(e=>e.name).map(e=>[e.name,e.value]))}}
/* Re-click saved options in page order (each click can reveal more rows), then refill the fields. */
function applyFormState(st){if(!st)return;let applied=new Set(),again=true;while(again){again=false;$$('#sheetContent .option-row[id]').forEach(r=>{if(applied.has(r.id)||!(r.id in st.opts))return;applied.add(r.id);let b=[...r.querySelectorAll('.option')].find(x=>x.dataset.v===st.opts[r.id]);if(b){b.click();again=true}})}let f=$('#sheetContent form');if(f)Object.entries(st.fields||{}).forEach(([k,v])=>{let e=f.elements[k];if(!e)return;if(e instanceof RadioNodeList)[...e].forEach(x=>x.value=v);else e.value=v})}
function offerResume(){let f;try{f=JSON.parse(localStorage.getItem(FLOW_KEY)||'null')}catch{}if(!f)return;let l=lead(f.leadId);if(!l||Date.now()-f.at>2*864e5){clearFlow();return}let label={cold:'cold call',booked:'booked call',follow:'follow-up call',conv:'message log'}[f.kind]||'interaction';sheet(`<h2>Unfinished ${esc(label)}</h2><p class="intro">${esc(l.name)} · last edited ${esc(new Date(f.at).toLocaleString([],{weekday:'short',hour:'2-digit',minute:'2-digit'}))}. Your answers so far were saved.</p><div class="sheet-footer"><button class="secondary" id="flowDiscard">Discard</button><button class="primary" id="flowResume">Resume</button></div>`);$('#flowDiscard').onclick=()=>closeSheet();$('#flowResume').onclick=()=>resumeFlow(f)}
function resumeFlow(f){let run={cold:lmCold,booked:lmBooked,follow:lmFollowForm,conv:logConversation}[f.kind];if(!run||!lead(f.leadId)){closeSheet();return}run(f.leadId,f.state);if(f.textTomorrow){window._textTomorrow=true;paintTextTomorrow()}}
/* Pick up another tab's saves; while a form is open, wait until it closes so it isn't pulled out from under you. */
function refreshFromOtherTab(){if($('#sheet').classList.contains('open')||!mergeFromStorage())return;lastWritten=localStorage.getItem(KEY);snapshotDb();render();renderDemos();renderClients();renderTextingSettings();if($('#developerDate'))$('#developerDate').value=db.developerDate||''}
window.addEventListener('storage',e=>{if(e.key!==KEY)return;if($('#sheet').classList.contains('open'))toast('LeadMate was updated in another tab. Changes are combined when you save or close this.');else refreshFromOtherTab()});
/* Coming back to the app (e.g. the next morning): redraw so Today and due demo feedback calls are current. */
document.addEventListener('visibilitychange',()=>{if(!document.hidden&&!$('#sheet').classList.contains('open'))render()});$('#modalBackdrop').onclick=closeSheet;
const autoChoiceIds=new Set(['bcOpening','bcSetup','bcContent','bcPlanning','bookedAvailable','bookedSetup','bookedContent','bookedPlanning','ccGood','ccInterested','ccSetup','ccContent','ccPlanning']);
function reschedule(i){let t=db.tasks.find(x=>x.id===i);sheet(`<h2>Reschedule</h2><form id="rs" class="form-grid"><div class="field"><label>New date</label><input id="rd" type="date" min="${today()}" value="${t.date<today()?today():t.date}" required></div><div class="field"><label>Time (optional)</label><input id="rt" type="time" value="${esc(t.time||'')}"></div><div class="field"><label>Reason</label><input id="rr" placeholder="Optional"></div><div class="sheet-footer"><button type="button" class="secondary" onclick="openTask('${i}')">Cancel</button><button class="primary">Save</button></div></form>`);$('#rs').onsubmit=e=>{e.preventDefault();let d=$('#rd').value;if(!d||d<today()){toast('Choose today or a future date.');return}t.date=d;t.time=$('#rt').value;t.rescheduleReason=$('#rr').value;let l=lead(t.leadId);if(l&&t.type==='call')l.nextAction={date:t.date,time:t.time};save();closeSheet();render();toast('Task rescheduled.')}}
function addGeneral(){sheet(`<h2>Personal to-do</h2><form id="g" class="form-grid"><div class="field"><label>What?</label><input name="title" required autofocus></div><div class="field"><label>When?</label><input name="date" type="date" min="${today()}" value="${today()}" required></div><div class="field"><label>Notes</label><textarea name="note"></textarea></div><div class="sheet-footer"><button type="button" class="secondary" onclick="closeSheet()">Cancel</button><button class="primary">Add</button></div></form>`);$('#g').onsubmit=e=>{e.preventDefault();let x=new FormData(e.target);db.tasks.push({id:id(),type:'general',title:x.get('title'),note:x.get('note'),date:x.get('date'),done:false});save();closeSheet();render()}}
/* Daily AI brief: copy a prompt with today's due calls/texts, paste the AI's JSON back, review, apply. */
function promptTasks(){return dueTasks().filter(t=>['call','text'].includes(t.type)&&active(lead(t.leadId)))}
function buildPrompt(ts){let data=ts.map(t=>{let l=lead(t.leadId);return{task_id:t.id,current_task:t.type,purpose:t.type==='text'&&t.template?templateLabels()[t.template]||'':'',due:t.date,name:l.name,status:lmLabel(leadStatus(l)),interest:l.interest||'',specialty:l.specialty||'',location:l.location||'',remember:l.memory||'',history:l.interactions.map(i=>`${i.date} ${i.type||i.kind||'interaction'}${i.outcome?` (${i.outcome})`:''}: ${i.summary||''}`)}});return `You are helping me prepare today's sales follow-ups. Today is ${today()}.\n\nBusiness context:\n${db.context||'(none provided)'}\n\nFor each task below, decide whether a call or a text is the better next step, then prepare it.\nRules:\n- Use only facts from the history and notes. Do not invent details.\n- Texts: short (under 60 words), warm, plain language, ready to send as-is.\n- Calls: a short factual brief and one clear goal for the call.\n\nReturn ONLY a JSON array (no markdown, no commentary), one object per task, keeping task_id exactly as given:\n[{"task_id":"exact id","recommended_channel":"call or text","exact_message":"ready-to-send text, or empty for a call","pre_call_brief":"short factual brief","call_goal":"one clear goal","next_best_action":"short action"}]\n\nTASKS:\n${JSON.stringify(data,null,2)}`}
function showPromptSheet(p,note){sheet(`<h2>Daily AI prompt</h2><p class="intro">${esc(note)}</p><div class="field"><label>Prompt</label><textarea id="promptText" readonly style="min-height:260px">${esc(p)}</textarea></div><div class="sheet-footer"><button class="secondary" onclick="closeSheet()">Close</button><button class="primary" onclick="aiJsonSheet()">Paste AI JSON</button></div>`);let x=$('#promptText');x.focus();x.select()}
function copyPrompt(ts=promptTasks()){if(!ts.length){toast('No calls or texts are due today.');return}let p=buildPrompt(ts),fallback=()=>showPromptSheet(p,'Copying was blocked, so the prompt is selected below. Copy it, paste it into your AI, then paste the JSON reply back here.');try{navigator.clipboard.writeText(p).then(()=>toast(`Prompt copied for ${ts.length} task${ts.length===1?'':'s'}. Paste the AI’s JSON when ready.`)).catch(fallback)}catch{fallback()}}
/* Accepts what chat AIs actually return: code fences, a sentence before/after, or {"tasks":[...]}. */
function parseAiJson(text){let s=String(text||'').trim().replace(/^```(?:json)?\s*/i,'').replace(/```\s*$/,'').trim(),tryParse=x=>{try{return JSON.parse(x)}catch{return undefined}},v=tryParse(s);if(v===undefined){let a=s.indexOf('['),b=s.lastIndexOf(']');if(a>=0&&b>a)v=tryParse(s.slice(a,b+1))}if(v===undefined){let a=s.indexOf('{'),b=s.lastIndexOf('}');if(a>=0&&b>a)v=tryParse(s.slice(a,b+1))}if(v&&!Array.isArray(v)&&typeof v==='object'){let arr=Object.values(v).find(Array.isArray);v=arr||(v.task_id?[v]:undefined)}return Array.isArray(v)?v:null}
function aiJsonSheet(){sheet(`<h2>Apply AI guidance</h2><p class="intro">Paste the AI’s reply. Only tasks from today’s prompt are updated, and nothing is sent automatically.</p><div class="field"><label>AI reply (JSON)</label><textarea id="json" style="min-height:180px" placeholder='[{"task_id":"…","recommended_channel":"text", …}]'></textarea></div><div class="sheet-footer"><button class="secondary" onclick="closeSheet()">Cancel</button><button class="primary" id="review">Review</button></div>`);
  $('#review').onclick=()=>{let a=parseAiJson($('#json').value);if(!a){toast('Could not find a JSON array in that reply.');return}let allowed=new Set(promptTasks().map(t=>t.id)),ch=x=>String(x?.recommended_channel||'').trim().toLowerCase(),changes=a.filter(x=>x&&allowed.has(String(x.task_id||'').trim())&&['call','text'].includes(ch(x))).map(x=>({...x,task_id:String(x.task_id).trim(),recommended_channel:ch(x)})),skipped=a.length-changes.length;if(!changes.length){toast('None of those task IDs are due today. Copy a fresh prompt first.');return}
    sheet(`<h2>Review guidance</h2><p class="intro">${changes.length} task${changes.length===1?'':'s'} will be updated${skipped?` · ${skipped} item${skipped===1?'':'s'} ignored (unknown or finished task)`:''}.</p>${changes.map(x=>{let t=db.tasks.find(t=>t.id===x.task_id),l=lead(t.leadId),body=x.recommended_channel==='text'?(x.exact_message||'(no message — the default check-in text will be used)'):[x.pre_call_brief,x.call_goal&&`Goal: ${x.call_goal}`].filter(Boolean).join('\n');return `<div class="notice"><b>${esc(l.name)} · ${t.type===x.recommended_channel?esc(x.recommended_channel):`${esc(t.type)} → ${esc(x.recommended_channel)}`}</b><br>${esc(body).replace(/\n/g,'<br>')}${x.next_best_action?`<br><i>Next: ${esc(x.next_best_action)}</i>`:''}</div>`}).join('')}<div class="sheet-footer"><button class="secondary" onclick="aiJsonSheet()">Back</button><button class="primary" id="apply">Apply</button></div>`);
    $('#apply').onclick=()=>{changes.forEach(x=>{let t=db.tasks.find(t=>t.id===x.task_id&&!t.done),l=t&&lead(t.leadId);if(!l)return;t.ai={exact_message:String(x.exact_message||''),pre_call_brief:String(x.pre_call_brief||''),call_goal:String(x.call_goal||''),next_best_action:String(x.next_best_action||'')};if(t.type!==x.recommended_channel){t.type=x.recommended_channel;t.title=`${t.type==='text'?'Text':'Call'} ${l.name}`;t.textLogged=false}});db.tasks.filter(t=>t.type==='ai_review'&&!t.done&&t.date<=today()).forEach(t=>done(t,'ai-applied'));save();closeSheet();render();toast(`AI guidance applied to ${changes.length} task${changes.length===1?'':'s'}.`)}}}
function exportData(){let a=document.createElement('a');a.href=URL.createObjectURL(new Blob([JSON.stringify(db,null,2)],{type:'application/json'}));a.download=`leadmate-backup-${today()}.json`;a.click();try{localStorage.setItem('leadmate-last-backup',new Date().toISOString())}catch{}render();setTimeout(()=>URL.revokeObjectURL(a.href),500)}function importData(f){let r=new FileReader();r.onload=()=>{try{let x=JSON.parse(r.result);if(!Array.isArray(x.leads)||!Array.isArray(x.tasks))throw 0;if(!confirm(`Replace all data on this device with this backup (${x.leads.length} leads, ${x.tasks.length} tasks)? Export first if you want to keep what you have.`))return;if(db.developerDate)x.developerDate=db.developerDate;else delete x.developerDate;localStorage.setItem(KEY,JSON.stringify(x));location.reload()}catch{toast('Invalid LeadMate backup.')}};r.readAsText(f)}
$('#globalAdd').onclick=newLead;$('#newLead').onclick=newLead;$('#addGeneral').onclick=addGeneral;$('#copyDailyPrompt').onclick=()=>copyPrompt();$('#pasteAiJson').onclick=aiJsonSheet;$('#saveContext').onclick=()=>{db.context=$('#businessContext').value;save();toast('Business context saved.')};$('#exportData').onclick=exportData;$('#importData').onchange=e=>{if(e.target.files[0])importData(e.target.files[0]);e.target.value=''};$$('.nav').forEach(b=>b.onclick=()=>{$$('.nav').forEach(x=>x.classList.remove('active'));b.classList.add('active');$$('.view').forEach(x=>x.classList.remove('active'));$('#'+b.dataset.view).classList.add('active')});$$('.tab').forEach(b=>b.onclick=()=>{$$('.tab').forEach(x=>x.classList.remove('active'));b.classList.add('active');window.tf=b.dataset.filter;render()});$$('.chip').forEach(b=>b.onclick=()=>{$$('.chip').forEach(x=>x.classList.remove('active'));b.classList.add('active');window.lf=b.dataset.leadFilter;render()});$('#leadSearch').oninput=render;

$('#loadDemo').onclick=()=>{if(confirm('Replace your current data with detailed demo data? Export first if you want to keep it.'))loadDetailedDemo()};

/* Interaction recording redesign */
function lmStatus(l){return l.status||(l.converted?'paid':l.dnc?'do-not-call':l.noReply?'follow-up':'new')}
function lmLabel(s){return ({new:'Active lead',active:'Active lead',demo:'Demo',paid:'Paying','follow-up':'Follow up',followup:'Follow up','not-interested':'Not interested','no-response':'No response','do-not-call':'Do not call','cant-afford':'Can’t afford'}[s]||'Active lead')}
/* Statuses where outreach has stopped. Leads in these never get new follow-ups. */
function isClosedStatus(s){return ['not-interested','do-not-call','cant-afford'].includes(s)}
function isOpenStatus(s){return !isClosedStatus(s)&&s!=='paid'}
function lmContact(l){return [l.phone,l.contact&&/^\+?[\d\s()-]{7,}$/.test(l.contact)?l.contact:'',l.instagram,l.contact?.startsWith('@')?l.contact:'',l.email,l.contact?.includes('@')&&!l.contact.startsWith('@')?l.contact:''].filter((v,i,a)=>v&&a.indexOf(v)===i).join(' · ')||'No contact details'}
function lmFind(q){q=q.trim().toLowerCase();return q?db.leads.filter(l=>`${l.name} ${l.phone||''} ${l.instagram||''} ${l.email||''} ${l.contact||''}`.toLowerCase().includes(q)):[]}
/* sel: index of the option selected at start; -1 for none, so the user has to choose. */
function lmOpts(v,n,sel=0){return `<div class="option-row" id="${n}">${v.map((x,i)=>`<button type="button" class="option${i===sel?' selected':''}" data-v="${esc(x)}">${esc(x)}</button>`).join('')}</div>`}
function lmPick(n){return $(n)?.querySelector('.selected')?.dataset.v}
function lmBind(n,cb){$(n).onclick=e=>{let b=e.target.closest('.option');if(!b)return;$(n).querySelectorAll('.option').forEach(x=>x.classList.remove('selected'));b.classList.add('selected');cb?.(b.dataset.v);if(autoChoiceIds.has(n.slice(1))){let next=$(n).closest('.sheet')?.querySelector('.sheet-footer .primary');if(next){next.hidden=true;setTimeout(()=>next.click(),0)}}}}
function newLead(){sheet(`<h2>New interaction</h2><p class="intro">Who do you want to interact with?</p><div class="field"><label>Search name, phone, Instagram or email</label><input id="lmSearch" autofocus placeholder="Dr name, phone, @handle, email"></div><div id="lmMatches"></div><div class="sheet-footer"><button class="secondary" onclick="closeSheet()">Cancel</button><button class="primary" id="lmNew">New contact</button></div>`);$('#lmSearch').oninput=()=>{let a=lmFind($('#lmSearch').value);$('#lmMatches').innerHTML=a.length?`<p class="muted">Existing contacts</p>${a.map(l=>`<button class="option" style="width:100%;text-align:left;margin-top:7px" onclick="lmExisting('${l.id}')"><b>${esc(l.name)}</b><br>${esc(lmContact(l))} · ${esc(lmLabel(lmStatus(l)))}</button>`).join('')}`:$('#lmSearch').value?'<p class="muted">No match found. Create a new contact.</p>':''};$('#lmNew').onclick=()=>lmCreate($('#lmSearch').value)}
function lmExisting(i){let l=lead(i),h=l.interactions.slice(-3).reverse().map(x=>`<div class="notice"><b>${esc(x.date)} · ${esc(x.type||x.kind||'Interaction')}</b><br>${esc(x.summary||x.outcome||'Recorded')}</div>`).join('')||'<p class="muted">No prior interactions.</p>';sheet(`<h2>${esc(l.name)}</h2><p class="intro">${esc(lmContact(l))}</p><div class="notice"><b>Status: ${esc(lmLabel(lmStatus(l)))}</b><br>Last interaction: ${esc(l.interactions.at(-1)?.date||'None')}<br>${l.nextAction?`Next action: ${esc(l.nextAction.date)}`:'No scheduled action'}</div><h3>Previous interactions</h3>${h}<div class="sheet-footer"><button class="secondary" onclick="profile('${i}')">View profile</button><button class="primary" onclick="lmStart('${i}')">Continue</button></div>`)}
function lmCreate(seed=''){let phone=/^\+?[\d\s()-]{7,}$/.test(seed),ig=seed.startsWith('@'),email=seed.includes('@')&&!ig;sheet(`<h2>New contact</h2><p class="intro">Add any details you have. One identifier is enough.</p><form id="lmCreate" class="form-grid"><div class="field"><label>Name</label><input name="name" value="${!phone&&!ig&&!email?esc(seed):''}"></div><div class="field"><label>Phone number</label><input name="phone" value="${phone?esc(seed):''}"></div><div class="field"><label>Instagram handle</label><input name="instagram" value="${ig?esc(seed):''}"></div><div class="field"><label>Email</label><input name="email" value="${email?esc(seed):''}"></div><div class="sheet-footer"><button type="button" class="secondary" onclick="newLead()">Back</button><button class="primary">Continue</button></div></form>`);$('#lmCreate').onsubmit=e=>{e.preventDefault();let x=Object.fromEntries(new FormData(e.target));if(!x.name&&!x.phone&&!x.instagram&&!x.email){toast('Add at least one identifier.');return}let d=findDuplicate(x);if(d){toast(`${d.name} already has these details.`);lmExisting(d.id);return}/* Saved now, but a draft until the first interaction is saved: Cancel removes it, a closed tab keeps it. */let l={id:id(),name:x.name.trim()||'Unnamed lead',phone:x.phone.trim(),instagram:x.instagram.trim(),email:x.email.trim(),contact:x.phone.trim()||x.instagram.trim()||x.email.trim(),interactions:[],status:'new',draft:true};db.leads.unshift(l);save();lmType(l.id,true)}}
/* Same person? Phones compare by digits (with country code), handles without "@", emails case-insensitively. */
function contactKey(k,v){v=String(v||'').trim().toLowerCase();if(!v)return '';if(k==='phone')return phoneDigits({phone:v});if(k==='instagram')return v.replace(/^@/,'');return v}
function ownContact(l,k){let c=l.contact||'';return l[k]||(k==='phone'&&/^\+?[\d\s()-]{7,}$/.test(c)?c:k==='instagram'&&c.startsWith('@')?c:k==='email'&&c.includes('@')&&!c.startsWith('@')?c:'')}
function findDuplicate(x,exceptId){return db.leads.find(l=>l.id!==exceptId&&['phone','instagram','email'].some(k=>{let a=contactKey(k,x[k]);return !!a&&a===contactKey(k,ownContact(l,k))}))}
function purgeDrafts(){let n=db.leads.length;db.leads=db.leads.filter(l=>!l.draft||l.interactions.length);if(db.leads.length!==n){db.tasks=db.tasks.filter(t=>!t.leadId||lead(t.leadId));save();render()}}
function lmStart(i){let l=lead(i);if(!l)return;if(lmStatus(l)==='do-not-call'&&!confirm(`${l.name} is marked Do not call. Record a call anyway?`))return;let p=l.phone||(/^\+?[\d\s()-]{7,}$/.test(l.contact||'')?l.contact:''),begin=()=>l.interactions.length?lmBasic(i,'Follow-up Call'):lmType(i,false);if(p){begin();return}sheet(`<h2>Phone number not recorded</h2><p class="intro">Add the number if you have it. You may continue without one.</p><div class="field"><label>Phone number</label><input id="lmPhone" inputmode="tel"></div><div class="sheet-footer"><button class="secondary" id="lmSkip">Continue without</button><button class="primary" id="lmSavePhone">Save & continue</button></div>`);$('#lmSkip').onclick=begin;$('#lmSavePhone').onclick=()=>{l.phone=$('#lmPhone').value.trim();l.contact=l.phone||l.contact;save();begin()}}
/* One scheduled call per lead: a new callback replaces any other open call task for that lead. */
function lmSchedule(i,date,time){let l=lead(i);db.tasks.filter(t=>t.leadId===i&&!t.done&&t.type==='call'&&!t.demoFeedback).forEach(t=>done(t,'rescheduled'));let t={id:id(),leadId:i,type:'call',done:false,date,time:time||'',title:`Follow up with ${l.name}`};db.tasks.push(t);if(!l.status||['new','active','no-response'].includes(l.status)){l.status='follow-up';l.noReply=false}l.nextAction={date,time:time||''};return t}
function lmClose(i,spare){db.tasks.filter(t=>t.leadId===i&&!t.done&&!t.renewal&&t.id!==spare).forEach(t=>done(t,'closed'))}
/* Talking to a closed lead reopens it as Follow up, unless they closed it again on this call. */
function reopenAfterTalk(l,outcome){if(isClosedStatus(lmStatus(l))&&!['Not interested','Do not contact',"Can't afford"].includes(outcome)){l.status='follow-up';l.noReply=false;l.dnc=false}}

/* Detailed follow-up call format */
/* Latest recorded answer under any of the given keys (cold calls save "location", booked calls "city"). */
function lmRecorded(l,key,fallback){let keys=[].concat(key);for(let x of [...l.interactions].reverse())for(let k of keys){let v=x.data?.[k];if(v!==undefined&&v!==null&&v!=='')return v}return fallback||'Not recorded'}
function lmFollowSummary(l){let specialty=lmRecorded(l,'specialty',l.specialty),location=lmRecorded(l,['location','city'],l.location),setup=lmRecorded(l,'setup'),content=lmRecorded(l,'content'),plan=lmRecorded(l,'planning'),last=l.interactions.at(-1);let s=`${l.name} practices ${specialty==='Not recorded'?'(specialty not recorded)':specialty}${location==='Not recorded'?'':` in ${location}`}. `;if(setup!=='Not recorded')s+=`Own online setup: ${setup}. `;if(content!=='Not recorded')s+=`Creates content: ${content}. `;if(plan!=='Not recorded')s+=`Plans to create content: ${plan}. `;s+=`Previous outcome: ${last?.outcome||'Not recorded'}.`;return s}
function lmFollowInfo(l){let rows=[['Phone',l.phone||(/^\+?[\d\s()-]{7,}$/.test(l.contact||'')?l.contact:'')],['Instagram',l.instagram||((l.contact||'').startsWith('@')?l.contact:'')],['Specialty',lmRecorded(l,'specialty',l.specialty)],['Practice location',lmRecorded(l,['location','city'],l.location)],['Online setup',lmRecorded(l,'setup')],['Creates content',lmRecorded(l,'content')],['Plans content',lmRecorded(l,'planning')],['Content duration',lmRecorded(l,'duration',l.contentProfile?.duration)],['Followers',lmRecorded(l,'followers')],['Product interest',l.interest||'Not recorded'],['Sales status',lmLabel(lmStatus(l))]];return `<div class="notice"><b>Doctor information</b><br>${rows.map(r=>`${esc(r[0])}: ${esc(r[1]||'Not recorded')}`).join('<br>')}</div>`}
function lmFollowHistory(l){return l.interactions.slice().reverse().map((x,n)=>`<details class="notice" ${n===0?'open':''}><summary><b>${esc(x.date)} · ${esc(x.type||x.kind||'Interaction')} · ${esc(x.outcome||'No outcome')}</b></summary><br><b>Answers / notes</b><br>${esc(x.summary||x.data?.notes||'Not recorded')}<br>${x.data?Object.entries(x.data).filter(([k,v])=>v&&k!=='notes').map(([k,v])=>`${esc(k)}: ${esc(v)}`).join('<br>'):''}${x.nextAction?`<br>Next action: ${esc(x.nextAction.date||x.nextAction)}`:''}</details>`).join('')||'<p class="muted">No previous interactions.</p>'}
function lmFollowIntro(i){let l=lead(i),previous=l.interactions.slice().reverse().find(x=>x.data?.notes||x.summary);sheet(`<h2>Follow-up call</h2><p class="intro">Review the recorded information before starting a new call record.</p>${lmFollowInfo(l)}<div class="notice"><b>Previous interaction summary</b><br>${esc(lmFollowSummary(l))}</div>${previous?`<div class="notice"><b>Previous notes (read only)</b><br>${esc(previous.data?.notes||previous.summary||'Not recorded')}</div>`:''}<h3>Previous interactions</h3>${lmFollowHistory(l)}<div class="sheet-footer"><button class="secondary" onclick="profile('${i}')">Back</button><button class="primary" onclick="lmFollowForm('${i}')">Start Follow-up Call</button></div>`)}
function lmFollowExtra(v){let e=$('#lmFollowExtra');if(!e)return;if(v==='Wants to pay')e.innerHTML=`<div class="field"><label>Product</label><input name="product"></div><div class="field"><label>Quoted price</label><input name="quotedPrice"></div><div class="field"><label>Payment link sent?</label>${lmOpts(['Yes','No'],'lmPaymentLink',1)}</div><div class="field"><label>Payment status</label>${lmOpts(['Pending','Paid','Not sent'],'lmPaymentStatus')}</div><div class="field"><label>Next action</label><input name="nextAction"></div>`;else if(v==='Wants a demo')e.innerHTML=`<div class="field"><label>Product to demonstrate</label><input name="product"></div><div class="field"><label>Demo date and time</label><input name="demoDate" type="datetime-local"></div><div class="field"><label>Demo status</label>${lmOpts(['To schedule','Scheduled','Completed'],'lmDemoStatus')}</div><div class="field"><label>Next action</label><input name="nextAction"></div>`;else if(v==='Will let you know')e.innerHTML=`<div class="field"><label>Reason for delaying</label><textarea name="delayReason"></textarea></div><div class="field"><label>Agreed to future contact?</label>${lmOpts(['Yes','No'],'lmFutureContact')}</div><div class="field" id="lmFutureDate"><label>Next follow-up date</label><input name="callbackDate" type="date" min="${today()}"></div>`;else if(v==='Asked to call later')e.innerHTML=`<div class="field"><label>When should we call again?</label>${lmOpts(['Did not give a date','Specific date','In one week','Next month'],'lmWhen')}</div><div id="lmWhenDate"></div><div class="field"><label>Next action if no date was given</label>${lmOpts(['Occasional follow-up list','No action'],'lmNoDateAction')}</div>`;else if(v==='Not interested')e.innerHTML='<div class="field"><label>Why is the doctor not interested?</label><textarea name="reason"></textarea></div><div class="field"><label>Relevant product</label><input name="product" placeholder="e.g. Online OPD"></div>';else if(v==='Other')e.innerHTML='<div class="field"><label>Outcome details</label><textarea name="otherOutcome"></textarea></div><div class="field"><label>Next action</label><input name="nextAction"></div>';else e.innerHTML='';['#lmPaymentLink','#lmPaymentStatus','#lmDemoStatus','#lmNoDateAction'].forEach(n=>{if($(n))lmBind(n)});if(v==='Will let you know'){lmBind('#lmFutureContact',a=>$('#lmFutureDate').hidden=a!=='Yes')}if(v==='Asked to call later'){lmBind('#lmWhen',a=>{$('#lmWhenDate').innerHTML=a==='Specific date'||a==='Next month'?`<div class="field"><label>Callback date and time</label><input name="callbackDate" type="date" min="${today()}" value="${a==='Next month'?addMonths(1):''}"><input name="callbackTime" type="time"></div>`:''})}}
function lmFollowForm(i,saved){let l=lead(i);sheet(`<h2>Record follow-up call</h2><p class="intro">No script — record only what happened.</p><form id="lmFollowForm" class="form-grid"><div class="field"><label>Call connected?</label>${lmOpts(['Yes','No'],'lmConnected')}</div><div id="lmConnectedNo" hidden><div class="field"><label>Call outcome</label>${lmOpts(['No answer','Busy','Switched off / unreachable','Invalid number','Other'],'lmNoConnectOutcome')}</div><div class="field" id="lmNoConnectOther" hidden><label>What happened?</label><textarea name="noConnectDetails"></textarea></div><div class="field"><label>Retry / next action</label>${lmOpts(['Retry tomorrow','Retry in one week','Choose a date','No action'],'lmRetry')}</div><div id="lmRetryDate"></div></div><div id="lmConnectedYes"><div class="field"><label>Could you speak to the doctor?</label>${lmOpts(['Yes','No'],'lmSpeak')}</div><div id="lmCannotSpeak" hidden><div class="field"><label>Reason</label><textarea name="speakReason"></textarea></div><div class="field"><label>Next action</label>${lmOpts(['Call in one week','Choose a date','No action'],'lmSpeakNext')}</div><div id="lmSpeakDate"></div></div><div id="lmConversation"><div class="field"><label>Outcome of the call</label>${lmOpts(['Will let you know','Wants a demo','Wants to pay','Asked to call later','Not interested',"Can't afford",'Do not contact','Other'],'lmFollowOutcome',-1)}</div><div id="lmFollowExtra"></div></div></div><div class="field"><label>Additional Notes</label><textarea name="notes" placeholder="Requirements, objections, preferences, or context"></textarea></div><div class="sheet-footer"><button type="button" class="secondary" onclick="lmFollowIntro('${i}')">Back to history</button><button class="primary">Save Interaction</button></div></form>`);let connected=v=>{$('#lmConnectedNo').hidden=v==='Yes';$('#lmConnectedYes').hidden=v!=='Yes'};lmBind('#lmConnected',connected);lmBind('#lmNoConnectOutcome',v=>{$('#lmNoConnectOther').hidden=v!=='Other';if(v==='Invalid number'){$('#lmRetry').querySelectorAll('.option').forEach(b=>b.classList.toggle('selected',b.dataset.v==='No action'));$('#lmRetryDate').innerHTML=''}});lmBind('#lmRetry',v=>$('#lmRetryDate').innerHTML=v==='Choose a date'?`<div class="field"><label>Retry date and time</label><input name="retryDate" type="date" min="${today()}"><input name="retryTime" type="time"></div>`:'');let speak=v=>{$('#lmCannotSpeak').hidden=v==='Yes';$('#lmConversation').hidden=v!=='Yes'};lmBind('#lmSpeak',speak);lmBind('#lmSpeakNext',v=>$('#lmSpeakDate').innerHTML=v==='Choose a date'?`<div class="field"><label>Callback date and time</label><input name="callbackDate" type="date" min="${today()}"><input name="callbackTime" type="time"></div>`:'');lmBind('#lmFollowOutcome',lmFollowExtra);lmFollowExtra('');$('#lmFollowForm').onsubmit=e=>{e.preventDefault();let d=Object.fromEntries(new FormData(e.target)),connected=lmPick('#lmConnected'),spoke=connected==='Yes'?lmPick('#lmSpeak'):'No',outcome=connected==='No'?lmPick('#lmNoConnectOutcome'):spoke==='No'?'Could not speak to doctor':lmPick('#lmFollowOutcome');if(!outcome){toast('Choose the outcome of the call.');return}if(outcome==='Not interested'&&!(d.reason||'').trim()){toast('Please record why they are not interested.');return}if(connected==='No'&&outcome==='Other'){if(!(d.noConnectDetails||'').trim()){toast('Please describe what happened.');return}d.otherOutcome=d.noConnectDetails}else if(outcome==='Other'&&!(d.otherOutcome||'').trim()){toast('Please describe the outcome.');return}d.connected=connected;d.spokeToDoctor=spoke;d.outcome=outcome;d.paymentLinkSent=lmPick('#lmPaymentLink');d.paymentStatus=lmPick('#lmPaymentStatus');d.demoStatus=lmPick('#lmDemoStatus');d.futureContact=lmPick('#lmFutureContact');d.when=lmPick('#lmWhen');d.retry=lmPick('#lmRetry');d.speakNext=lmPick('#lmSpeakNext');d.noDateAction=lmPick('#lmNoDateAction');lmSaveFollow(i,d)};if(saved)applyFormState(saved);window._flowSave=()=>persistFlow('follow',i,formState())}
function lmSaveFollow(i,d){let l=lead(i),o=d.outcome,callback='',time='';
  if(d.retry==='Choose a date'&&d.connected==='No'&&!d.retryDate){toast('Please choose the retry date.');return}
  if(d.speakNext==='Choose a date'&&d.spokeToDoctor==='No'&&d.connected==='Yes'&&!d.callbackDate){toast('Please choose the callback date.');return}
  if(o==='Asked to call later'&&['Specific date','Next month'].includes(d.when)&&!d.callbackDate){toast('Please choose the callback date.');return}
  if(d.connected==='No'){if(d.retry==='Retry tomorrow')callback=add(1);if(d.retry==='Retry in one week')callback=add(7);if(d.retry==='Choose a date'){callback=d.retryDate;time=d.retryTime||''}}
  else if(d.spokeToDoctor==='No'){if(d.speakNext==='Call in one week')callback=add(7);if(d.speakNext==='Choose a date'){callback=d.callbackDate;time=d.callbackTime||''}}
  else{if(o==='Will let you know'&&d.futureContact==='Yes')callback=d.callbackDate||'';if(o==='Asked to call later'){if(d.when==='In one week')callback=add(7);else if(['Specific date','Next month'].includes(d.when)){callback=d.callbackDate;time=d.callbackTime||''}else if(d.noDateAction==='Occasional follow-up list')callback=add(30)}}
  let demo=o==='Wants a demo'&&d.demoDate?new Date(d.demoDate):null;if(demo&&isNaN(demo))demo=null;
  let next=callback?{date:callback,time}:demo?{date:day(demo),time:demo.toTimeString().slice(0,5)}:null;
  l.interactions.push({id:id(),date:today(),type:'Follow-up Call',summary:d.notes||d.reason||d.otherOutcome||o,outcome:o,data:d,nextAction:next});
  if((d.connected==='Yes'&&d.spokeToDoctor==='Yes')||(callback&&lmStatus(l)!=='do-not-call'))reopenAfterTalk(l,o);
  if(o==='Wants a demo'){l.status='demo';l.demoStatus='active'}
  else if(o==='Wants to pay'&&d.paymentStatus==='Paid'){l.status='paid';l.converted=true;lmClose(i)}
  else if(o==='Not interested')l.status='not-interested';
  else if(o==="Can't afford")l.status='cant-afford';
  else if(o==='Do not contact'){l.status='do-not-call';l.dnc=true;lmClose(i)}
  if(callback)lmSchedule(i,callback,time);
  if(demo)scheduleDemo(i,day(demo),demo.toTimeString().slice(0,5),d.product||'');
  let noAction=(d.connected==='No'&&d.retry==='No action')||(d.connected==='Yes'&&d.spokeToDoctor==='No'&&d.speakNext==='No action')||(o==='Will let you know'&&d.futureContact==='No')||(o==='Asked to call later'&&d.when==='Did not give a date'&&d.noDateAction==='No action')||o==='Invalid number';
  afterCall(i,{noAction,missed:d.connected==='No'&&['No answer','Busy','Switched off / unreachable'].includes(o)});save();render();showInteractionReview(i)}


/* Cold-call live conversation guide. */
function lmCold(i,saved){let l=lead(i),s={step:'opening',good:'',interested:'',location:'',specialty:'',setup:'',content:'',duration:'',followers:'',planning:'',contentMateShared:false,outcome:'',notes:'',callbackChoice:'Doctor did not give a date',callbackDate:'',callbackTime:'',reason:'',product:'',paymentStatus:'Pending',demoDetails:'',demoStatus:'',demoDate:'',otherOutcome:'',nextAction:''},back={callback:'opening',opd:'opening',interest:'opd',location:'interest',specialty:'location',setup:'specialty',content:'setup',duration:'content',followers:'duration',planning:'content',contentmate:'planning',offline:'planning',outcome:'followers'};
 const nav=x=>{s.step=x;draw()}, picked=(n,v)=>{if(!v||!$(n))return;$(n).querySelectorAll('.option').forEach(x=>x.classList.toggle('selected',x.dataset.v===v))}, notes=()=>`<div class="field"><label>Additional Notes</label><textarea id="ccNotes" placeholder="Requirements, objections, preferences, or context">${esc(s.notes)}</textarea></div>`, field=(label,key)=>`<div class="field"><label>${label}</label><input id="ccField" data-key="${key}" value="${esc(s[key]||'')}"></div>`, footer=(label,canBack=true)=>`<div class="sheet-footer">${canBack?'<button class="secondary" id="ccBack">Back</button>':`<button class="secondary" onclick="profile('${i}')">Cancel</button>`}<button class="primary" id="ccNext">${label}</button></div>`;
 function keep(){let n=$('#ccNotes'),f=$('#ccField'),d=$('#ccDate'),t=$('#ccTime'),dm=$('#ccDemoDate');if(n)s.notes=n.value;if(f)s[f.dataset.key]=f.value;if(d)s.callbackDate=d.value;if(t)s.callbackTime=t.value;if(dm)s.demoDate=dm.value}
 function screen(body,label,run,canBack=true){sheet(`<h2>Cold call</h2>${body}${notes()}${footer(label,canBack)}`);$('#ccNotes').oninput=e=>s.notes=e.target.value;$('#ccNext').onclick=()=>{keep();run()};let b=$('#ccBack');if(b)b.onclick=()=>{keep();nav(back[s.step]||'opening')}}
 function callbackOptions(){return `<div class="field"><label>Callback timing</label>${lmOpts(['Specific date and time','In one week','Next month','Doctor did not give a date'],'ccCallback')}</div><div id="ccDateWrap"></div>`}
 function callbackWire(){lmBind('#ccCallback',v=>{s.callbackChoice=v;$('#ccDateWrap').innerHTML=v==='Specific date and time'?`<div class="field"><label>Date and time</label><input id="ccDate" type="date" min="${today()}" value="${esc(s.callbackDate)}"><input id="ccTime" type="time" value="${esc(s.callbackTime)}"></div>`:''});picked('#ccCallback',s.callbackChoice)}
 function outcomeFields(){let o=s.outcome;if(o==='Not interested')return field('Reason','reason');if(o==='Wants to pay')return `<div class="field"><label>Product</label><input id="ccProduct" value="${esc(s.product)}"></div><div class="field"><label>Payment status</label>${lmOpts(['Pending','Paid','Not paid'],'ccPayment')}</div>`;if(o==='Wants a demo')return `<div class="field"><label>Demo details</label><textarea id="ccDemo">${esc(s.demoDetails)}</textarea></div><div class="field"><label>Demo date and time (optional)</label><input id="ccDemoDate" type="datetime-local" value="${esc(s.demoDate)}"></div><div class="field"><label>Demo status</label>${lmOpts(['To schedule','Scheduled','Completed'],'ccDemoStatus')}</div>`;if(o==='Asked to call later')return callbackOptions();if(o==='Will let me know.')return field('Agreed next action','nextAction');if(o==='Other')return field('Outcome','otherOutcome');return ''}
 function ccSave(){keep();let later=s.good==='No'||s.outcome==='Asked to call later';if(later&&s.callbackChoice==='Specific date and time'&&!s.callbackDate){toast('Please record the callback date.');return}let callback='';if(['No','Asked to call later'].includes(s.good==='No'?'No':s.outcome)){if(s.callbackChoice==='Specific date and time')callback=s.callbackDate;else if(s.callbackChoice==='In one week')callback=add(7);else if(s.callbackChoice==='Next month')callback=addMonths(1)}let outcome=s.good==='No'?'Asked to call later':s.outcome,lx=lead(i),data={...s,callbackDate:callback,callbackTime:s.callbackTime};lx.location=s.location||lx.location;lx.specialty=s.specialty||lx.specialty;lx.interactions.push({id:id(),date:today(),type:'Cold Call',summary:s.notes||s.reason||outcome||'Cold call recorded',outcome,data,nextAction:callback?{date:callback,time:s.callbackTime}:null});reopenAfterTalk(lx,outcome);if(outcome==='Wants a demo')lx.status='demo';else if(outcome==='Wants to pay'&&s.paymentStatus==='Paid'){lx.status='paid';lmClose(i)}else if(outcome==='Not interested')lx.status='not-interested';else if(outcome==='Do not contact'){lx.status='do-not-call';lmClose(i)}if(outcome==='Wants a demo')lx.demoStatus='active';if(callback)lmSchedule(i,callback,s.callbackTime);let dd=outcome==='Wants a demo'&&s.demoDate?new Date(s.demoDate):null;if(dd&&!isNaN(dd))scheduleDemo(i,day(dd),dd.toTimeString().slice(0,5),s.product||'');afterCall(i);save();render();profile(i);toast('Cold call saved.')}
 function draw(){if(s.step==='opening'){let script=l.enquiry?'“Hello, Doctor. '+callerName()+' this side from MedCortico. We received your query about setting up an Online OPD. Is this a good time to talk about it?”':'“Hello, Doctor. '+callerName()+' this side from MedCortico. Is this a good time to talk about Online OPD?”';screen(`<p class="notice">SAY: ${script}</p><div class="field"><label>Is this a good time to talk?</label>${lmOpts(['Yes','No'],'ccGood')}</div>`,'Continue',()=>nav(lmPick('#ccGood')==='Yes'?'opd':'callback'),false);lmBind('#ccGood',v=>s.good=v);picked('#ccGood',s.good);return}if(s.step==='callback'){screen(`<p class="notice">SAY: “No problem, Doctor. When would be a good time to call you back?”</p>${callbackOptions()}`,'Save interaction',ccSave);callbackWire();return}if(s.step==='opd'){screen(`<p class="notice">SAY: “Okay, Doctor. We basically set up Online OPDs for doctors. It gives you an online address where patients can visit, view your available slots and book appointments. Depending on the setup, patients can also make payments and access teleconsultations.”</p>`,'Continue',()=>nav('interest'));return}if(s.step==='interest'){screen(`<p class="notice">ASK: “Are you interested in setting up an Online OPD?”</p><div class="field">${lmOpts(['Yes','No'],'ccInterested')}</div>`,'Continue',()=>{s.interested=lmPick('#ccInterested');nav(s.interested==='Yes'?'location':'outcome')});lmBind('#ccInterested',v=>s.interested=v);picked('#ccInterested',s.interested);return}if(s.step==='location'){screen(`<p class="notice">ASK: “Where do you currently practice, Doctor?”</p>${field('Practice location','location')}`,'Continue',()=>{if(!s.location.trim())return toast('Please record the answer.');nav('specialty')});return}if(s.step==='specialty'){screen(`<p class="notice">ASK: “What do you practice, Doctor?”</p>${field('Specialty','specialty')}`,'Continue',()=>{if(!s.specialty.trim())return toast('Please record the answer.');nav('setup')});return}if(s.step==='setup'){screen(`<p class="notice">ASK: “Do you have your own setup?”</p><div class="field">${lmOpts(['Yes','No'],'ccSetup')}</div>`,'Continue',()=>{s.setup=lmPick('#ccSetup');nav('content')});lmBind('#ccSetup',v=>s.setup=v);picked('#ccSetup',s.setup);return}if(s.step==='content'){screen(`<p class="notice">ASK: “Do you also make content?”</p><div class="field">${lmOpts(['Yes','No'],'ccContent')}</div>`,'Continue',()=>{s.content=lmPick('#ccContent');nav(s.content==='Yes'?'duration':'planning')});lmBind('#ccContent',v=>s.content=v);picked('#ccContent',s.content);return}if(s.step==='duration'){screen(`<p class="notice">ASK: “How long have you been creating content?”</p>${field('Content creation duration','duration')}`,'Continue',()=>{if(!s.duration.trim())return toast('Please record the answer.');nav('followers')});return}if(s.step==='followers'){screen(`<p class="notice">ASK: “How many followers do you have?”</p>${field('Follower count','followers')}`,'Continue',()=>{if(!s.followers.trim())return toast('Please record the answer.');nav('outcome')});return}if(s.step==='planning'){screen(`<p class="notice">ASK: “Are you planning to start creating content?”</p><div class="field">${lmOpts(['Yes','No'],'ccPlanning')}</div>`,'Continue',()=>{s.planning=lmPick('#ccPlanning');nav(s.planning==='Yes'?'contentmate':'offline')});lmBind('#ccPlanning',v=>s.planning=v);picked('#ccPlanning',s.planning);return}if(s.step==='contentmate'){screen(`<p class="notice">SAY: “Great, Doctor. We also have ContentMate, which may be useful when you start creating content. I'll share the link with you.”</p><button type="button" class="option ${s.contentMateShared?'selected':''}" id="ccShared">${s.contentMateShared?'ContentMate link shared':'Mark ContentMate link as shared'}</button>`,'Continue',()=>nav('outcome'));$('#ccShared').onclick=()=>{s.contentMateShared=!s.contentMateShared;draw()};return}if(s.step==='offline'){screen(`<p class="notice">SAY: “Understood, Doctor. We can also help with the digital setup of your offline clinic.”</p>`,'Continue',()=>nav('outcome'));return}if(s.step==='outcome'){back.outcome=s.interested==='No'?'interest':s.content==='Yes'?'followers':s.planning==='Yes'?'contentmate':'offline';screen(`<div class="field"><label>Call outcome</label>${lmOpts(['Will let me know.','Not interested','Wants to pay','Wants a demo','Asked to call later','Do not contact','Other'],'ccOutcome')}</div><div id="ccOutcomeFields"></div>`,'Save interaction',()=>{if(s.outcome==='Not interested'&&!s.reason.trim())return toast('Please record the reason.');ccSave()});let show=v=>{s.outcome=v;$('#ccOutcomeFields').innerHTML=outcomeFields();if(v==='Wants to pay'){$('#ccProduct').oninput=e=>s.product=e.target.value;lmBind('#ccPayment',a=>s.paymentStatus=a);picked('#ccPayment',s.paymentStatus)}if(v==='Wants a demo'){$('#ccDemo').oninput=e=>s.demoDetails=e.target.value;lmBind('#ccDemoStatus',a=>s.demoStatus=a);picked('#ccDemoStatus',s.demoStatus)}if(v==='Asked to call later')callbackWire()};lmBind('#ccOutcome',show);show(s.outcome||'Will let me know.');picked('#ccOutcome',s.outcome);return}}
 if(saved?.s)Object.assign(s,saved.s);window._flowSave=()=>{keep();persistFlow('cold',i,{s})};
 draw()
}
function lmBasic(i,type){if(type==='Follow-up Call'){lmFollowIntro(i);return}if(type==='Cold Call'){lmCold(i);return}}



/* Authoritative Booked Call workflow. Kept last so legacy prototypes above cannot
   override this live, one-question-at-a-time implementation. */
function lmBooked(i,saved){
  const l=lead(i), named=!!l?.name&&!['Unnamed lead','Unnamed'].includes(l.name), doctorName=named?l.name.replace(/^Dr\.?\s*/i,''):'-';
  /* How to address them: "Dr. X" only if the saved name has it; "Doctor" when there is no name. */
  const greetName=named?(/^Dr\.?\s/i.test(l.name)?`Dr. ${doctorName}`:l.name):'Doctor';
  const s={step:'opening',available:'',specialty:'',city:'',setup:'',content:'',duration:'',followers:'',planning:'',contentMateLinkShared:false,outcome:'',reason:'',product:'',paymentStatus:'Pending',demoDetails:'',demoStatus:'To schedule',demoDate:'',callbackWhen:'No date given',callbackDate:'',callbackTime:'',otherOutcome:'',notes:''};
  const trail=[];/* screens visited, so Back always returns to the screen you came from */
  const previous={callback:'opening',specialty:'opening',city:'specialty',setup:'city',noSetupIntro:'setup',content:'noSetupIntro',duration:'content',followers:'duration',conversion:'followers',noContentPlan:'content',contentMate:'noContentPlan',noContentEnd:'noContentPlan',existingContent:'setup',existingDuration:'existingContent',existingFollowers:'existingDuration',existingConversion:'existingFollowers',existingNoContent:'existingContent',outcome:'conversion'};
  const say=text=>`<p class="notice"><b>SAY</b><br>${text}</p>`;
  const ask=(text,body)=>`${say(text)}${body}`;
  const notes=()=>`<div class="field"><label>Additional Notes</label><textarea id="bookedNotes" placeholder="Requirements, objections, preferences, or context">${esc(s.notes)}</textarea></div>`;
  const field=(label,key,placeholder='')=>`<div class="field"><label>${label}</label><input id="bookedField" data-key="${key}" value="${esc(s[key]||'')}" placeholder="${esc(placeholder)}"></div>`;
  const select=(id,value)=>{if(!value||!$(id))return;$(id).querySelectorAll('.option').forEach(b=>b.classList.toggle('selected',b.dataset.v===value))};
  const callbackFields=()=>`<div class="field"><label>When should I call back?</label>${lmOpts(['Today','Tomorrow','Specific date and time','No date given'],'bookedWhen')}</div><div id="bookedCallbackDate"></div>`;
  function keep(){let n=$('#bookedNotes'),f=$('#bookedField'),d=$('#bookedDate'),t=$('#bookedTime');if(n)s.notes=n.value;if(f)s[f.dataset.key]=f.value;if(d)s.callbackDate=d.value;if(t)s.callbackTime=t.value;let p=$('#bookedProduct'),demo=$('#bookedDemo'),dm=$('#bookedDemoDate');if(p)s.product=p.value;if(demo)s.demoDetails=demo.value;if(dm)s.demoDate=dm.value}
  function wireCallback(){lmBind('#bookedWhen',v=>{s.callbackWhen=v;$('#bookedCallbackDate').innerHTML=v==='Today'||v==='Tomorrow'||v==='Specific date and time'?`<div class="field"><label>${v==='Specific date and time'?'Date and time':'Time'}</label>${v==='Specific date and time'?`<input id="bookedDate" type="date" min="${today()}" value="${esc(s.callbackDate)}">`:''}<input id="bookedTime" type="time" value="${esc(s.callbackTime)}"></div>`:''});select('#bookedWhen',s.callbackWhen);if(s.callbackWhen!=='No date given')$('#bookedWhen').querySelector('.selected')?.click()}
  function screen(body,label,next,back=true){sheet(`<h2>Booked call</h2>${body}${notes()}<div class="sheet-footer">${back?'<button class="secondary" id="bookedBack">Back</button>':`<button class="secondary" onclick="profile('${i}')">Cancel</button>`}<button class="primary" id="bookedNext">${label}</button></div>`);$('#bookedNotes').oninput=e=>s.notes=e.target.value;let f=$('#bookedField');if(f)f.oninput=e=>s[e.target.dataset.key]=e.target.value;$('#bookedNext').onclick=()=>{keep();next()};let b=$('#bookedBack');if(b)b.onclick=()=>{keep();go(trail.pop()||'opening',false)}}
  function setInterest(product,patch={}){l.productInterests=l.productInterests||{};l.productInterests[product]={...(l.productInterests[product]||{}),...patch,updatedAt:new Date().toISOString()}}
  function callback(){if(s.callbackWhen==='No date given')return null;if(!s.callbackTime){toast('Please record the time.');return undefined}let date=s.callbackWhen==='Today'?today():s.callbackWhen==='Tomorrow'?add(1):s.callbackDate;if(!date){toast('Please record the date.');return undefined}return {date,time:s.callbackTime}}
  function record(){
    keep(); let cb=null, outcome=s.available==='No'?'Asked to call later':s.outcome;
    if(outcome==='Asked to call later'){cb=callback();if(cb===undefined)return false}
    const product=s.setup==='Yes'?(s.content==='Yes'?'Online OPD':'Clinic webpage / booking'):(s.content==='Yes'?'Online OPD':s.planning==='Yes'?'ContentMate':'Online OPD');
    const data={...s,doctorName,product,callback:cb,consultationConversionsAsked:['conversion','existingConversion'].includes(s.step)||!!s.consultationConversionsAsked};
    l.specialty=s.specialty||l.specialty;l.location=s.city||l.location;
    if(s.duration||s.followers){l.contentProfile={duration:s.duration,followers:s.followers}}
    if(s.planning==='Yes'){setInterest('ContentMate',{status:'prospect',linkShared:s.contentMateLinkShared});}
    if(s.setup==='Yes'&&s.content==='No')setInterest('Clinic webpage / booking',{status:outcome==='Not interested'?'not interested':'interested'});
    if(product==='Online OPD')setInterest('Online OPD',{status:outcome==='Not interested'?'not interested':outcome==='Wants to pay / proceed'?'payment pending':outcome==='Wants a demo'?'demo':outcome||'discussed'});
    if(outcome==='Wants to pay / proceed')setInterest(product,{paymentStatus:s.paymentStatus});
    if(outcome==='Wants a demo')setInterest(product,{demoStatus:s.demoStatus,demoDetails:s.demoDetails});
    reopenAfterTalk(l,outcome);
    if(outcome==='Do not contact'){l.status='do-not-call';l.dnc=true;lmClose(i)}
    else if(outcome==='Wants a demo'){l.status='demo';l.demoStatus='active'}
    else if(outcome==='Wants to pay / proceed'&&s.paymentStatus==='Paid'){l.status='paid';l.converted=true;lmClose(i)}
    else if(outcome==='Not interested')l.status='not-interested';
    if(cb){
      let task=lmSchedule(i,cb.date,cb.time);
      let when=cb.date===today()?'today':cb.date===add(1)?'tomorrow':cb.date;task.title=`Call ${greetName} ${when} at ${cb.time}`;
    }
    l.interactions.push({id:id(),date:today(),type:'Booked Call',summary:s.notes||s.reason||s.otherOutcome||outcome||'Booked call recorded',outcome,data,nextAction:cb?{date:cb.date,time:cb.time}:null});
    let dd=outcome==='Wants a demo'&&s.demoDate?new Date(s.demoDate):null;if(dd&&!isNaN(dd))scheduleDemo(i,day(dd),dd.toTimeString().slice(0,5),product);
    /* Not a fit yet (no online presence): skip the 2-day call and check back after the re-engage delay. */
    let parked=['ContentMate suggested','Not making content'].includes(outcome);
    afterCall(i,{noAction:parked});if(parked&&active(l))queueTemplateText(i,add(Number(db.settings?.reengageDays??90)||90),'reengage',{product:'Online OPD'});return true;
  }
  function finish(){
    if(s.outcome==='Not interested'&&!s.reason.trim()){toast('Please record the reason.');return}
    if(!record())return;
    save();render();profile(i);toast('Booked call saved.')}
  function outcomeView(){
    if(!s.outcome)s.outcome='Will let me know';
    let extras='';
    if(s.outcome==='Not interested')extras=field('Reason','reason','Why are they not interested in this product?');
    if(s.outcome==='Wants to pay / proceed')extras=`${field('Product','product','Online OPD')}<div class="field"><label>Payment status</label>${lmOpts(['Pending','Payment link sent','Paid'],'bookedPayment')}</div>`;
    if(s.outcome==='Wants a demo')extras=`<div class="field"><label>Demo details</label><textarea id="bookedDemo">${esc(s.demoDetails)}</textarea></div><div class="field"><label>Demo date and time (optional)</label><input id="bookedDemoDate" type="datetime-local" value="${esc(s.demoDate)}"></div><div class="field"><label>Demo status</label>${lmOpts(['To schedule','Scheduled','Completed'],'bookedDemoStatus')}</div>`;
    if(s.outcome==='Asked to call later')extras=callbackFields();
    if(s.outcome==='Other')extras=field('Outcome','otherOutcome');
    screen(`<div class="field"><label>Outcome</label>${lmOpts(['Will let me know','Not interested','Wants to pay / proceed','Wants a demo','Asked to call later','Do not contact','Other'],'bookedOutcome')}</div><div id="bookedOutcomeExtra">${extras}</div>`,'Save interaction',finish);
    lmBind('#bookedOutcome',v=>{s.outcome=v;outcomeView()});select('#bookedOutcome',s.outcome||'Will let me know');
    if(s.outcome==='Wants to pay / proceed'){lmBind('#bookedPayment',v=>s.paymentStatus=v);select('#bookedPayment',s.paymentStatus)}
    if(s.outcome==='Wants a demo'){lmBind('#bookedDemoStatus',v=>s.demoStatus=v);select('#bookedDemoStatus',s.demoStatus)}
    if(s.outcome==='Asked to call later')wireCallback();
  }
  function go(step,push=true){if(push&&s.step!==step)trail.push(s.step);s.step=step;
    if(step==='opening'){let opening=`Hi ${esc(greetName)}, ${esc(callerName())} this side. ${l.enquiry?'We got your contact or query from the Online OPD form you filled out on our website. ':' '}Is this a good time to talk?`;screen(ask(opening,`<div class="field"><label>Is this a good time to talk?</label>${lmOpts(['Yes','No','Not interested'],'bookedAvailable')}</div>`),'Continue',()=>{s.available=lmPick('#bookedAvailable');if(s.available==='Not interested'){s.outcome='Not interested';go('outcome')}else go(s.available==='Yes'?'specialty':'callback')},false);lmBind('#bookedAvailable',v=>s.available=v);select('#bookedAvailable',s.available);return}
    if(step==='callback'){screen(ask('Okay, no problem, Doctor. When should I call you back?',callbackFields()),'Save interaction',finish);wireCallback();return}
    if(step==='specialty'){screen(ask('What do you practice, Doctor?',field('Specialty','specialty','Specialty')),'Continue',()=>s.specialty.trim()?go('city'):toast('Please record the specialty.'));return}
    if(step==='city'){screen(ask('Oh, great. Which city do you practice in?',field('City','city','City')),'Continue',()=>s.city.trim()?go('setup'):toast('Please record the city.'));return}
    if(step==='setup'){screen(ask('And do you have your own setup?',`<div class="field">${lmOpts(['Yes','No'],'bookedSetup')}</div>`),'Continue',()=>{s.setup=lmPick('#bookedSetup');go(s.setup==='No'?'noSetupIntro':'existingContent')});lmBind('#bookedSetup',v=>s.setup=v);select('#bookedSetup',s.setup);return}
    if(step==='noSetupIntro'){const compliance=l.serviceNmcVerified?'<br><br>And we do this in an NMC-compliant way.':'';screen(say(`Oh, great. The service that we've built is an Online OPD, with which you essentially get an online address that patients can come to repeatedly to see your available slots, make payments, and do teleconsultations.<br><br>It works especially well if you have an online presence. You must have seen a lot of doctors these days making content. Do you also do that?${compliance}`)+`<div class="field">${lmOpts(['Yes','No'],'bookedContent')}</div>`,'Continue',()=>{s.content=lmPick('#bookedContent');go(s.content==='Yes'?'duration':'noContentPlan')});lmBind('#bookedContent',v=>s.content=v);select('#bookedContent',s.content);return}
    if(step==='content'||step==='existingContent'){screen(ask(step==='existingContent'?'Oh, great. Do you also make content?':'Do you also do that?',`<div class="field">${lmOpts(['Yes','No'],'bookedContent')}</div>`),'Continue',()=>{s.content=lmPick('#bookedContent');go(s.content==='Yes'?(step==='existingContent'?'existingDuration':'duration'):(step==='existingContent'?'existingNoContent':'noContentPlan'))});lmBind('#bookedContent',v=>s.content=v);select('#bookedContent',s.content);return}
    if(step==='duration'||step==='existingDuration'){screen(ask(step==='existingDuration'?'Oh, great! Since how long have you been creating content?':'Great! Since how long have you been creating content?',field('Content creation duration','duration')),'Continue',()=>s.duration.trim()?go(step==='existingDuration'?'existingFollowers':'followers'):toast('Please record the duration.'));return}
    if(step==='followers'||step==='existingFollowers'){screen(ask('And how many followers do you have?',field('Follower count','followers')),'Continue',()=>s.followers.trim()?go(step==='existingFollowers'?'existingConversion':'conversion'):toast('Please record the follower count.'));return}
    if(step==='conversion'||step==='existingConversion'){let text=step==='conversion'?`Great, Doctor. This is exactly where an Online OPD excels. If a patient discovers you at 3 AM, when their intent to consult you is highest, they should be able to book an appointment and pay frictionlessly rather than having to wait for your clinic to open. That's what we help you do. We make the process of converting someone who discovers you online into an actual patient much easier.${l.serviceNmcVerified?'<br><br>And we do this in an NMC-compliant way.':''}<br><br>So, Doctor, is this something you might be interested in? If you'd like, we can set it up for you.`:`This is exactly where we excel. With this, we can help you convert your online followers into actual patients.<br><br>And since you already have an offline setup, we can include a website page for you and an offline booking system for free as part of the offering.<br><br>So, Doctor, is this something you'd be interested in? If you'd like, we can set it up for you, or we can arrange a demo first.`;screen(ask('And do you get any consultation conversions from your content?',say(text)),'Continue',()=>{s.consultationConversionsAsked=true;go('outcome')});return}
    if(step==='noContentPlan'){screen(ask('Are you planning to start creating content?',`<div class="field">${lmOpts(['Yes','No'],'bookedPlanning')}</div>`),'Continue',()=>{s.planning=lmPick('#bookedPlanning');go(s.planning==='Yes'?'contentMate':'noContentEnd')});lmBind('#bookedPlanning',v=>s.planning=v);select('#bookedPlanning',s.planning);return}
    if(step==='contentMate'){screen(say(`Ah, great. So, honestly, an Online OPD might not be the best thing for you right now, and I don't want to sell you any bullshit service that you won't benefit from.<br><br>If you're planning to start creating content, we have another app called ContentMate, which might be useful for you. I'll share that with you. And when you start building your online presence, you can always text me and we can talk about the Online OPD again.`)+`<button type="button" class="option ${s.contentMateLinkShared?'selected':''}" id="bookedShared">${s.contentMateLinkShared?'ContentMate link shared':'Mark ContentMate link as shared'}</button>`,'Save interaction',()=>{s.outcome='ContentMate suggested';finish()});$('#bookedShared').onclick=()=>{s.contentMateLinkShared=!s.contentMateLinkShared;go('contentMate')};return}
    if(step==='noContentEnd'){screen(say(`Understandable, Doctor. If you do consider building an online presence in the future, just let me know. We can have a conversation again whenever it makes sense for you.`),'Save interaction',()=>{s.outcome='Not making content';finish()});return}
    if(step==='existingNoContent'){screen(say(`Oh, so the service works best, honestly, if you're making content, already have an audience, and want to help those people book appointments, pay online, and access teleconsultations.<br><br>But if you're interested, we can also make custom webpages for your clinic and your existing setup, including a booking page, payment portal, and everything needed for that digital setup.<br><br>Would you be interested in that?`),'Continue',()=>go('outcome'));return}
    if(step==='outcome'){outcomeView();return}
  }
  if(saved?.s){Object.assign(s,saved.s);trail.push(...(saved.trail||[]))}
  window._flowSave=()=>{keep();persistFlow('booked',i,{s,trail})};
  go(saved?.s?.step||'opening',false);
}

document.addEventListener('click',e=>{let b=e.target.closest('[data-view]');if(b&&b.dataset.view==='demosView'){syncDemoFeedback();renderDemos()}if(b&&b.dataset.view==='clientsView')renderClients()});


/* WebDAV Integration */
function initWebDAV() {
  if (!window.webdavStorage) return;
  
  const config = webdavStorage.config;
  const enabledToggle = $('#webdavEnabled');
  const autoSyncToggle = $('#webdavAutoSync');
  const settingsDiv = $('#webdavSettings');
  const statusDiv = $('#webdavStatus');
  
  if (!enabledToggle) return;
  
  // Load saved settings
  enabledToggle.checked = config.enabled;
  if ($('#webdavUrl')) $('#webdavUrl').value = config.url || '';
  if ($('#webdavUsername')) $('#webdavUsername').value = config.username || '';
  if ($('#webdavPassword')) $('#webdavPassword').value = config.password || '';
  if (autoSyncToggle) autoSyncToggle.checked = config.autoSync;
  
  if (settingsDiv) {
    settingsDiv.style.display = config.enabled ? 'block' : 'none';
  }
  
  // Toggle settings visibility
  enabledToggle.onchange = () => {
    if (settingsDiv) {
      settingsDiv.style.display = enabledToggle.checked ? 'block' : 'none';
    }
    if (!enabledToggle.checked) {
      webdavStorage.stopAutoSync();
      webdavStorage.saveConfig({ enabled: false });
    }
  };
  
  // Test connection
  const testBtn = $('#webdavTest');
  if (testBtn) {
    testBtn.onclick = async () => {
      const url = $('#webdavUrl').value.trim();
      const username = $('#webdavUsername').value.trim();
      const password = $('#webdavPassword').value;
      
      if (!url || !username || !password) {
        toast('Please fill in all WebDAV settings');
        return;
      }
      
      testBtn.disabled = true;
      testBtn.textContent = 'Testing...';
      
      try {
        await webdavStorage.testConnection({ url, username, password });
        toast('✓ Connection successful!');
        if (statusDiv) statusDiv.textContent = 'Connection test passed ✓';
      } catch (error) {
        toast('Connection failed: ' + error.message);
        if (statusDiv) statusDiv.textContent = 'Error: ' + error.message;
      } finally {
        testBtn.disabled = false;
        testBtn.textContent = 'Test connection';
      }
    };
  }
  
  // Save settings
  const saveBtn = $('#webdavSave');
  if (saveBtn) {
    saveBtn.onclick = () => {
      const url = $('#webdavUrl').value.trim();
      const username = $('#webdavUsername').value.trim();
      const password = $('#webdavPassword').value;
      const autoSync = autoSyncToggle ? autoSyncToggle.checked : false;
      const enabled = enabledToggle.checked;
      
      if (enabled && (!url || !username || !password)) {
        toast('Please fill in all WebDAV settings');
        return;
      }
      
      webdavStorage.saveConfig({
        enabled,
        url,
        username,
        password,
        autoSync
      });
      
      if (enabled && autoSync) {
        webdavStorage.startAutoSync(() => db);
        toast('WebDAV settings saved. Auto-sync enabled.');
      } else {
        webdavStorage.stopAutoSync();
        toast('WebDAV settings saved.');
      }
      
      if (statusDiv) {
        statusDiv.textContent = enabled 
          ? `Enabled. ${autoSync ? 'Auto-sync active.' : 'Manual sync only.'}`
          : 'Disabled';
      }
    };
  }
  
  // Upload now
  const uploadBtn = $('#webdavUpload');
  if (uploadBtn) {
    uploadBtn.onclick = async () => {
      if (!webdavStorage.config.enabled) {
        toast('Enable WebDAV first');
        return;
      }
      
      if (!db.leads.length && !db.tasks.length && !confirm('There is no data on this device. Upload an empty backup anyway?')) return;

      uploadBtn.disabled = true;
      uploadBtn.textContent = 'Uploading...';
      
      try {
        const filename = `leadmate-manual-${new Date().toISOString().slice(0, 19).replace(/:/g, '-')}.json`;
        await webdavStorage.uploadData(db, filename);
        toast('✓ Backup uploaded to cloud');
        if (statusDiv) statusDiv.textContent = `Last upload: ${new Date().toLocaleTimeString()}`;
      } catch (error) {
        toast('Upload failed: ' + error.message);
        if (statusDiv) statusDiv.textContent = 'Upload error: ' + error.message;
      } finally {
        uploadBtn.disabled = false;
        uploadBtn.textContent = 'Upload now';
      }
    };
  }
  
  // Download backup
  const downloadBtn = $('#webdavDownload');
  if (downloadBtn) {
    downloadBtn.onclick = async () => {
      if (!webdavStorage.config.enabled) {
        toast('Enable WebDAV first');
        return;
      }
      
      downloadBtn.disabled = true;
      downloadBtn.textContent = 'Loading backups...';
      let files = [];
      try {
        files = (await webdavStorage.listBackups()).files
          .slice()
          .sort((a, b) => (b.modified?.getTime() || 0) - (a.modified?.getTime() || 0));
      } catch (error) {
        if (statusDiv) statusDiv.textContent = 'Could not list backups: ' + error.message;
      } finally {
        downloadBtn.disabled = false;
        downloadBtn.textContent = 'Download backup';
      }

      // No listing (server refused it or nothing found): try the legacy default file.
      if (!files.length) {
        restoreBackup(undefined);
        return;
      }

      // Let the user choose; the newest file may be another device's or an empty one.
      sheet(`<h2>Restore a backup</h2><p class="intro">Newest first. You'll see what's in it before anything is replaced.</p>${files.map((f, n) => `<button type="button" class="option backup-pick" data-n="${n}" style="width:100%;text-align:left;margin-top:7px"><b>${esc(f.name)}</b><br>${f.modified ? esc(f.modified.toLocaleString()) : 'Date unknown'} · ${Math.max(1, Math.round((f.size || 0) / 1024))} KB</button>`).join('')}<div class="sheet-footer"><button class="secondary" onclick="closeSheet()">Cancel</button></div>`);
      $$('.backup-pick').forEach(b => b.onclick = () => restoreBackup(files[b.dataset.n].name));
    };
  }

  async function restoreBackup(filename) {
    const name = filename || 'leadmate-backup.json';
    try {
      const result = await webdavStorage.downloadData(filename);
      const restored = result.success ? normalizeDb(result.data) : null;
      if (!restored) {
        toast(result.success ? 'That backup is not a valid LeadMate file.' : (result.message || 'No backup found on server'));
        return;
      }
      if (!confirm(`Replace all data on this device with ${name} (${restored.leads.length} leads, ${restored.tasks.length} tasks)?`)) return;
      // The simulated test date belongs to this device, never to a backup.
      if (db.developerDate) restored.developerDate = db.developerDate; else delete restored.developerDate;
      db = restored;
      save();
      closeSheet();
      if ($('#developerDate')) $('#developerDate').value = db.developerDate || '';
      syncDemoFeedback(); render(); renderDemos(); renderClients(); renderTextingSettings();
      toast('✓ Data restored from cloud backup');
      if (statusDiv) statusDiv.textContent = `Restored: ${name}`;
    } catch (error) {
      toast('Download failed: ' + error.message);
      if (statusDiv) statusDiv.textContent = 'Download error: ' + error.message;
    }
  }
  
  // Start auto-sync if enabled
  if (config.enabled && config.autoSync) {
    webdavStorage.startAutoSync(() => db);
  }
}

// Initialize WebDAV on page load
if (typeof window !== 'undefined') {
  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', initWebDAV);
  } else {
    initWebDAV();
  }
}



/* ===================== Final workflow layer =====================
   Rules this layer enforces:
   - Today lists every open task due today or earlier (overdue stays until handled), sorted by date/time.
   - Opening a task never completes it; recording a call closes that lead's due call tasks.
   - Every open lead keeps a next step after a call unless "No action" was chosen explicitly.
   - Closed leads (not interested / do not call / can't afford) get all their open tasks closed.
*/
function initials(n){let w=String(n||'?').replace(/^(dr|mr|mrs|ms)\.?\s+/i,'').trim().split(/\s+/).filter(Boolean);return ((w[0]?.[0]||'?')+(w.length>1?w[w.length-1][0]:'')).toUpperCase()}
function taskSort(a,b){return (a.date+(a.time||'99:99')).localeCompare(b.date+(b.time||'99:99'))}
function openTasksFor(i){return db.tasks.filter(t=>t.leadId===i&&!t.done&&!t.archived).sort(taskSort)}
function taskWhen(t){return `${t.date===today()?'Today':t.date===add(1)?'Tomorrow':t.date<today()?`Overdue (${t.date})`:t.date}${t.time?' at '+t.time:''}`}
function leadStatus(l){let s=lmStatus(l);return s==='follow-up'&&l.noReply?'no-response':s}


/* Keep flags and tasks consistent with the lead's status. */
/* Runs after every recorded call. */
const _lmScheduleCore=lmSchedule;lmSchedule=function(i,date,time){let t=_lmScheduleCore(i,date,time);window._lmScheduledId=t.id;return t};
function showInteractionReview(i){let l=lead(i),x=l?.interactions?.at(-1);if(!x)return;let next=openTasksFor(i)[0];sheet(`<h2>Interaction saved</h2><p class="intro">Review or edit the notes, then return to Today.</p><div class="field"><label>Notes</label><textarea id="reviewNotes">${esc(x.summary||'')}</textarea></div><div class="notice"><b>${esc(x.type||x.kind||'Interaction')}</b><br>${esc(x.outcome||'No outcome recorded')}<br>Status: ${esc(lmLabel(leadStatus(l)))}${next?`<br>Next: ${esc(taskWhen(next))} · ${esc(next.title)}`:''}</div><div class="sheet-footer"><button class="secondary" id="reviewText">Text them tomorrow</button><button class="primary" id="reviewSave">Done</button></div>`);$('#reviewText').onclick=()=>{x.summary=$('#reviewNotes').value.trim();scheduleTextTomorrow(i);showInteractionReview(i)};$('#reviewSave').onclick=()=>{x.summary=$('#reviewNotes').value.trim();save();closeSheet();render();toast('Interaction saved.')}}


function skipTask(i){let t=db.tasks.find(x=>x.id===i);if(!t)return;done(t,'skipped');save();closeSheet();render();toast('Skipped.')}
function deleteTask(i){let t=db.tasks.find(x=>x.id===i);if(!t||!confirm(`Delete “${t.title}”?`))return;db.tasks=db.tasks.filter(x=>x.id!==i);save();closeSheet();render();toast('Task deleted.')}

function lmEdit(i){let l=lead(i);if(!l)return;sheet(`<h2>Edit contact</h2><form id="lmEdit" class="form-grid"><div class="field"><label>Name</label><input name="name" value="${esc(l.name)}"></div><div class="field"><label>Phone</label><input name="phone" value="${esc(l.phone||'')}"></div><div class="field"><label>Instagram</label><input name="instagram" value="${esc(l.instagram||'')}"></div><div class="field"><label>Email</label><input name="email" value="${esc(l.email||'')}"></div><div class="field"><label>Interested in</label><input name="interest" value="${esc(l.interest||'')}"></div><div class="field"><label>Notes to remember</label><textarea name="memory">${esc(l.memory||'')}</textarea></div><div class="sheet-footer"><button class="secondary" type="button" onclick="profile('${i}')">Cancel</button><button class="primary">Save</button></div></form><button class="add-general" id="delLead">Delete contact</button>`);
  $('#lmEdit').onsubmit=e=>{e.preventDefault();let x=Object.fromEntries([...new FormData(e.target)].map(([k,v])=>[k,String(v).trim()]));if(!x.name&&!x.phone&&!x.instagram&&!x.email){toast('Add at least one identifier.');return}let dupe=findDuplicate(x,i);if(dupe){toast(`That contact already belongs to ${dupe.name}.`);return}let old=l.name;Object.assign(l,x);l.name=x.name||'Unnamed lead';l.contact=l.phone||l.instagram||l.email||'';if(old!==l.name)db.tasks.filter(t=>t.leadId===i&&!t.done).forEach(t=>t.title=t.title.split(old).join(l.name));save();render();renderDemos();renderClients();profile(i);toast('Contact saved.')};
  $('#delLead').onclick=()=>{if(!confirm(`Delete ${l.name}, their history and all their tasks? This cannot be undone.`))return;db.leads=db.leads.filter(x=>x.id!==i);db.tasks=db.tasks.filter(t=>t.leadId!==i);save();closeSheet();render();renderDemos();renderClients();toast('Contact deleted.')}}

/* Demos: people trying a product. When the feedback date arrives, a feedback call appears on Today. */
function demoLeads(){return db.leads.filter(l=>lmStatus(l)==='demo'||(['active','feedback_due'].includes(l.demoStatus)&&isOpenStatus(lmStatus(l))))}
function renderDemos(){let box=$('#demoList');if(!box)return;let ds=demoLeads();box.innerHTML=ds.length?ds.map(l=>`<article class="lead demo-card"><div class="avatar">${esc(initials(l.name))}</div><div class="lead-info" onclick="profile('${l.id}')" style="cursor:pointer"><strong>${esc(l.name)}</strong><span>${esc(lmContact(l))}${l.demoStatus==='feedback_due'?' · feedback due':l.demoStatus==='feedback_done'?' · feedback recorded':''}</span></div><div class="demo-controls"><label class="demo-label">Stage<select onchange="setDemoStage('${l.id}',this.value)">${['requested','delivered','approved','production'].map(s=>`<option ${((l.demoStage||'requested')===s)?'selected':''}>${s}</option>`).join('')}</select></label><label class="demo-label">Feedback on<input type="date" value="${esc(l.demoDate||'')}" onchange="updateDemoDate('${l.id}',this.value)"/></label><button class="option" onclick="demoOutcome('${l.id}','paid')">Paid</button><button class="option" onclick="demoOutcome('${l.id}','not-interested')">Not interested</button></div></article>`).join(''):'<div class="empty">No active demos. Leads marked Demo (from a call, the People list or their profile) appear here.</div>'}
function setDemoStage(i,stage){let l=lead(i);l.demoStage=stage;if(lmStatus(l)!=='demo'){l.status='demo';l.noReply=false}if(!['active','feedback_due'].includes(l.demoStatus))l.demoStatus='active';save();render();toast(`${l.name}: ${stage}.`)}
function updateDemoDate(i,date){let l=lead(i);l.demoDate=date;l.demoStatus='active';if(lmStatus(l)!=='demo'){l.status='demo';l.noReply=false}syncDemoFeedback();save();render();renderDemos();toast(date?`Feedback call will appear on ${date}.`:'Feedback date cleared.')}
function demoOutcome(i,s){let l=lead(i);if(s==='paid'){payClient(i);return}l.status=s;l.demoStatus=s;l.demoDate='';settleLead(l);save();render();renderDemos();toast(`${l.name} moved to ${lmLabel(s)}.`)}
function syncDemoFeedback(){let changed=false;demoLeads().filter(l=>l.demoStatus==='active'&&l.demoDate&&l.demoDate<=today()).forEach(l=>{if(!db.tasks.some(t=>t.demoFeedback&&t.leadId===l.id&&!t.done))db.tasks.push({id:`demofb-${l.id}-${l.demoDate}`,leadId:l.id,type:'call',title:`Demo feedback call with ${l.name}`,note:'Ask what they thought of the demo and record the next step.',date:l.demoDate,done:false,demoFeedback:true});l.demoStatus='feedback_due';changed=true});if(changed)save()}

/* Clients: every paying lead. Billing can be added or updated at any time. */
function clientLeads(){return db.leads.filter(l=>lmStatus(l)==='paid')}
function renderClients(){let box=$('#clientList');if(!box)return;let cs=clientLeads(),total=cs.reduce((n,l)=>n+Number(l.payment?.oneTime||0)+Number(l.payment?.monthly||0)*Number(l.payment?.monthsPaid||0),0),mrr=cs.reduce((n,l)=>n+Number(l.payment?.monthly||0),0);$('#clientMetrics').innerHTML=`<div class="metric"><span>Total collected</span><strong>₹${total.toLocaleString('en-IN')}</strong><small>one-time + monthly payments received</small></div><div class="metric"><span>MRR</span><strong>₹${mrr.toLocaleString('en-IN')}</strong><small>monthly recurring revenue</small></div>`;box.innerHTML=cs.length?cs.map(l=>`<article class="lead" onclick="profile('${l.id}')"><div class="avatar">${esc(initials(l.name))}</div><div class="lead-info"><strong>${esc(l.name)}</strong><span>${esc(lmContact(l))} · ${esc(l.services||'Services not recorded')}</span></div><button class="option" onclick="event.stopPropagation();payClient('${l.id}')">${l.payment?(l.payment.monthly?'₹'+esc(l.payment.monthly)+'/mo':'Billing'):'Add billing'}</button></article>`).join(''):'<div class="empty">No clients yet. Leads marked Paying appear here.</div>'}
function payClient(i){let l=lead(i),p=l.payment||{},isClient=lmStatus(l)==='paid'&&!!l.client;sheet(`<h2>${isClient?'Billing':'Move to Clients'}: ${esc(l.name)}</h2><p class="intro">${isClient?'Update payments received. The renewal reminder is recalculated.':'Marks them as Paying, closes their open sales tasks and saves billing details.'}</p><form id="clientForm" class="form-grid"><div class="field"><label>One-time payment (₹)</label><input name="oneTime" type="number" min="0" step="0.01" value="${esc(p.oneTime??'')}" required></div><div class="field"><label>Monthly payment (₹)</label><input name="monthly" type="number" min="0" step="0.01" value="${esc(p.monthly??'')}" required></div><div class="field"><label>Services opted</label><input name="services" required value="${esc(l.services||'')}" placeholder="Online OPD, ContentMate…"></div><div class="field"><label>Monthly payments received so far</label><input name="months" type="number" min="0" value="${esc(p.monthsPaid??0)}" required></div><div class="field"><label>Plan length (months)</label><input name="duration" type="number" min="1" value="${esc(p.duration??12)}" required></div><div class="sheet-footer"><button type="button" class="secondary" onclick="closeSheet()">Cancel</button><button class="primary">${isClient?'Save billing':'Confirm paid'}</button></div></form>`);
  $('#clientForm').onsubmit=e=>{e.preventDefault();let f=new FormData(e.target),months=Number(f.get('months')),duration=Number(f.get('duration')),remaining=Math.max(0,duration-months);if(months>duration){toast('Payments received cannot exceed the plan length.');return}db.tasks.filter(t=>t.leadId===i&&!t.done&&(t.renewal||!isClient)).forEach(t=>done(t,'paid'));l.client=true;l.converted=true;l.noReply=false;l.dnc=false;l.payment={oneTime:Number(f.get('oneTime')),monthly:Number(f.get('monthly')),monthsPaid:months,duration};l.paymentAmount=l.payment.oneTime;l.monthlyPayment=l.payment.monthly;l.services=f.get('services').trim();l.demoStatus='paid';l.status='paid';l.settledStatus='paid';l.demoDate='';db.tasks.push({id:id(),leadId:i,type:'general',title:`Renew ${l.name}`,note:remaining?'Client plan is due for renewal.':'Client plan has ended. Discuss renewal.',date:remaining?addMonths(remaining):add(1),done:false,renewal:true});save();closeSheet();render();renderDemos();renderClients();toast(isClient?'Billing saved.':`${l.name} moved to Clients.`)}}

function loadDetailedDemo(){const make=(name,contact,status,history=[],extra={})=>({id:id(),name,contact,phone:/^\d/.test(contact)?contact:'',instagram:contact.startsWith('@')?contact:'',interest:extra.interest||'ClinicMate',status,interactions:history.map(([days,type,summary])=>({id:id(),date:add(days),type,summary})),...extra});const a=make('Dr. Aisha Mehta','9876500001','active',[[-2,'Cold Call','Interested in reducing front-desk workload.'],[-1,'Text sent','Shared a ClinicMate overview.']],{interest:'ClinicMate'}),demo=make('Dr. Rohan Kapoor','9876500002','demo',[[-1,'Booked Call','Agreed to see an Online OPD demo.']],{interest:'Online OPD',demoStatus:'active',demoDate:add(5)}),paid=make('Dr. Neel Shah','9876500003','paid',[[-7,'Follow-up Call','Confirmed annual plan.']],{converted:true,client:true,services:'Online OPD',payment:{oneTime:15000,monthly:2500,monthsPaid:1,duration:12}}),follow=make('Dr. Kavya Rao','9876500004','follow-up',[[-4,'Cold Call','Asked for a call next week.']]),notInterested=make('Maya Wellness','@mayawellness','not-interested',[[-8,'Cold Call','Not a priority now.']],{statusChangedAt:add(-8),statusChangedStatus:'not-interested'}),noResponse=make('Dr. Sameer Jain','9876500005','no-response',[[-6,'Cold Call','Interested; no reply after message.'],[-5,'Text sent','Sent product summary.']],{noReply:true}),dnc=make('Dr. Isha Gupta','9876500006','do-not-call',[[-11,'Cold Call','Asked not to be contacted.']],{dnc:true,statusChangedAt:add(-11),statusChangedStatus:'do-not-call'}),afford=make('Dr. Aditi Bose','9876500007','cant-afford',[[-3,'Booked Call','Interested but budget is unavailable.']],{statusChangedAt:add(-3),statusChangedStatus:'cant-afford'});db={version:2,context:'We help clinics save time and grow. Be warm, concise, and helpful.',scripts:{},settings:db.settings,templates:db.templates,developerDate:db.developerDate,leads:[a,demo,paid,follow,notInterested,noResponse,dnc,afford],tasks:[{id:id(),leadId:a.id,type:'call',title:'Call Dr. Aisha Mehta',date:today(),done:false},{id:id(),leadId:follow.id,type:'call',title:'Follow up with Dr. Kavya Rao',date:add(-1),done:false},{id:id(),leadId:noResponse.id,type:'text',title:'Text Dr. Sameer Jain',date:today(),done:false,template:'checkin'},{id:id(),type:'general',title:'Review demo bookings',note:'Confirm demo availability for this week.',date:today(),done:false},{id:id(),leadId:demo.id,type:'deliver_demo',title:'Deliver demo to Dr. Rohan Kapoor',date:today(),done:false},{id:id(),leadId:paid.id,type:'general',title:'Renew Dr. Neel Shah',note:'Client plan is due for renewal.',date:add(330),done:false,renewal:true}]};save();render();renderDemos();renderClients();toast('Demo data loaded.')}

/* Remember which lead a call flow is for (used by editable scripts and the "Text them tomorrow" button). */
const _lmBasicFlow=lmBasic;lmBasic=function(i,...a){window.activeInteractionLead=i;window._lmScheduledId=null;window._textTomorrow=false;return _lmBasicFlow(i,...a)};
const _lmBookedFlow=lmBooked;lmBooked=function(i,...a){window.activeInteractionLead=i;window._lmScheduledId=null;window._textTomorrow=false;return _lmBookedFlow(i,...a)};
const _lmFollowFlow=lmFollowForm;lmFollowForm=function(i,...a){window.activeInteractionLead=i;window._lmScheduledId=null;window._textTomorrow=false;return _lmFollowFlow(i,...a)};
const _lmColdFlow=lmCold;lmCold=function(i,...a){window.activeInteractionLead=i;window._lmScheduledId=null;window._textTomorrow=false;return _lmColdFlow(i,...a)};
function addTextOutcomeActions(){if(!window.activeInteractionLead)return;$$('#sheetContent .field').forEach(field=>{let label=field.querySelector(':scope > label');if(!label||!/^(call )?outcome( of the call)?$/i.test(label.textContent.trim())||field.querySelector('.text-outcome-action'))return;let button=document.createElement('button');button.type='button';button.className='option text-outcome-action';button.onclick=()=>{window._textTomorrow=!window._textTomorrow;paintTextTomorrow();toast(window._textTomorrow?'A check-in text will be added for tomorrow when you save.':'Tomorrow’s check-in text removed.')};field.append(button);paintTextTomorrow()})}
/* The call forms' "Text them tomorrow" only takes effect when the call is saved (afterCall). */
function paintTextTomorrow(){$$('.text-outcome-action').forEach(b=>{b.classList.toggle('selected',!!window._textTomorrow);b.textContent=(window._textTomorrow?'✓ ':'')+'Text them tomorrow'})}
new MutationObserver(addTextOutcomeActions).observe(document.getElementById('sheetContent'),{childList:true,subtree:true});

if($('#developerDate'))$('#developerDate').value=db.developerDate||'';
if($('#saveDeveloperDate'))$('#saveDeveloperDate').onclick=()=>{let value=$('#developerDate').value;db.developerDate=value||'';save();syncDemoFeedback();render();renderDemos();toast(value?`Test date set to ${value}.`:'Using today’s real date.')};
$('#clearData').onclick=()=>{if(confirm('Delete ALL leads, tasks and settings on this device? Export a backup first if you need it.')){db=blank();save();render();renderDemos();renderClients();toast('All data cleared.')}};
syncDemoFeedback();render();renderDemos();renderClients();

/* ===================== Texting layer (T1–T5) =====================
   T1 reply tracking · T2 logging message conversations · T3 send via WhatsApp/SMS/Instagram/email
   T4 message templates by situation · T5 re-engaging closed and unresponsive leads */
function defaultTemplates(){return {
  checkin:'Hi {name}, just checking in — were you able to give it a thought? Happy to get on a call again if you have any questions.',
  tried_calling:'Hi {name}, I tried calling you just now about {product}. Let me know a good time to call back, or reply here if that is easier.',
  recap:'Thanks for your time today, {name}. Quick recap: we discussed {product}. Happy to answer any questions — just reply here.',
  demo_reminder:'Hi {name}, a quick reminder about your {product} demo on {when}. Looking forward to it!',
  payment:'Hi {name}, sharing the payment details for {product} as discussed: [payment link]. Let me know once it is done or if you have any questions.',
  renewal:'Hi {name}, your {product} plan is coming up for renewal. Would you like to continue? Happy to answer any questions.',
  nudge:'Hi {name}, just following up on my last message. Would you still like to explore {product}? A quick yes or no works.',
  reengage:'Hi {name}, it has been a while since we spoke about {product}. Things may have changed on your side — would a quick chat be worth it now?'}}
function templateLabels(){return {checkin:'Check-in after a call',tried_calling:'Missed call',recap:'Call recap',demo_reminder:'Demo reminder',payment:'Payment link',renewal:'Renewal reminder',nudge:'No-reply nudge',reengage:'Re-engage'}}
function templateText(key){let custom=db.templates&&typeof db.templates[key]==='string'&&db.templates[key].trim()?db.templates[key]:'';return custom||defaultTemplates()[key]||defaultTemplates().checkin}
function whenLabel(date,time){if(!date)return '';return new Intl.DateTimeFormat('en',{weekday:'short',day:'numeric',month:'short'}).format(new Date(date+'T12:00:00'))+(time?` at ${time}`:'')}
function fillTemplate(key,l,vars={}){let v={name:l?.name&&l.name!=='Unnamed lead'?l.name:'there',product:vars.product||l?.services||l?.interest||'Online OPD',when:vars.when||''};return templateText(key).replace(/\{(name|product|when)\}/g,(m,k)=>v[k])}
function taskMessage(t){return t.ai?.exact_message||fillTemplate(t.template||'checkin',lead(t.leadId),t.vars||{})}
/* Adds a text task (deduped per lead, date and template). Returns the task, or null if not added. */
function queueTemplateText(i,date,key,vars={},extra={}){let l=lead(i);if(!l||!(active(l)||(extra.reengage&&lmStatus(l)!=='do-not-call')))return null;if(db.tasks.some(t=>t.leadId===i&&!t.done&&t.type==='text'&&t.date===date&&(t.template||'checkin')===key))return null;let t={id:id(),leadId:i,type:'text',date,done:false,title:`Text ${l.name}`,note:templateLabels()[key]||'',template:key,vars,attempt:extra.attempt||1,...(extra.reengage?{reengage:true}:{})};db.tasks.push(t);return t}
function queueTextAfter(i,days){return !!queueTemplateText(i,add(days),'checkin')}
function scheduleTextTomorrow(i){let l=lead(i);if(queueTextAfter(i,1)){save();render();toast('Check-in text added for tomorrow.')}else toast(active(l)?'A check-in text is already scheduled for tomorrow.':'This lead is closed, so no text was added.')}
function queueReengage(i){let days=Number(db.settings?.reengageDays??90);if(!days||days<0)return;if(db.tasks.some(t=>t.leadId===i&&!t.done&&t.reengage))return;queueTemplateText(i,add(days),'reengage',{},{reengage:true})}
function scheduleDemo(i,date,time,product){let l=lead(i);db.tasks.filter(t=>t.leadId===i&&!t.done&&(t.type==='deliver_demo'||(t.type==='text'&&t.template==='demo_reminder'))).forEach(t=>done(t,'rescheduled'));db.tasks.push({id:id(),leadId:i,type:'deliver_demo',title:`Demo with ${l.name}`,note:product?`Product: ${product}`:'',date,time:time||'',done:false});let before=day(new Date(new Date(date+'T12:00:00').getTime()-864e5));queueTemplateText(i,before<today()?today():before,'demo_reminder',{when:whenLabel(date,time),product:product||''})}

/* Phone/handle helpers for send links (T3). */
function phoneDigits(l){let raw=String(l.phone||(/^\+?[\d\s()-]{7,}$/.test(l.contact||'')?l.contact:'')||''),plus=raw.trim().startsWith('+'),d=raw.replace(/\D/g,'').replace(/^00/,''),cc=String(db.settings?.countryCode??'91').replace(/\D/g,'');if(!d)return '';if(plus)return d;if(d.length===11&&d.startsWith('0'))d=d.slice(1);return d.length===10&&cc?cc+d:d}
function igHandle(l){let h=l.instagram||((l.contact||'').startsWith('@')?l.contact:'');return String(h||'').replace(/^@/,'').trim()}
function sendTargets(l){let p=phoneDigits(l),ig=igHandle(l),em=l.email||((l.contact||'').includes('@')&&!(l.contact||'').startsWith('@')?l.contact:''),enc=encodeURIComponent,out=[];if(p){out.push({key:'wa',label:'WhatsApp',url:m=>`https://wa.me/${p}?text=${enc(m)}`});out.push({key:'sms',label:'SMS',url:m=>`sms:+${p}?body=${enc(m)}`})}if(ig)out.push({key:'ig',label:'Instagram',url:()=>`https://ig.me/m/${enc(ig)}`,copy:true});if(em)out.push({key:'em',label:'Email',url:m=>`mailto:${em}?body=${enc(m)}`});return out}
function openSend(url,copyText){if(copyText!=null){try{navigator.clipboard.writeText(copyText).catch(()=>{})}catch{}}if(/^https?:/.test(url))window.open(url,'_blank','noopener');else location.href=url}

function dueTasks(){return db.tasks.filter(t=>{if(t.done||t.archived||t.date>today())return false;if(!t.leadId)return true;let l=lead(t.leadId);if(!l)return false;let s=lmStatus(l);return !isClosedStatus(s)||(!!t.reengage&&s!=='do-not-call')}).sort(taskSort)}

function render(){
  syncDemoFeedback();/* demo feedback calls appear as soon as their date arrives, not only on reload */
  let q=$('#leadSearch').value.toLowerCase(),filter=window.lf||'active';
  let leads=db.leads.filter(l=>{let s=leadStatus(l);return (filter==='all'||s===filter||(filter==='active'&&['new','active','follow-up'].includes(s))||(filter==='mine'&&!!window.teamUI?.isMine(l)&&!isClosedStatus(s)))&&`${l.name} ${lmContact(l)} ${l.specialty||''} ${l.location||''}`.toLowerCase().includes(q)});
  $('#leadList').innerHTML=leads.length?leads.map(l=>{let s=leadStatus(l),kinds=l.interactions.map(x=>x.type||x.kind||''),calls=kinds.filter(k=>/call/i.test(k)).length,texts=kinds.filter(k=>/text sent|conversation/i.test(k)).length,next=openTasksFor(l.id)[0],meta=[calls?`${calls} call${calls===1?'':'s'}`:'No calls yet',texts?`${texts} message${texts===1?'':'s'}`:''].filter(Boolean).join(' · ');
    return `<article class="lead" onclick="profile('${l.id}')"><div class="avatar">${esc(initials(l.name))}</div><div class="lead-info"><strong>${esc(l.name)}</strong><span>${esc(lmContact(l))} · ${esc(meta)}</span>${next?`<span class="status-date">Next: ${esc(taskWhen(next))}${next.reengage?' · re-engage':''}</span>`:''}${isClosedStatus(s)&&l.statusChangedAt?`<span class="status-date">${esc(lmLabel(s))} on ${esc(l.statusChangedAt)}</span>`:''}${window.teamUI?.active?teamUI.leadMeta(l):''}${filter==='active'||filter==='mine'?`<div class="option-row"><button type="button" class="option" onclick="event.stopPropagation();setLeadStatus('${l.id}','demo')">Demo</button><button type="button" class="option" onclick="event.stopPropagation();setLeadStatus('${l.id}','not-interested')">Not interested</button><button type="button" class="option" onclick="event.stopPropagation();setLeadStatus('${l.id}','no-response')">No response</button></div>`:''}</div><span class="badge s-${esc(s)}">${esc(lmLabel(s))}</span></article>`}).join(''):'<div class="empty">No leads match this view.</div>';
  let all=dueTasks().filter(t=>!window.teamUI||teamUI.showTask(t)),tf=window.tf||'all',isText=t=>['text','reply_check'].includes(t.type),ts=all.filter(t=>tf==='all'||(tf==='text'?isText(t):tf==='general'?!['call','text','reply_check'].includes(t.type):t.type===tf)),over=all.filter(t=>t.date<today()).length;
  $('#taskCount').textContent=`${ts.length} item${ts.length===1?'':'s'}${over?` · ${over} overdue`:''}`;
  $('#taskSummary').innerHTML=`<span>${all.filter(t=>t.type==='call').length} calls</span><span>${all.filter(isText).length} texts</span>${over?`<span class="urgent">${over} overdue</span>`:''}`;
  $('#taskList').innerHTML=ts.length?ts.map(t=>{let l=lead(t.leadId),label={call:'Call',text:t.reengage?'Re-engage text':'Text',reply_check:'Reply check',general:'To-do',deliver_demo:'Demo',ai_review:'AI prep'}[t.type]||t.type,od=t.date<today(),detail=t.type==='text'?(t.ai?.exact_message?'<span class="ai-tag">AI</span>':'')+esc(taskMessage(t)):t.type==='call'&&t.ai?.call_goal?'<span class="ai-tag">AI</span>'+esc(t.ai.call_goal):t.type==='reply_check'?esc(`Text ${t.attempt||1} of 3 sent${t.sentOn?' on '+t.sentOn:''} — did they reply?`):esc(t.note||(l?lmContact(l):'Personal to-do'));return `<article class="task ${od?'is-overdue':''}"><button type="button" class="check" onclick="${['call','reply_check'].includes(t.type)&&l?'openTask':'completeTask'}('${t.id}')" aria-label="${['call','reply_check'].includes(t.type)&&l?'Record what happened':'Mark done'}"></button><div class="task-main" onclick="openTask('${t.id}')"><span class="task-type">${esc(label)}${od?` · overdue since ${esc(t.date)}`:''}${t.time?` · ${esc(t.time)}`:''}</span><strong>${esc(t.title)}</strong>${window.teamUI?.active?teamUI.callBadge(t.leadId):''}<p>${detail}</p></div><button type="button" class="task-action" onclick="openTask('${t.id}')">›</button></article>`}).join(''):`<div class="empty">${all.length?'Nothing due in this tab.':'Nothing is due today.'}</div>`;
  /* Data lives only in this browser: nudge for a backup when the last one (export or WebDAV upload) is over a week old. */
  let bn=$('#backupNudge');if(bn){let last=null;try{last=localStorage.getItem('leadmate-last-backup')}catch{}let age=last?(Date.now()-new Date(last).getTime())/864e5:Infinity;bn.innerHTML=!window.teamUI?.active&&db.leads.length&&age>7?`<div class="notice backup-nudge"><b>${last?`Last backup was ${Math.floor(age)} days ago`:'No backup yet'}</b><br>Your leads are stored only in this browser. Clearing browser data would delete them.<div class="send-row"><button type="button" class="option" onclick="exportData()">Export now</button><button type="button" class="option" onclick="document.querySelector('[data-view=settingsView]').click()">Set up cloud backup</button></div></div>`:''}
  if(document.activeElement!==$('#businessContext'))$('#businessContext').value=db.context||'';
  $('#dateLabel').textContent=new Intl.DateTimeFormat('en',{weekday:'long',month:'short',day:'numeric'}).format(new Date(today()+'T12:00:00'))+(db.developerDate?' (test date)':'');
}

/* Keep flags and tasks consistent with the lead's status; closing a lead (T5) queues a re-engage text. */
function settleLead(l,spare){if(!l)return;let s=lmStatus(l),prev=l.settledStatus,open=db.tasks.filter(t=>t.leadId===l.id&&!t.done&&!t.archived);l.dnc=s==='do-not-call';l.settledStatus=s;
  /* Sales tasks close only when a lead becomes paying, so later calls with a client keep their callbacks. */
  if(s==='paid'){l.converted=true;if(prev!=='paid')lmClose(l.id,spare)}
  if(isClosedStatus(s)){open.filter(t=>!t.renewal&&!(t.reengage&&s!=='do-not-call')).forEach(t=>done(t,'closed'));if(l.statusChangedStatus===undefined&&l.statusChangedAt)l.statusChangedStatus=s;if(l.statusChangedStatus!==s){l.statusChangedAt=today();l.statusChangedStatus=s;if(s!=='do-not-call')queueReengage(l.id)}}
  else{l.statusChangedStatus='';if(s!=='no-response')open.filter(t=>t.reengage).forEach(t=>done(t,'reopened'))}}
/* Runs after every recorded call. */
function afterCall(i,o={}){clearFlow();let l=lead(i);if(!l)return;delete l.draft;let keep=window._lmScheduledId;window._lmScheduledId=null;
  let handled=db.tasks.filter(t=>t.leadId===i&&!t.done&&t.type==='call'&&t.date<=today()&&t.id!==keep);handled.forEach(t=>done(t,'handled'));
  /* The demo feedback call happened: clear the reminder so a new feedback date can be set later. */
  if(!o.missed&&handled.some(t=>t.demoFeedback)&&l.demoStatus==='feedback_due'){l.demoStatus='feedback_done';l.demoDate=''}
  if(!o.missed)db.tasks.filter(t=>t.leadId===i&&!t.done&&(t.type==='reply_check'||(t.type==='text'&&t.template==='tried_calling'))).forEach(t=>done(t,'spoke'));
  if(!o.missed&&lmStatus(l)==='no-response'){l.status='follow-up';l.noReply=false}
  settleLead(l,keep);
  let textTomorrow=window._textTomorrow;window._textTomorrow=false;if(textTomorrow&&active(l))queueTextAfter(i,1);
  if(!active(l)||o.noAction)return;
  let last=l.interactions.at(-1),out=last?.outcome||'',dx=last?.data||{},linkSent=dx.paymentStatus==='Payment link sent'||dx.paymentLinkSent==='Yes';
  if(o.missed)queueTemplateText(i,today(),'tried_calling');
  if(/^will let (me|you) know/i.test(out))queueTextAfter(i,2);
  if(/wants to pay/i.test(out)&&lmStatus(l)!=='paid'&&!linkSent)queueTemplateText(i,today(),'payment');
  if(!openTasksFor(i).length)lmSchedule(i,add(2),'');
}

function setLeadStatus(i,status){let l=lead(i);if(!l)return;l.status=status;l.noReply=status==='no-response';l.converted=status==='paid';if(status==='demo'){if(!['active','feedback_due'].includes(l.demoStatus))l.demoStatus='active'}else if(['active','feedback_due'].includes(l.demoStatus))l.demoStatus='';settleLead(l);if(status==='no-response'&&!openTasksFor(i).length)queueReengage(i);save();render();renderDemos();renderClients();toast(`${l.name} moved to ${lmLabel(status)}.`)}

/* Sending a text logs it and (T1) schedules a reply check two days later. */
function completeTask(i){let t=db.tasks.find(x=>x.id===i);if(!t||t.done)return;let l=lead(t.leadId);
  if(t.type==='text'&&l&&!t.textLogged){let message=taskMessage(t);l.interactions.push({id:id(),date:today(),type:'Text sent',kind:'text sent',summary:message,data:{template:t.template||'',attempt:t.attempt||1}});t.textLogged=true;t.sentMessage=message;
    if(t.template!=='demo_reminder'&&(active(l)||t.reengage)){db.tasks.filter(x=>x.leadId===l.id&&!x.done&&x.type==='reply_check').forEach(x=>done(x,'superseded'));db.tasks.push({id:id(),leadId:l.id,type:'reply_check',title:`Did ${l.name} reply?`,date:add(2),done:false,attempt:t.attempt||1,sentOn:today(),sentMessage:message,...(t.reengage?{reengage:true}:{})})}}
  done(t,t.type==='text'?'sent':'completed');
  if(t.type==='deliver_demo'&&l){l.demoStatus='feedback_due';db.tasks.push({id:id(),leadId:l.id,type:'call',title:`Demo feedback call with ${l.name}`,note:'Ask for feedback on the demo and agree the next step.',date:add(1),done:false,demoFeedback:true})}
  save();closeSheet();render();renderDemos();toast(t.type==='deliver_demo'?'Demo delivered. Feedback call scheduled for tomorrow.':t.type==='text'?(t.template==='demo_reminder'?'Reminder marked sent.':'Text logged. Reply check added for 2 days from now.'):'Task completed.')}
/* T1: no reply → nudge (up to 3 texts in total), then No response + re-engage later. */
function replyNone(i){let t=db.tasks.find(x=>x.id===i);if(!t)return;let l=lead(t.leadId),n=t.attempt||1;done(t,'no-reply');
  if(t.reengage){save();closeSheet();render();toast(`No reply. ${l.name} stays ${lmLabel(leadStatus(l))}.`);return}
  if(n<3){let added=queueTemplateText(l.id,add(1),'nudge',{},{attempt:n+1});save();closeSheet();render();toast(added?`Nudge text ${n+1} of 3 added for tomorrow.`:active(l)?'A nudge text is already scheduled for tomorrow.':`${l.name} is closed, so no nudge was added.`);return}
  setLeadStatus(l.id,'no-response');closeSheet();toast(`No reply after 3 texts — ${l.name} marked No response.`)}

function openTask(i){let t=db.tasks.find(x=>x.id===i);if(!t)return;let l=lead(t.leadId),re=`<button class="add-general" onclick="reschedule('${i}')">Reschedule</button>`;
  if(t.type==='call'&&l){sheet(`<h2>${esc(t.title)}</h2><p class="intro">${esc(lmContact(l))} · ${esc(taskWhen(t))}</p>${t.ai&&(t.ai.pre_call_brief||t.ai.call_goal||t.ai.next_best_action)?`<div class="notice ai-note"><b>AI brief</b><br>${esc(t.ai.pre_call_brief||'—')}<br><br><b>Goal</b><br>${esc(t.ai.call_goal||'—')}${t.ai.next_best_action?`<br><br><b>Next best action</b><br>${esc(t.ai.next_best_action)}`:''}</div>`:''}${t.note?`<div class="notice">${esc(t.note)}</div>`:''}<div class="sheet-footer"><button class="secondary" onclick="profile('${l.id}')">Profile</button><button class="primary" onclick="lmStart('${l.id}')">Start call</button></div>${re}<button class="add-general" onclick="skipTask('${i}')">Skip this call</button>`);return}
  if(t.type==='text'&&l){let targets=sendTargets(l),labels=templateLabels();sheet(`<h2>${esc(t.title)}</h2><p class="intro">${esc(lmContact(l))} · ${t.reengage?'Re-engage text. ':''}Open it in an app, send it, then tap Mark sent.</p>${t.ai?.next_best_action?`<div class="notice ai-note"><b>AI suggests</b><br>${esc(t.ai.next_best_action)}</div>`:''}<div class="field"><label>Template</label><select id="tplPick">${t.ai?.exact_message?'<option value="">AI draft</option>':''}${Object.keys(labels).map(k=>`<option value="${k}" ${!t.ai?.exact_message&&(t.template||'checkin')===k?'selected':''}>${esc(labels[k])}</option>`).join('')}</select></div><div class="field"><label>Message</label><textarea id="msg" style="min-height:120px">${esc(taskMessage(t))}</textarea></div><div class="send-row">${targets.map(x=>`<button type="button" class="option send-btn" data-send="${x.key}">${esc(x.label)}</button>`).join('')}<button type="button" class="option send-btn" id="copyMsg">Copy</button></div>${targets.length?'':'<p class="muted small-note">No phone, Instagram or email saved — edit the contact to send from here.</p>'}<div class="sheet-footer"><button class="secondary" onclick="closeSheet()">Close</button><button class="primary" id="sentMsg">Mark sent</button></div>${re}<button class="add-general" onclick="skipTask('${i}')">Skip this text</button>`);
    $('#tplPick').onchange=e=>{let k=e.target.value;$('#msg').value=k?fillTemplate(k,l,t.vars||{}):t.ai.exact_message};
    $$('[data-send]').forEach(b=>b.onclick=()=>{let x=targets.find(y=>y.key===b.dataset.send),m=$('#msg').value;openSend(x.url(m),x.copy?m:null);toast(x.copy?'Message copied — paste it in the Instagram chat, then tap Mark sent.':'Sent it? Tap Mark sent to log it.')});
    $('#copyMsg').onclick=()=>{try{navigator.clipboard.writeText($('#msg').value).then(()=>toast('Message copied.')).catch(()=>toast('Clipboard blocked; select the text and copy it.'))}catch{toast('Clipboard blocked; select the text and copy it.')}};
    $('#sentMsg').onclick=()=>{let m=$('#msg').value.trim();if(!m){toast('Write the message first.');return}let k=$('#tplPick').value;if(k)t.template=k;t.ai={...(t.ai||{}),exact_message:m};completeTask(i)};return}
  if(t.type==='reply_check'&&l){let n=t.attempt||1;sheet(`<h2>${esc(t.title)}</h2><p class="intro">${esc(lmContact(l))} · Text ${t.reengage?'(re-engage)':`${n} of 3`} sent ${esc(t.sentOn||'')}</p>${t.sentMessage?`<div class="notice"><b>You sent</b><br>${esc(t.sentMessage)}</div>`:''}<div class="form-grid" style="margin-top:14px"><button class="primary" onclick="logConversation('${l.id}')">Yes — log what they said</button><button class="secondary" onclick="lmStart('${l.id}')">We spoke on a call</button><button class="secondary" onclick="replyNone('${i}')">${t.reengage?'No reply — leave them closed':n<3?`No reply — send nudge ${n+1} of 3 tomorrow`:'No reply — mark No response'}</button></div>${re}`);return}
  sheet(`<h2>${esc(t.title)}</h2><p class="intro">${esc(taskWhen(t))}${l?` · ${esc(l.name)}`:''}</p><div class="field"><label>Notes</label><textarea id="taskNote">${esc(t.note||'')}</textarea></div><div class="sheet-footer"><button class="secondary" id="saveNote">Save notes</button><button class="primary" id="doneTask">${t.type==='deliver_demo'?'Mark demo delivered':'Mark done'}</button></div>${l&&t.renewal?`<button class="add-general" onclick="renewalText('${l.id}')">Text a renewal reminder</button>`:''}${l?`<button class="add-general" onclick="profile('${l.id}')">Open ${esc(l.name)}</button>`:''}${re}<button class="add-general" onclick="deleteTask('${i}')">Delete task</button>`);
  $('#saveNote').onclick=()=>{t.note=$('#taskNote').value;save();closeSheet();render();toast('Notes saved.')};$('#doneTask').onclick=()=>{t.note=$('#taskNote').value;completeTask(i)}}
function renewalText(i){let l=lead(i),t=db.tasks.find(x=>x.leadId===i&&!x.done&&x.type==='text'&&x.template==='renewal');if(!t){t={id:id(),leadId:i,type:'text',date:today(),done:false,title:`Text ${l.name}`,note:templateLabels().renewal,template:'renewal',vars:{},attempt:1,renewal:true};db.tasks.push(t);save();render()}openTask(t.id)}

/* T2: log a WhatsApp/SMS/Instagram/email conversation with an outcome. */
function logConversation(i,saved){let l=lead(i);if(!l)return;window.activeInteractionLead=null;let ch=phoneDigits(l)?'WhatsApp':igHandle(l)?'Instagram DM':l.email?'Email':'WhatsApp';
  sheet(`<h2>Log a conversation</h2><p class="intro">${esc(l.name)} · a message thread rather than a call.</p><form id="convForm" class="form-grid"><div class="field"><label>Channel</label>${lmOpts(['WhatsApp','SMS','Instagram DM','Email'],'convChannel')}</div><div class="field"><label>Who wrote first?</label>${lmOpts(['They messaged me','I messaged them'],'convDir')}</div><div class="field"><label>What was said?</label><textarea name="summary" placeholder="Paste or summarise the conversation"></textarea></div><div class="field"><label>Outcome</label>${lmOpts(['Will let me know','Wants a demo','Wants to pay','Follow up later','Not interested','Do not contact','Other'],'convOutcome')}</div><div id="convExtra"></div><div class="sheet-footer"><button type="button" class="secondary" onclick="profile('${i}')">Cancel</button><button class="primary">Save</button></div></form>`);
  lmBind('#convChannel');$('#convChannel').querySelectorAll('.option').forEach(b=>b.classList.toggle('selected',b.dataset.v===ch));lmBind('#convDir');
  let extra=v=>{$('#convExtra').innerHTML=v==='Wants a demo'?'<div class="field"><label>Demo date and time (optional)</label><input name="demoDate" type="datetime-local"></div>':v==='Wants to pay'?`<div class="field"><label>Payment status</label>${lmOpts(['Pending','Paid'],'convPay')}</div>`:v==='Follow up later'?`<div class="field"><label>Follow up on</label><input name="followDate" type="date" min="${today()}" value="${add(7)}"></div><div class="field"><label>Follow up by</label>${lmOpts(['Text','Call'],'convVia')}</div>`:v==='Not interested'?'<div class="field"><label>Reason</label><textarea name="reason" placeholder="Why are they not interested?"></textarea></div>':'';if(v==='Wants to pay')lmBind('#convPay');if(v==='Follow up later')lmBind('#convVia')};
  lmBind('#convOutcome',extra);
  $('#convForm').onsubmit=e=>{e.preventDefault();let d=Object.fromEntries([...new FormData(e.target)].map(([k,v])=>[k,String(v).trim()])),o=lmPick('#convOutcome'),channel=lmPick('#convChannel');d.channel=channel;d.direction=lmPick('#convDir');d.paymentStatus=lmPick('#convPay');d.followVia=lmPick('#convVia');
    if(!d.summary){toast('Note what was said.');return}if(o==='Not interested'&&!d.reason){toast('Please record why they are not interested.');return}if(o==='Follow up later'&&(!d.followDate||d.followDate<today())){toast('Choose today or a future date.');return}
    delete l.draft;let s0=leadStatus(l);l.interactions.push({id:id(),date:today(),type:`${channel} conversation`,kind:'message',summary:d.summary,outcome:o,data:d});
    db.tasks.filter(t=>t.leadId===i&&!t.done&&(t.type==='reply_check'||(t.type==='text'&&t.date<=today()&&!['payment','demo_reminder','renewal'].includes(t.template)))).forEach(t=>done(t,'replied'));
    if(['no-response','not-interested','cant-afford','do-not-call'].includes(s0)&&!['Not interested','Do not contact'].includes(o)){l.status='follow-up';l.noReply=false}
    if(o==='Wants a demo'){l.status='demo';l.demoStatus='active';let dd=d.demoDate?new Date(d.demoDate):null;if(dd&&!isNaN(dd))scheduleDemo(i,day(dd),dd.toTimeString().slice(0,5),l.interest||'')}
    else if(o==='Wants to pay'&&d.paymentStatus==='Paid'){l.status='paid';l.converted=true}
    else if(o==='Not interested')l.status='not-interested';
    else if(o==='Do not contact')l.status='do-not-call';
    else if(o==='Follow up later'){if(d.followVia==='Call')lmSchedule(i,d.followDate,'');else queueTemplateText(i,d.followDate,'checkin')}
    window._lmScheduledId=null;settleLead(l);
    if(active(l)){if(o==='Will let me know')queueTextAfter(i,2);if(o==='Wants to pay'&&d.paymentStatus!=='Paid')queueTemplateText(i,today(),'payment');if(!openTasksFor(i).length)queueTextAfter(i,2)}
    clearFlow();save();render();renderDemos();renderClients();showInteractionReview(i)};if(saved)applyFormState(saved);window._flowSave=()=>persistFlow('conv',i,formState())}

function lmType(i,fresh){let choices=fresh?['Booked Call','Cold Call','Message conversation']:['Cold Call','Booked Call','Message conversation'];sheet(`<h2>How did you connect?</h2><p class="intro">${esc(lead(i).name)}</p>${lmOpts(choices,'lmType')}<div class="sheet-footer"><button class="secondary" onclick="profile('${i}')">Cancel</button><button class="primary" id="lmGo">Continue</button></div>`);lmBind('#lmType');$('#lmGo').onclick=()=>{let v=lmPick('#lmType');v==='Booked Call'?lmBooked(i):v==='Message conversation'?logConversation(i):lmBasic(i,v)}}

function profile(i){clearFlow();let l=lead(i);if(!l)return;if(l.draft&&!l.interactions.length){closeSheet();return}let s=leadStatus(l),cur=s==='new'?'active':s,tasks=openTasksFor(i),facts=[['Interest',l.interest],['Specialty',l.specialty],['Location',l.location]].filter(x=>x[1]),hist=l.interactions.slice().reverse().map(x=>`<div class="notice"><b>${esc(x.date)} · ${esc(x.type||x.kind||'Interaction')}${x.outcome?' · '+esc(x.outcome):''}${window.teamUI?.active?teamUI.byLine(x):''}</b><br>${esc(x.summary||'')}</div>`).join('')||'<p class="muted">No interactions yet.</p>',p=phoneDigits(l),ig=igHandle(l),links=[p&&`<a class="option contact-link" href="tel:+${p}">Call</a>`,p&&`<a class="option contact-link" href="https://wa.me/${p}" target="_blank" rel="noopener">WhatsApp</a>`,ig&&`<a class="option contact-link" href="https://instagram.com/${encodeURIComponent(ig)}" target="_blank" rel="noopener">Instagram</a>`,l.email&&`<a class="option contact-link" href="mailto:${esc(l.email)}">Email</a>`].filter(Boolean).join('');
  sheet(`<h2>${esc(l.name)}</h2><p class="intro">${esc(lmContact(l))}</p>${links?`<div class="send-row" style="margin:-8px 0 16px">${links}</div>`:''}<div class="field"><label>Status</label><select id="profileStatus">${['active','follow-up','demo','paid','no-response','not-interested','cant-afford','do-not-call'].map(x=>`<option value="${x}" ${x===cur?'selected':''}>${esc(lmLabel(x))}</option>`).join('')}</select></div><div class="notice"><b>Next steps</b><br>${tasks.length?tasks.map(t=>`${esc(taskWhen(t))} · ${esc(t.title)}${t.reengage?' (re-engage)':''}`).join('<br>'):active(l)?'Nothing scheduled.':'None — this lead is closed.'}</div>${facts.length?`<div class="notice">${facts.map(x=>`<b>${esc(x[0])}:</b> ${esc(x[1])}`).join('<br>')}</div>`:''}${l.memory?`<div class="notice"><b>Notes</b><br>${esc(l.memory)}</div>`:''}<div class="sheet-footer"><button class="secondary" onclick="logConversation('${i}')">Log message</button><button class="primary" onclick="lmStart('${i}')">Record call</button></div><button class="add-general" onclick="lmEdit('${i}')">Edit contact</button>${active(l)?`<button class="add-general" onclick="scheduleFollowUp('${i}')">Schedule a call or text</button>`:''}${s==='paid'?`<button class="add-general" onclick="payClient('${i}')">Billing details</button>`:''}<h3>Interaction history</h3>${hist}`);
  $('#profileStatus').onchange=e=>{setLeadStatus(i,e.target.value);profile(i)}}
function scheduleFollowUp(i){let l=lead(i);if(!active(l)){toast('Move this lead to an open status first.');return}let labels=templateLabels();sheet(`<h2>Schedule follow-up</h2><p class="intro">${esc(l.name)} · A new call replaces any call already scheduled for them.</p><form id="sfForm" class="form-grid"><div class="field"><label>Type</label>${lmOpts(['Call','Text'],'sfType')}</div><div class="field" id="sfTplWrap" hidden><label>Text template</label><select id="sfTpl">${Object.keys(labels).filter(k=>k!=='reengage').map(k=>`<option value="${k}">${esc(labels[k])}</option>`).join('')}</select></div><div class="field"><label>Date</label><input id="sfDate" type="date" min="${today()}" value="${add(1)}" required></div><div class="field"><label>Time (optional)</label><input id="sfTime" type="time"></div><div class="field"><label>Note</label><input id="sfNote" placeholder="Optional"></div><div class="sheet-footer"><button type="button" class="secondary" onclick="profile('${i}')">Cancel</button><button class="primary">Schedule</button></div></form>`);lmBind('#sfType',v=>$('#sfTplWrap').hidden=v!=='Text');
  $('#sfForm').onsubmit=e=>{e.preventDefault();let date=$('#sfDate').value,time=$('#sfTime').value,note=$('#sfNote').value.trim(),t;if(!date||date<today()){toast('Choose today or a future date.');return}if(lmPick('#sfType')==='Call'){t=lmSchedule(i,date,time);window._lmScheduledId=null;t.title=`Call ${l.name}`;if(note)t.note=note}else{let k=$('#sfTpl').value;t={id:id(),leadId:i,type:'text',date,time,done:false,title:`Text ${l.name}`,note:note||labels[k],template:k,vars:{},attempt:1};db.tasks.push(t)}save();render();profile(i);toast(`Scheduled: ${taskWhen(t)}.`)}}

/* Settings → Texting: country code, re-engage delay, editable templates. */
function renderTextingSettings(){let si=$('#scriptEditsInfo');if(si){let n=Object.keys(db.scripts||{}).length;si.textContent=n?`${n} script block${n===1?' has':'s have'} been edited.`:'No script edits yet.'}let box=$('#templateEditor');if(!box)return;let labels=templateLabels(),defs=defaultTemplates();$('#countryCode').value=db.settings?.countryCode??'91';$('#reengageDays').value=db.settings?.reengageDays??90;box.innerHTML=Object.keys(labels).map(k=>`<div class="field"><label>${esc(labels[k])}</label><textarea data-template="${k}" placeholder="${esc(defs[k])}">${esc(db.templates?.[k]||defs[k])}</textarea></div>`).join('')}
if($('#saveTexting'))$('#saveTexting').onclick=()=>{let cc=$('#countryCode').value.replace(/\D/g,''),days=Math.max(0,Math.round(Number($('#reengageDays').value)||0)),defs=defaultTemplates();db.settings={...(db.settings||{}),countryCode:cc,reengageDays:days};db.templates={};$$('[data-template]').forEach(x=>{let v=x.value.trim();if(v&&v!==defs[x.dataset.template])db.templates[x.dataset.template]=v});save();render();renderTextingSettings();toast('Texting settings saved.')};
if($('#resetScripts'))$('#resetScripts').onclick=()=>{if(!confirm('Reset every edited SAY box in the call scripts to the original wording?'))return;db.scripts={};save();renderTextingSettings();toast('Call scripts reset.')};
if($('#resetTemplates'))$('#resetTemplates').onclick=()=>{if(!confirm('Reset all message templates to the defaults?'))return;db.templates={};save();render();renderTextingSettings();toast('Templates reset.')};
renderTextingSettings();render();
/* Ask the browser not to clear LeadMate's storage on its own (e.g. Safari after a week unused). */
try{navigator.storage?.persist?.()}catch{}
offerResume();
