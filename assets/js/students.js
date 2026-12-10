// Students — roster with add, EDIT, MERGE (de-dupe safely), and remove.
(function () {
  var userId=null, students=[], editingId=null, mergeSource=null;
  var $=function(id){return document.getElementById(id);};
  function esc(s){return String(s==null?"":s).replace(/&/g,"&amp;").replace(/</g,"&lt;").replace(/>/g,"&gt;").replace(/"/g,"&quot;");}

  // ---------- add / edit ----------
  function openModal(open, st){
    $("modal").classList.toggle("on",open);
    $("m-msg").textContent="";$("m-msg").className="msg";
    if(!open)return;
    if(st){
      editingId=st.id;
      $("m-title").textContent="Edit student";$("m-save").textContent="Save changes";
      $("m-name").value=st.name||"";
      $("m-level").value=st.level||"";$("m-contact").value=st.contact||"";$("m-location").value=st.location||"";$("m-recipient").value=st.recipient_name||"";$("m-notes").value=st.notes||"";
      if($("m-enddate"))$("m-enddate").value=st.end_date||"";
    }else{
      editingId=null;
      $("m-title").textContent="Add student";$("m-save").textContent="Save student";
      ["m-name","m-level","m-contact","m-location","m-recipient","m-notes","m-enddate"].forEach(function(id){if($(id))$(id).value="";});
    }
    $("m-name").focus();
  }
  async function save(){
    var name=$("m-name").value.trim(),msg=$("m-msg");
    if(!name){msg.textContent="Give the student a name.";msg.className="msg err";return;}
    var fields={name:name,
      level:$("m-level").value.trim()||null,contact:$("m-contact").value.trim()||null,
      location:$("m-location").value.trim()||null,
      recipient_name:$("m-recipient").value.trim()||null,
      end_date:($("m-enddate")&&$("m-enddate").value)||null,
      notes:$("m-notes").value.trim()||null};
    $("m-save").disabled=true;
    var res=editingId
      ? await window.sb.from("students").update(fields).eq("id",editingId)
      : await window.sb.from("students").insert(TL.orgFields(Object.assign({tutor_id:userId},fields))).select("id").single();
    $("m-save").disabled=false;
    if(res.error){
      if(await TL.freeLimit(res.error)){msg.textContent="Your free plan covers 5 active students.";msg.className="msg err";return;}
      msg.textContent=res.error.message;msg.className="msg err";return;
    }
    var wasNew=!editingId;
    openModal(false);load();
    if(wasNew && TL.guide && TL.guide.on){
      var hint=document.querySelector("#modal .tg-inform"); if(hint) hint.remove();
      var nid=res.data&&res.data.id;
      TL.guide.card({step:2, done:"\u2713 "+esc(name)+" added",
        title:"Set "+esc(name)+"\u2019s weekly lesson time",
        text:"Pick the day, time and hourly rate. TutorDeck repeats it every week.",
        href:"planner?guide=1"+(nid?"&student="+encodeURIComponent(nid):""), cta:"Set lesson time"});
    }
  }

  // ---------- merge ----------
  function openMerge(open, source){
    $("merge-modal").classList.toggle("on",open);
    $("mg-msg").textContent="";$("mg-msg").className="msg";
    if(!open)return;
    mergeSource=source;
    $("mg-source").textContent=source.name;
    $("mg-target").innerHTML=students.filter(function(s){return s.id!==source.id;})
      .map(function(s){return '<option value="'+s.id+'">'+esc(s.name)+"</option>";}).join("");
  }
  async function doMerge(){
    var target=$("mg-target").value,msg=$("mg-msg");
    if(!target){msg.textContent="Pick a student to merge into.";msg.className="msg err";return;}
    $("mg-save").disabled=true;
    try{
      for(var i=0;i<3;i++){
        var table=["lessons","recurring_slots","exams"][i];
        var r=await window.sb.from(table).update({student_id:target}).eq("student_id",mergeSource.id);
        if(r.error)throw r.error;
      }
      var del=await window.sb.from("students").delete().eq("id",mergeSource.id);
      if(del.error)throw del.error;
    }catch(e){
      $("mg-save").disabled=false;
      msg.textContent="Merge failed: "+(e.message||e);msg.className="msg err";return;
    }
    $("mg-save").disabled=false;
    openMerge(false);load();
  }

  // ---------- remove ----------
  async function remove(id,name){
    if(!(await TL.confirm({title:"Remove "+name+"?",
      message:"This permanently deletes "+name+"\u2019s lessons (including their paid and unpaid records), weekly slots and exams. It can\u2019t be undone.\n\nSaved invoices are kept in Invoices, under their name.\n\nTo keep their history, use Discontinue instead.",
      confirmText:"Remove student", danger:true})))return;
    var res=await window.sb.from("students").delete().eq("id",id);
    if(res.error){TL.alert("Couldn't remove: "+res.error.message);return;}
    load();
  }
  async function setActive(id,active){
    // Reactivating a student whose scheduled end date has already passed must also clear that
    // date — otherwise they'd immediately fall back into Discontinued (end_date in the past).
    var cur=students.filter(function(s){return s.id===id;})[0];
    var fields={active:active};
    if(active && cur && TL.isEnded(cur.end_date)) fields.end_date=null;
    var res=await window.sb.from("students").update(fields).eq("id",id);
    if(res.error){
      if(await TL.freeLimit(res.error)) return;      // blocked: nothing changed, and the student's slots stay as they were
      TL.alert("Couldn't update: "+res.error.message);return;
    }
    // Keep the weekly schedule in step: discontinuing removes the student's recurring slots from the
    // Planner/Calendar (both filter active slots); reactivating brings them back. Lessons are untouched.
    try{ await window.sb.from("recurring_slots").update({active:active}).eq("student_id",id); }
    catch(e){ console.warn("Couldn't update the student's slots:",e); }
    load();
  }


  // ---------- move up a year (solo, manual, opt-in) ----------
  // Preview first; ONE confirm. Only students.level changes (and students.end_date for "Mark finished").
  // Past lessons/invoices keep the level they carry. A moved student's ACTIVE weekly slots whose level is exactly their old
  // level text follow to the new level (so future "not logged" blocks and lessons generated from them carry the new year);
  // slots with any other level (the tutor customised it, e.g. just "G3") are left alone. No database change needed.
  var muRows=[], muSlots=null;   // muSlots: active slots read when the sheet opens (null = not loaded / couldn't read)
  function muSlotCount(r){return muSlots?muSlots.filter(function(x){return String(x.student_id)===String(r.id)&&x.level===r.from;}).length:0;}
  function muMovable(r){return r.plan.status==="next";}
  function muDate(){return ($("mu-date").value||"").trim();}
  function muDateOk(d){return /^\d{4}-\d{2}-\d{2}$/.test(d)&&!isNaN(new Date(d+"T00:00:00"))&&d<=TL.todayISO();}
  function openMoveUp(open){
    $("mu-modal").classList.toggle("on",open);
    $("mu-msg").textContent="";$("mu-msg").className="msg";
    if(!open)return;
    var today=TL.todayISO(), last=TL.store.get("moveup_last");
    $("mu-date").max=today; $("mu-date").value=today;
    $("mu-datehint").textContent=(last&&/^\d{4}-\d{2}-\d{2}$/.test(last)?"You last moved students up on "+fmtD(last)+". ":"")+
      "Used as the last lesson day for anyone you mark as finished. Level changes apply as soon as you confirm.";
    muRows=students.filter(isActive).map(function(s){
      var plan=TDYearLadder.nextYear(s.level);
      return {id:s.id,name:s.name,from:s.level||"",plan:plan,on:plan.status==="next",action:"leave"};
    });
    muSlots=null;
    renderMoveUp();
    // Read-only: which active weekly slots would follow (exact level match). Tutor-scoped by row-level security.
    TL.scope(window.sb.from("recurring_slots").select("id,student_id,level")).eq("active",true).then(function(res){
      if(!$("mu-modal").classList.contains("on"))return;
      muSlots=(res&&!res.error&&res.data)?res.data:null; updateMuSummary();
    },function(){});
  }
  function renderMoveUp(){
    var list=$("mu-list"), movable=muRows.filter(muMovable);
    $("mu-allrow").style.display=movable.length?"":"none";
    $("mu-alltxt").textContent="Select all ("+movable.length+" can move up)";
    $("mu-all").checked=movable.length>0&&movable.every(function(r){return r.on;});
    if(!muRows.length){list.innerHTML='<div class="mu-none">No active students to move up.</div>';updateMuSummary();return;}
    list.innerHTML='<div class="mu-head"><span></span><span>Name</span><span>From</span><span>To</span></div>'+muRows.map(function(r,i){
      var chk, to, note="";
      if(muMovable(r)){
        chk='<label class="mu-chk"><input type="checkbox" data-mu="'+i+'"'+(r.on?" checked":"")+' aria-label="Move up '+esc(r.name)+'"></label>';
        to='<span class="mu-to">'+esc(r.plan.to)+'</span>';
      }else{
        chk='<span class="mu-chk"></span>';
        note='<small>'+(r.plan.status==="top"?"Top of range · not moved":(r.from?"Level not recognised · not moved":"No level set · not moved"))+'</small>';
        to='<span class="mu-to"><select data-mu-act="'+i+'" aria-label="What to do with '+esc(r.name)+'">'+
          [["leave","Leave"],["repeat","Repeat year"],["finish","Mark finished"]].map(function(o){return '<option value="'+o[0]+'"'+(r.action===o[0]?" selected":"")+'>'+o[1]+'</option>';}).join("")+'</select></span>';
      }
      var from=r.from?esc(r.from):'<span class="muted">—</span>';
      return '<div class="mu-row'+(muMovable(r)&&!r.on?" off":"")+'">'+chk+'<span class="mu-name">'+esc(r.name)+note+'</span>'+
        '<span class="mu-ft"><span class="mu-from">'+from+'</span><span class="mu-arrow" aria-hidden="true">→</span>'+to+'</span></div>';
    }).join("");
    list.querySelectorAll("[data-mu]").forEach(function(c){c.addEventListener("change",function(){muRows[+c.dataset.mu].on=c.checked;renderMoveUp();});});
    list.querySelectorAll("[data-mu-act]").forEach(function(sel){sel.addEventListener("change",function(){muRows[+sel.dataset.muAct].action=sel.value;updateMuSummary();});});
    updateMuSummary();
  }
  function muCounts(){
    var up=muRows.filter(function(r){return muMovable(r)&&r.on;}).length,
        fin=muRows.filter(function(r){return !muMovable(r)&&r.action==="finish";}).length,
        keep=muRows.length-up-fin,
        slots=muRows.reduce(function(n,r){return n+(muMovable(r)&&r.on?muSlotCount(r):0);},0);
    return {up:up,fin:fin,keep:keep,slots:slots};
  }
  function updateMuSummary(){
    var c=muCounts(), d=muDate(), go=$("mu-go"), bits=[];
    if(c.up)bits.push("Move up "+c.up);
    if(c.fin)bits.push("finish "+c.fin);
    go.textContent=bits.length?bits.join(" · ").replace(/^./,function(m){return m.toUpperCase();}):"Nothing to change";
    go.disabled=!bits.length;
    $("mu-sum").innerHTML=muRows.length?('<b>'+c.up+'</b> will move up'+(c.fin?', <b>'+c.fin+'</b> will be marked finished'+(muDateOk(d)?' (last lesson day '+esc(fmtD(d))+')':''):'')+
      ', <b>'+c.keep+'</b> stay as they are. '+(!c.up?'':muSlots?(c.slots?'<b>'+c.slots+'</b> weekly slot'+(c.slots===1?'':'s')+' follow to the new year. ':'No weekly slots follow. ')+'Slots with a different level':'Weekly slots at the same level follow once you confirm. Slots with a different level')+(c.up?', past lessons and invoices':'Past lessons and invoices')+' are not changed.'):'';
  }
  async function doMoveUp(){
    var msg=$("mu-msg"), d=muDate(), c=muCounts();
    msg.className="msg";msg.textContent="";
    if(!c.up&&!c.fin)return;
    if(c.fin&&!muDateOk(d)){msg.textContent="Pick a date that is today or earlier.";msg.className="msg err";return;}
    $("mu-go").disabled=true;$("mu-cancel").disabled=true;$("mu-go").textContent="Saving…";
    var failed=[],done=0;
    for(var i=0;i<muRows.length;i++){
      var r=muRows[i], q=null;
      if(muMovable(r)&&r.on) q=window.sb.from("students").update({level:r.plan.to}).eq("id",r.id).eq("level",r.from).select("id");
      else if(!muMovable(r)&&r.action==="finish") q=window.sb.from("students").update({end_date:d}).eq("id",r.id);
      if(!q)continue;
      var res=await q;
      if(res.error){failed.push(r.name+" ("+res.error.message+")");continue;}
      if(muMovable(r)&&Array.isArray(res.data)&&!res.data.length){failed.push(r.name+" (level was changed elsewhere, left as it is)");continue;}
      done++;
      // Only after the student's own update succeeded: their active slots still at the OLD level text follow. Nothing else is written.
      if(muMovable(r)&&(!muSlots||muSlotCount(r))){
        var sr=await window.sb.from("recurring_slots").update({level:r.plan.to}).eq("student_id",r.id).eq("level",r.from).eq("active",true);
        if(sr.error)failed.push(r.name+" (moved up, but weekly slots not updated: "+sr.error.message+")");
      }
    }
    $("mu-cancel").disabled=false;
    if(done)TL.store.set("moveup_last",TL.todayISO());
    if(failed.length){
      msg.textContent="Saved "+done+". Couldn’t update: "+failed.join("; ");msg.className="msg err";
      await load(); openMoveUp(true); msg.textContent="Saved "+done+". Couldn’t update: "+failed.join("; ");msg.className="msg err";return;
    }
    openMoveUp(false);
    TL.toast("Updated "+done+(done===1?" student":" students")+" ✓","ok");
    load();
  }

  // ---------- list ----------
  // A student is effectively active only if not discontinued AND their end date (if any) hasn't passed.
  function isActive(s){ return s.active!==false && !TL.isEnded(s.end_date); }
  // Short, quiet date: "30 Nov" (same year) or "30 Nov 2027" (different year).
  function fmtD(d){
    if(!d)return ""; var t=new Date(d+"T00:00:00"); if(isNaN(t))return d;
    var opts=t.getFullYear()===new Date().getFullYear()?{day:"numeric",month:"short"}:{day:"numeric",month:"short",year:"numeric"};
    return t.toLocaleDateString("en-SG",opts);
  }
  // A quiet grey line under the name — not a loud badge.
  function endLine(r){
    if(!r.end_date)return "";
    var word=TL.isEnded(r.end_date)?"ended ":"ends ";
    return '<div class="muted" style="font-size:12px;font-weight:500;margin-top:1px">'+word+esc(fmtD(r.end_date))+'</div>';
  }
  function initials(n){var w=String(n||"").split(/\s+/).filter(Boolean);return ((w[0]||"?")[0]+((w[1]||"")[0]||"")).toUpperCase();}
  function rowHtml(r,active){
    // One ⋯ menu per row; tapping anywhere else on the row opens the profile.
    // Merge (de-dupe) is no longer in the menu (v160); openMerge/doMerge + #merge-modal are kept so it can be
    // restored by adding back: '<button class="tact" data-merge="'+r.id+'">Merge with…</button>'
    var acts=active
      ? '<button class="tact" data-edit="'+r.id+'">Edit details</button>'+
        '<button class="tact" data-off="'+r.id+'">Discontinue</button><hr>'+
        '<button class="tact del" data-del="'+r.id+'">Remove</button>'
      : '<button class="tact" data-edit="'+r.id+'">Edit details</button>'+
        '<button class="tact" data-on="'+r.id+'">Reactivate</button><hr>'+
        '<button class="tact del" data-del="'+r.id+'">Remove</button>';
    var sub=[r.level,r.recipient_name].filter(Boolean).map(esc).join(" · ");
    return '<tr class="'+(active?"":"inactive")+'" data-id="'+r.id+'">'+
      '<td class="name" data-label="Name"><div class="ro-name"><span class="ro-av" aria-hidden="true">'+esc(initials(r.name))+'</span>'+
        '<span class="ro-nm"><a class="slink" href="student?id='+r.id+'">'+esc(r.name)+"</a>"+
        (sub?'<span class="ro-sub">'+sub+'</span>':'')+endLine(r)+'</span></div></td>'+
      '<td data-label="Parent">'+(r.recipient_name?esc(r.recipient_name):'<span class="muted">—</span>')+"</td>"+
      '<td data-label="Year">'+(r.level?'<span class="ro-lvl">'+esc(r.level)+'</span>':'<span class="muted">—</span>')+"</td>"+
      '<td data-label="Contact">'+(r.contact?esc(r.contact):'<span class="muted">—</span>')+"</td>"+
      '<td class="acts"><div class="rm"><button class="rmore" type="button" aria-label="Actions for '+esc(r.name)+'" aria-haspopup="true">⋯</button>'+
        '<div class="rm-menu" role="menu">'+acts+'</div></div></td></tr>';
  }
  function wire(scope){
    function find(id){return students.filter(function(s){return s.id===id;})[0];}
    scope.querySelectorAll("[data-edit]").forEach(function(b){b.addEventListener("click",function(){openModal(true,find(b.dataset.edit));});});
    scope.querySelectorAll("[data-view]").forEach(function(b){b.addEventListener("click",function(){location.href="student?id="+encodeURIComponent(b.dataset.view);});});
    scope.querySelectorAll("[data-merge]").forEach(function(b){b.addEventListener("click",function(){openMerge(true,find(b.dataset.merge));});});
    scope.querySelectorAll("[data-off]").forEach(function(b){b.addEventListener("click",function(){setActive(b.dataset.off,false);});});
    scope.querySelectorAll("[data-on]").forEach(function(b){b.addEventListener("click",function(){setActive(b.dataset.on,true);});});
    scope.querySelectorAll("[data-del]").forEach(function(b){b.addEventListener("click",function(){remove(b.dataset.del,find(b.dataset.del).name);});});
    // Mobile: rows are a compact list — tapping one (not a link/button) opens the profile.
    scope.querySelectorAll(".rmore").forEach(function(b){b.addEventListener("click",function(e){
      e.stopPropagation();var m=b.parentNode,o=!m.classList.contains("open");
      document.querySelectorAll(".rm.open").forEach(function(x){x.classList.remove("open");});m.classList.toggle("open",o);
      if(o)placeMenu(b,m.querySelector(".rm-menu"));});});
    scope.querySelectorAll(".rm-menu .tact").forEach(function(b){b.addEventListener("click",function(){var m=b.closest(".rm");if(m)m.classList.remove("open");});});
    scope.querySelectorAll("tr[data-id]").forEach(function(tr){
      tr.addEventListener("click",function(e){
        if(e.target.closest("a,button,input,label,.rm"))return;
        location.href="student?id="+encodeURIComponent(tr.dataset.id);
      });
    });
  }
  function fillOpt(id,vals,label){
    var el=$(id);if(!el)return;var cur=el.value;
    el.innerHTML='<option value="">'+label+'</option>'+vals.map(function(v){return '<option value="'+String(v).replace(/"/g,"&quot;")+'">'+esc(v)+'</option>';}).join("");
    el.value=cur;
  }
  function fillStuFilters(){
    var lvl=[],par=[];
    students.forEach(function(s){
      if(s.level&&lvl.indexOf(s.level)<0)lvl.push(s.level);
      if(s.recipient_name&&par.indexOf(s.recipient_name)<0)par.push(s.recipient_name);
    });
    fillOpt("s-level",lvl.sort(),"All years");
    fillOpt("s-parent",par.sort(),"All parents");
  }
  function clearStuFilters(){
    ["s-search","s-level","s-parent"].forEach(function(id){var el=$(id);if(el)el.value="";});
    renderRoster();
  }
  function matchesSearch(s,q){
    if(!q)return true;
    return [s.name,s.recipient_name,s.level,s.contact].some(function(v){return (v||"").toLowerCase().indexOf(q)>-1;});
  }
  function renderRoster(){
    var q=($("s-search")?$("s-search").value:"").trim().toLowerCase();
    var fLvl=$("s-level")?$("s-level").value:"";
    var fPar=$("s-parent")?$("s-parent").value:"";
    var fStat=$("s-status")?$("s-status").value:"";
    function pass(s){
      return matchesSearch(s,q) && (!fLvl||(s.level||"")===fLvl) && (!fPar||(s.recipient_name||"")===fPar);
    }
    var anyFilter=!!(q||fLvl||fPar);
    document.querySelectorAll("#ro-seg [data-st]").forEach(function(b){b.classList.toggle("on",b.dataset.st===fStat);});
    ["s-level","s-parent"].forEach(function(id){var el=$(id);if(el)el.classList.toggle("on",!!el.value);});
    if($("s-clear"))$("s-clear").style.display=anyFilter?"":"none";

    var actAll=students.filter(isActive);
    var offAll=students.filter(function(s){return !isActive(s);});
    var act=(fStat==="off")?[]:actAll.filter(pass);
    var off=(fStat==="active")?[]:offAll.filter(pass);
    $("s-count").textContent=anyFilter?(act.length+off.length)+" of "+students.length+" shown":(actAll.length?actAll.length+(actAll.length===1?" active student":" active students"):"");

    var table=$("s-table"),empty=$("s-empty"),body=$("s-body");
    if($("s-sk"))$("s-sk").remove();
    if(!actAll.length){table.style.display="none";empty.style.display="block";}
    else if(!act.length){empty.style.display="none";table.style.display="table";body.innerHTML='<tr><td colspan="5" style="color:var(--muted);padding:14px 4px">'+(fStat==="off"?"Showing discontinued only.":"No active students match these filters.")+'</td></tr>';}
    else{empty.style.display="none";table.style.display="table";body.innerHTML=act.map(function(r){return rowHtml(r,true);}).join("");wire(body);}

    // "Discontinued" view: show only that section; "Active": hide it; "All": both.
    $("s-table").closest(".card").style.display=(fStat==="off")?"none":"";
    if(offAll.length&&fStat!=="active"){
      $("disc-title").style.display="";$("disc-card").style.display="";
      $("disc-hint").textContent=offAll.length+" hidden from slot & lesson pickers";
      $("disc-body").innerHTML=off.length?off.map(function(r){return rowHtml(r,false);}).join(""):'<tr><td colspan="5" style="color:var(--muted);padding:12px 4px">No matches.</td></tr>';
      wire($("disc-body"));
    }else{$("disc-title").style.display="none";$("disc-card").style.display="none";}
  }
  // The ⋯ menu floats above the page (fixed), so the rows below can't cover it and the list's scroll box can't
  // clip it. It opens under the button, or above it when there isn't room below; scrolling closes it.
  function placeMenu(btn,menu){
    if(!menu)return;
    var r=btn.getBoundingClientRect(), mh=menu.offsetHeight, mw=menu.offsetWidth, vh=window.innerHeight;
    var bottomBar=document.querySelector(".tabbar"), limit=vh-((bottomBar&&bottomBar.offsetHeight)||0)-8;
    var top=(r.bottom+4+mh<=limit||r.top-4-mh<8)?r.bottom+4:r.top-4-mh;
    menu.style.top=Math.max(8,top)+"px"; menuY=window.scrollY;
    menu.style.left=Math.max(8,Math.min(window.innerWidth-mw-8,r.right-mw))+"px";
  }
  var menuY=0;
  function closeMenus(){document.querySelectorAll(".rm.open").forEach(function(x){x.classList.remove("open");});}
  window.addEventListener("scroll",function(){ if(Math.abs(window.scrollY-menuY)>24) closeMenus(); },{passive:true});
  window.addEventListener("resize",closeMenus);
  async function load(){
    var res=await TL.scope(window.sb.from("students").select("id,name,kind,level,contact,location,notes,active,recipient_name,end_date,pay_by_bank")).order("name");
    if(res.error){$("s-count").textContent="Couldn't load students: "+res.error.message;return;}
    students=res.data||[];
    fillStuFilters();
    renderRoster();
    guideStart();
    deepEdit();
    if(TL.coach&&$("mu-btn"))TL.coach("moveup",$("mu-btn"),"<b>New: Move up a year.</b> When the school year changes, bump your students up in one go. You see a preview first.");
  }
  // students?edit=<id>&focus=contact (from Home's "Get paid faster"): open that student's form at the WhatsApp number.
  var deepDone=false;
  function deepEdit(){
    if(deepDone)return; deepDone=true;
    var q=new URLSearchParams(location.search), id=q.get("edit"); if(!id)return;
    var st=students.filter(function(x){return String(x.id)===id;})[0]; if(!st)return;
    openModal(true,st);
    if(q.get("focus")==="contact"){
      var c=$("m-contact"), d=c&&c.closest("details"); if(d)d.open=true;
      setTimeout(function(){ if(c){ c.focus(); c.scrollIntoView({block:"center"}); } },60);
    }
    history.replaceState(null,"",location.pathname);   // a refresh won't reopen it
  }
  // First-run guide, step 1: open the Add-student form straight away (once per visit).
  var guided=false;
  function guideStart(){
    if(guided||!(TL.guide&&TL.guide.on))return; guided=true;
    TL.guide.card({step:1, title:"Add your first student",
      text:"Just a name is enough to start. You can fill in the rest any time."});
    openModal(true,null);
    TL.guide.formHint($("m-title"), "Step 1 of 3 \u00b7 Just a name is enough to start. Fill in the rest any time.");
  }

  function init(user){
    userId=user.id;
    if($("s-search"))$("s-search").addEventListener("input",renderRoster);
    ["s-level","s-parent","s-status"].forEach(function(id){var el=$(id);if(el)el.addEventListener("change",renderRoster);});
    document.querySelectorAll("#ro-seg [data-st]").forEach(function(b){b.addEventListener("click",function(){$("s-status").value=b.dataset.st;renderRoster();});});
    if($("ro-ftoggle"))$("ro-ftoggle").addEventListener("click",function(){var f=document.querySelector(".ro-filters"),o=!f.classList.contains("open");f.classList.toggle("open",o);this.setAttribute("aria-expanded",o?"true":"false");});
    document.addEventListener("click",function(){document.querySelectorAll(".rm.open").forEach(function(x){x.classList.remove("open");});});
    if($("s-clear"))$("s-clear").addEventListener("click",clearStuFilters);
    $("add-btn").addEventListener("click",function(){openModal(true,null);});
    $("m-cancel").addEventListener("click",function(){openModal(false);});
    $("modal").addEventListener("click",function(e){if(e.target===$("modal"))openModal(false);});
    $("m-save").addEventListener("click",save);
    TL.wirePostal("m-postal-btn","m-location","m-postal-msg");
    $("m-name").addEventListener("keydown",function(e){if(e.key==="Enter")save();});
    $("mu-btn").addEventListener("click",function(){openMoveUp(true);});
    $("mu-cancel").addEventListener("click",function(){openMoveUp(false);});
    $("mu-modal").addEventListener("click",function(e){if(e.target===$("mu-modal"))openMoveUp(false);});
    $("mu-go").addEventListener("click",doMoveUp);
    $("mu-date").addEventListener("input",updateMuSummary);
    $("mu-all").addEventListener("change",function(){var on=$("mu-all").checked;muRows.forEach(function(r){if(muMovable(r))r.on=on;});renderMoveUp();});
    $("mg-cancel").addEventListener("click",function(){openMerge(false);});
    $("merge-modal").addEventListener("click",function(e){if(e.target===$("merge-modal"))openMerge(false);});
    $("mg-save").addEventListener("click",doMerge);
    load();
  }
  TL.requireAuth("students",init);
})();