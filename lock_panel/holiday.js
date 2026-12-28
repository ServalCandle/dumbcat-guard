/* Dumb Cat Security Module — holiday effects (important holidays only, device local time).
 * Settings: localStorage["bm_holiday_v1"] = { enabled: true, off: { <id>: true } }
 * Exposes window.BMHoliday { holidays, load, save, setEnabled, setHoliday, isHolidayOn,
 *   todayIds, activeId, activeList, apply, preview, stopPreview, isPreviewing }
 *
 * Shared by the lock panel (index.html) and the holiday/icon page (holiday.html):
 * on a matching day the panel plays a ~10 s canvas animation and shows a small
 * mascot next to the title (.titleRow > h1). Names/rules carry zh-Hant / en / fr-CA.
 *
 * Particle effects use ONE <canvas> layer drawn at <=22 fps with pre-rendered
 * sprites (cheap on WebView/GPU), auto-stop after 10 s, and honour
 * prefers-reduced-motion.
 */
(function(){
  'use strict';
  var KEY = 'bm_holiday_v1';
  var STYLE_ID = 'bm-hday-style';
  var LAYER_ID = 'bm-hday-layer';
  var FPS_MS = 45;            // ~22 fps cap
  var AUTO_MS = 10000;        // auto-stop after 10s

  var HOLIDAYS = [
    { id:'newyear', icon:'🎆',
      name:{'zh-Hant':'元旦 / 跨年','en':'New Year','fr-CA':'Nouvel An'},
      rule:{'zh-Hant':'12 月 31 日 – 1 月 1 日','en':'Dec 31 – Jan 1','fr-CA':'31 déc. – 1er janv.'} },
    { id:'australia', icon:'🇦🇺',
      name:{'zh-Hant':'澳洲國慶日','en':'Australia Day','fr-CA':"Fête de l'Australie"},
      rule:{'zh-Hant':'1 月 26 日','en':'Jan 26','fr-CA':'26 janv.'} },
    { id:'waitangi', icon:'🇳🇿',
      name:{'zh-Hant':'紐西蘭國慶日（懷唐伊日）','en':'Waitangi Day (New Zealand Day)','fr-CA':'Jour de Waitangi (Nouvelle-Zélande)'},
      rule:{'zh-Hant':'2 月 6 日','en':'Feb 6','fr-CA':'6 févr.'} },
    { id:'valentine', icon:'💗',
      name:{'zh-Hant':'情人節','en':"Valentine's Day",'fr-CA':'Saint-Valentin'},
      rule:{'zh-Hant':'2 月 14 日','en':'Feb 14','fr-CA':'14 févr.'} },
    { id:'stpatrick', icon:'☘️',
      name:{'zh-Hant':'聖派翠克節','en':"St. Patrick's Day",'fr-CA':'Fête de la Saint-Patrick'},
      rule:{'zh-Hant':'3 月 17 日','en':'Mar 17','fr-CA':'17 mars'} },
    { id:'transday', icon:'🏳️‍⚧️',
      name:{'zh-Hant':'跨性別現身日','en':'Transgender Day of Visibility','fr-CA':'Journée de la visibilité transgenre'},
      rule:{'zh-Hant':'3 月 31 日','en':'Mar 31','fr-CA':'31 mars'} },
    { id:'easter', icon:'🥚',
      name:{'zh-Hant':'復活節','en':'Easter','fr-CA':'Pâques'},
      rule:{'zh-Hant':'復活節星期日（每年日期不同）','en':'Easter Sunday (date varies)','fr-CA':'Dimanche de Pâques (date variable)'} },
    { id:'pride', icon:'🏳️‍🌈',
      name:{'zh-Hant':'驕傲月（六月）','en':'Pride Month (June)','fr-CA':'Mois des fiertés (juin)'},
      rule:{'zh-Hant':'6 月 1 – 30 日（整月）','en':'Jun 1 – 30 (all month)','fr-CA':'1er – 30 juin (tout le mois)'} },
    { id:'canada', icon:'🇨🇦',
      name:{'zh-Hant':'加拿大國慶日','en':'Canada Day','fr-CA':'Fête du Canada'},
      rule:{'zh-Hant':'7 月 1 日','en':'Jul 1','fr-CA':'1er juillet'} },
    { id:'halloween', icon:'🎃',
      name:{'zh-Hant':'萬聖節','en':'Halloween','fr-CA':'Halloween'},
      rule:{'zh-Hant':'10 月 31 日','en':'Oct 31','fr-CA':'31 octobre'} },
    { id:'remembrance', icon:'🌺',
      name:{'zh-Hant':'一戰陣亡將士紀念日（國殤紀念日）','en':'Remembrance Day','fr-CA':'Jour du Souvenir'},
      rule:{'zh-Hant':'11 月 11 日（一戰停戰日）','en':'Nov 11 (Armistice Day)','fr-CA':'11 novembre (armistice de 1918)'} },
    { id:'transterm', icon:'🏳️‍⚧️',
      name:{'zh-Hant':'跨性別紀念日','en':'Transgender Day of Remembrance','fr-CA':'Journée du souvenir transgenre'},
      rule:{'zh-Hant':'11 月 20 日','en':'Nov 20','fr-CA':'20 novembre'} },
    { id:'thanksgiving', icon:'🦃',
      name:{'zh-Hant':'感恩節','en':'Thanksgiving','fr-CA':'Action de grâce'},
      rule:{'zh-Hant':'11 月第四個星期四','en':'4th Thursday of Nov','fr-CA':'4e jeudi de novembre'} },
    { id:'christmas', icon:'🎄',
      name:{'zh-Hant':'聖誕節','en':'Christmas','fr-CA':'Noël'},
      rule:{'zh-Hant':'12 月 24 – 26 日','en':'Dec 24 – 26','fr-CA':'24 – 26 décembre'} }
  ];

  var MASCOTS = {
    newyear: ['🎆'],
    australia: ['🇦🇺'],
    waitangi: ['🇳🇿'],
    valentine: ['💗'],
    stpatrick: ['☘️'],
    transday: ['🏳️‍⚧️'],
    easter: ['🥚'],
    pride: ['🏳️‍🌈', '🏳️‍⚧️'],
    canada: ['🇨🇦'],
    halloween: ['🎃'],
    remembrance: ['🌺'],
    transterm: ['🏳️‍⚧️'],
    thanksgiving: ['🍁', '🦃'],
    christmas: ['🎄', '☃️']
  };
  // holidays that also have a falling-particle effect (others show the title icon only)
  var EFFECTS = {
    newyear: 1, valentine: 1, stpatrick: 1, easter: 1, halloween: 1, thanksgiving: 1, remembrance: 1, christmas: 1
  };

  function load(){
    var o = {};
    try { o = JSON.parse(localStorage.getItem(KEY) || '{}') || {}; } catch(e){ o = {}; }
    var off = (o.off && typeof o.off === 'object') ? o.off : {};
    return { enabled: o.enabled !== false, off: off };
  }
  function save(s){
    try { localStorage.setItem(KEY, JSON.stringify({ enabled: !!s.enabled, off: s.off || {} })); } catch(e){}
  }

  /* ---------- date rules (device local time) ---------- */
  function easterDate(y){
    var a = y % 19, b = Math.floor(y / 100), c = y % 100, d = Math.floor(b / 4), e = b % 4;
    var f = Math.floor((b + 8) / 25), g = Math.floor((b - f + 1) / 3);
    var h = (19 * a + b - d - g + 15) % 30;
    var i = Math.floor(c / 4), k = c % 4;
    var l = (32 + 2 * e + 2 * i - h - k) % 7;
    var m = Math.floor((a + 11 * h + 22 * l) / 451);
    var month = Math.floor((h + l - 7 * m + 114) / 31);
    var day = ((h + l - 7 * m + 114) % 31) + 1;
    return { m: month, d: day };
  }
  function thanksgivingDate(y){
    var first = new Date(y, 10, 1);
    var firstThu = 1 + ((4 - first.getDay() + 7) % 7);
    return { m: 11, d: firstThu + 21 };
  }
  function isActive(h, now){
    var y = now.getFullYear(), m = now.getMonth() + 1, d = now.getDate();
    switch (h.id){
      case 'newyear': return (m === 12 && d === 31) || (m === 1 && d === 1);
      case 'valentine': return m === 2 && d === 14;
      case 'stpatrick': return m === 3 && d === 17;
      case 'easter': var e = easterDate(y); return m === e.m && d === e.d;
      case 'halloween': return m === 10 && d === 31;
      case 'thanksgiving': var t = thanksgivingDate(y); return m === t.m && d === t.d;
      case 'christmas': return m === 12 && d >= 24 && d <= 26;
      case 'australia': return m === 1 && d === 26;
      case 'waitangi': return m === 2 && d === 6;
      case 'canada': return m === 7 && d === 1;
      case 'remembrance': return m === 11 && d === 11;
      case 'transday': return m === 3 && d === 31;
      case 'pride': return m === 6;
      case 'transterm': return m === 11 && d === 20;
    }
    return false;
  }
  function todayIds(now){
    now = now || new Date();
    var out = [];
    for (var i = 0; i < HOLIDAYS.length; i++){
      if (isActive(HOLIDAYS[i], now)) out.push(HOLIDAYS[i].id);
    }
    return out;
  }
  function activeId(){
    var s = load();
    if (!s.enabled) return null;
    var t = todayIds();
    for (var i = 0; i < t.length; i++){
      if (!s.off[t[i]]) return t[i];
    }
    return null;
  }
  function dayKey(d){ return d.getFullYear() * 10000 + (d.getMonth() + 1) * 100 + d.getDate(); }

  /* ---------- helpers ---------- */
  var previewId = null;
  var lastDay = dayKey(new Date());

  function rnd(a, b){ return a + Math.random() * (b - a); }
  function pick(a){ return a[Math.floor(Math.random() * a.length)]; }
  function reduced(){
    try { return window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches; } catch(e){ return false; }
  }

  /* ---------- title mascot (tiny emoji, cheap CSS bob) ---------- */
  function ensureStyle(){
    if (document.getElementById(STYLE_ID)) return;
    var css = ''
      + '@keyframes bm-bob{0%{transform:translateY(0) rotate(-5deg)}100%{transform:translateY(-3px) rotate(5deg)}}'
      + '.bm-mascot{display:inline-flex;align-items:center;gap:2px;margin-left:2px;font-size:19px;line-height:1;pointer-events:none;user-select:none;-webkit-user-select:none;vertical-align:middle;flex:none}'
      + '.bm-mk{display:inline-block;animation:bm-bob 2.6s ease-in-out infinite alternate;transform-origin:50% 90%}'
      + '#' + LAYER_ID + '{position:fixed;inset:0;overflow:hidden;pointer-events:none;z-index:90}'
      + '#' + LAYER_ID + ' canvas{display:block;width:100%;height:100%;pointer-events:none}'
      ;
    var st = document.createElement('style');
    st.id = STYLE_ID;
    st.textContent = css;
    (document.head || document.documentElement).appendChild(st);
  }
  function setMascot(ids){
    var old = document.getElementById('bm-mascot');
    if (!ids || !ids.length || reduced()){
      if (old && old.parentNode) old.parentNode.removeChild(old);
      return;
    }
    var row = document.querySelector('.titleRow');
    if (!row){
      if (old && old.parentNode) old.parentNode.removeChild(old);
      return;
    }
    var html = '', idx = 0;
    for (var k = 0; k < ids.length; k++){
      var icons = MASCOTS[ids[k]];
      if (!icons) continue;
      for (var i = 0; i < icons.length; i++){
        html += '<span class="bm-mk" style="animation-delay:-' + (idx * 0.6).toFixed(1) + 's">' + icons[i] + '</span>';
        idx++;
      }
    }
    if (!html){
      if (old && old.parentNode) old.parentNode.removeChild(old);
      return;
    }
    if (old){ old.innerHTML = html; return; }
    var m = document.createElement('span');
    m.id = 'bm-mascot';
    m.className = 'bm-mascot';
    m.setAttribute('aria-hidden', 'true');
    m.innerHTML = html;
    var h1 = row.querySelector('h1') || row.firstChild;
    if (h1 && h1.nextSibling) row.insertBefore(m, h1.nextSibling);
    else row.appendChild(m);
  }

  /* ---------- canvas particle engine ---------- */
  var TAU = Math.PI * 2;
  var cv = null, cx = null, W = 0, H = 0, DPR = 1;
  var raf = 0, lastT = 0, startT = 0, curKind = null, parts = [], spr = null, onVis = null, autoTimer = 0, freezing = false;

  function mkCanvas(w, h){
    var c = document.createElement('canvas');
    c.width = w; c.height = h;
    return c;
  }

  /* soft radial dot sprite (white, tintable by globalAlpha) */
  function sprDot(size){
    var s = size || 32, c = mkCanvas(s, s), g = c.getContext('2d'), r = s / 2;
    var gr = g.createRadialGradient(r, r, 0, r, r, r);
    gr.addColorStop(0, 'rgba(255,255,255,1)');
    gr.addColorStop(.55, 'rgba(255,255,255,.9)');
    gr.addColorStop(1, 'rgba(255,255,255,0)');
    g.fillStyle = gr;
    g.beginPath(); g.arc(r, r, r, 0, TAU); g.fill();
    return c;
  }
  function sprGlow(color){
    var s = 64, c = mkCanvas(s, s), g = c.getContext('2d'), r = s / 2;
    var gr = g.createRadialGradient(r, r, 0, r, r, r);
    gr.addColorStop(0, color);
    gr.addColorStop(.35, color.replace(/[\d.]+\)$/, '.55)'));
    gr.addColorStop(1, color.replace(/[\d.]+\)$/, '0)'));
    g.fillStyle = gr;
    g.beginPath(); g.arc(r, r, r, 0, TAU); g.fill();
    return c;
  }
  function sprPetal(color){
    var s = 40, c = mkCanvas(s, s), g = c.getContext('2d');
    g.translate(s / 2, s / 2);
    g.fillStyle = color;
    g.beginPath();
    g.moveTo(0, -17);
    g.bezierCurveTo(11, -11, 13, 4, 0, 17);
    g.bezierCurveTo(-13, 4, -11, -11, 0, -17);
    g.fill();
    g.strokeStyle = 'rgba(255,255,255,.45)';
    g.lineWidth = 1;
    g.beginPath(); g.moveTo(0, -13); g.lineTo(0, 13); g.stroke();
    return c;
  }
  function sprLeaf(color){
    var s = 40, c = mkCanvas(s, s), g = c.getContext('2d');
    g.translate(s / 2, s / 2);
    g.fillStyle = color;
    g.beginPath();
    g.moveTo(0, -17);
    g.bezierCurveTo(10, -11, 14, 0, 0, 17);
    g.bezierCurveTo(-14, 0, -10, -11, 0, -17);
    g.fill();
    g.strokeStyle = 'rgba(0,0,0,.22)'; g.lineWidth = 1;
    g.beginPath(); g.moveTo(0, -14); g.lineTo(0, 15); g.stroke();
    return c;
  }
  function sprHeart(color){
    var s = 40, c = mkCanvas(s, s), g = c.getContext('2d');
    g.translate(s / 2, s / 2 + 2);
    g.fillStyle = color;
    g.beginPath();
    g.moveTo(0, 14);
    g.bezierCurveTo(-18, 0, -16, -14, -6, -14);
    g.bezierCurveTo(-1, -14, 0, -9, 0, -8);
    g.bezierCurveTo(0, -9, 1, -14, 6, -14);
    g.bezierCurveTo(16, -14, 18, 0, 0, 14);
    g.fill();
    return c;
  }
  function sprClover(color){
    var s = 40, c = mkCanvas(s, s), g = c.getContext('2d');
    g.translate(s / 2, s / 2);
    g.fillStyle = color;
    for (var i = 0; i < 3; i++){
      g.save(); g.rotate(i * TAU / 3 - Math.PI / 2);
      g.beginPath(); g.arc(0, -8, 7, 0, TAU); g.fill();
      g.restore();
    }
    g.strokeStyle = color; g.lineWidth = 2.4; g.lineCap = 'round';
    g.beginPath(); g.moveTo(0, 0); g.quadraticCurveTo(2, 8, 5, 14); g.stroke();
    return c;
  }
  function sprBat(color){
    var s = 64, c = mkCanvas(s, s), g = c.getContext('2d');
    g.translate(s / 2, s / 2);
    g.scale(1.15, 1.15);
    g.fillStyle = color;
    g.beginPath();
    g.moveTo(0, -6);
    g.bezierCurveTo(-4, -14, -12, -18, -24, -14);
    g.bezierCurveTo(-20, -10, -20, -4, -22, 2);
    g.bezierCurveTo(-16, -2, -10, -2, -6, 2);
    g.bezierCurveTo(-4, 4, -2, 8, 0, 12);
    g.bezierCurveTo(2, 8, 4, 4, 6, 2);
    g.bezierCurveTo(10, -2, 16, -2, 22, 2);
    g.bezierCurveTo(20, -4, 20, -10, 24, -14);
    g.bezierCurveTo(12, -18, 4, -14, 0, -6);
    g.fill();
    return c;
  }
  function sprPoppy(){
    var s = 48, c = mkCanvas(s, s), g = c.getContext('2d');
    g.translate(s / 2, s / 2);
    var cols = ['#e11d48', '#dc2626', '#e11d48', '#dc2626'];
    for (var i = 0; i < 4; i++){
      var a = i * TAU / 4;
      g.fillStyle = cols[i];
      g.beginPath(); g.arc(Math.cos(a) * 9, Math.sin(a) * 9, 10, 0, TAU); g.fill();
    }
    g.fillStyle = '#111827'; g.beginPath(); g.arc(0, 0, 6.4, 0, TAU); g.fill();
    g.fillStyle = '#f9fafb'; g.beginPath(); g.arc(0, 0, 2.2, 0, TAU); g.fill();
    return c;
  }

  function buildSprites(kind){
    var s = {};
    if (kind === 'christmas') s.dot = sprDot(32);
    else if (kind === 'thanksgiving') s.leaves = ['#f59e0b', '#ea580c', '#dc2626', '#fbbf24', '#d97706', '#b45309'].map(sprLeaf);
    else if (kind === 'valentine') s.hearts = ['#ff5c8a', '#ff2d6f', '#ff8fb3', '#fb7185', '#ffb3c9'].map(sprHeart);
    else if (kind === 'stpatrick') s.clovers = ['#22c55e', '#4ade80', '#16a34a', '#86efac'].map(sprClover);
    else if (kind === 'easter') s.petals = ['#fbcfe8', '#f9a8d4', '#fecdd3', '#fde2e4', '#fff1f2', '#fcd5e5', '#ffd6e7', '#f5d0fe'].map(sprPetal);
    else if (kind === 'remembrance') s.poppy = sprPoppy();
    else if (kind === 'halloween') s.bat = sprBat('#ffb454');
    else if (kind === 'newyear'){
      s.fw = ['#ffd166', '#ff6b9d', '#7dd3fc', '#a7f3d0', '#c084fc', '#fb923c'].map(function(c){
        return sprGlow('rgba(' + hexRgb(c) + ',1)');
      });
      s.flash = sprGlow('rgba(255,255,255,1)');
      s.dot = sprDot(16);
    }
    return s;
  }
  function hexRgb(h){
    return parseInt(h.slice(1, 3), 16) + ',' + parseInt(h.slice(3, 5), 16) + ',' + parseInt(h.slice(5, 7), 16);
  }

  function makeParts(kind){
    var p = [], i;
    if (kind === 'christmas'){
      for (i = 0; i < 30; i++) p.push({ x: rnd(0, 1), y: rnd(-1, 1), r: rnd(2.2, 5.2), v: rnd(0.045, 0.11), a: rnd(.35, .9), sw: rnd(0.4, 1.1), ph: rnd(0, TAU), am: rnd(10, 46) });
    } else if (kind === 'thanksgiving'){
      for (i = 0; i < 16; i++) p.push({ x: rnd(0, 1), y: rnd(-1, 1), s: rnd(13, 23), v: rnd(0.04, 0.095), a: rnd(.65, .95), sw: rnd(0.35, 0.9), ph: rnd(0, TAU), am: rnd(14, 50), rot: rnd(0, TAU), vr: rnd(-1.6, 1.6), c: (Math.random() * 6) | 0 });
    } else if (kind === 'valentine'){
      for (i = 0; i < 14; i++) p.push({ x: rnd(.03, .97), y: rnd(0, 1.2), s: rnd(12, 24), v: rnd(0.055, 0.1), a: rnd(.6, .95), sw: rnd(0.4, 1.0), ph: rnd(0, TAU), am: rnd(10, 34), c: (Math.random() * 5) | 0, up: 1 });
    } else if (kind === 'stpatrick'){
      for (i = 0; i < 14; i++) p.push({ x: rnd(0, 1), y: rnd(-1, 1), s: rnd(12, 22), v: rnd(0.045, 0.1), a: rnd(.55, .9), sw: rnd(0.35, 0.9), ph: rnd(0, TAU), am: rnd(12, 40), rot: rnd(0, TAU), vr: rnd(-1.2, 1.2), c: (Math.random() * 4) | 0 });
    } else if (kind === 'easter'){
      for (i = 0; i < 20; i++) p.push({ x: rnd(0, 1), y: rnd(-1, 1), s: rnd(9, 17), v: rnd(0.04, 0.09), a: rnd(.5, .88), sw: rnd(0.4, 1.0), ph: rnd(0, TAU), am: rnd(14, 44), rot: rnd(0, TAU), vr: rnd(-1.4, 1.4), c: (Math.random() * 8) | 0 });
    } else if (kind === 'remembrance'){
      for (i = 0; i < 14; i++) p.push({ x: rnd(0, 1), y: rnd(-1, 1), s: rnd(13, 21), v: rnd(0.03, 0.06), a: rnd(.55, .88), sw: rnd(0.25, 0.6), ph: rnd(0, TAU), am: rnd(8, 30), rot: rnd(0, TAU), vr: rnd(-.5, .5), c: 0 });
    } else if (kind === 'halloween'){
      for (i = 0; i < 7; i++) p.push({ x: rnd(-.2, 1), y: rnd(.08, .78), s: rnd(22, 44), v: rnd(0.035, 0.075) * (Math.random() < .5 ? 1 : -1), a: rnd(.75, .95), ph: rnd(0, TAU), am: rnd(10, 34), flap: rnd(9, 14) });
    } else if (kind === 'newyear'){
      for (var b = 0; b < 3; b++) p.push({ burst: 1, x: rnd(.2, .8), y: rnd(.16, .42), t0: b * 1.2, dur: 3.4, seed: b });
    }
    return p;
  }

  function start(kind, continuous){
    stop();
    if (!kind || reduced()) return;
    ensureStyle();
    curKind = kind;
    spr = buildSprites(kind);
    parts = makeParts(kind);

    var layer = document.createElement('div');
    layer.id = LAYER_ID;
    layer.setAttribute('aria-hidden', 'true');
    cv = document.createElement('canvas');
    layer.appendChild(cv);
    (document.body || document.documentElement).appendChild(layer);
    cx = cv.getContext('2d');
    resize();

    if (kind === 'halloween'){
      var glow = document.createElement('div');
      glow.style.cssText = 'position:absolute;inset:0;background:radial-gradient(circle at 50% 108%,rgba(255,140,40,.16),transparent 58%);pointer-events:none';
      layer.appendChild(glow);
    }

    onVis = function(){
      if (document.hidden){ if (raf){ cancelAnimationFrame(raf); raf = 0; } }
      else if (!raf){ lastT = 0; raf = requestAnimationFrame(loop); }
    };
    document.addEventListener('visibilitychange', onVis);

    startT = 0; lastT = 0;
    raf = requestAnimationFrame(loop);
    if (!continuous){
      autoTimer = setTimeout(function(){
        autoTimer = 0;
        stop();
        freezeMascot();
      }, AUTO_MS);
    }
  }

  /* stop the mascot bob but keep the emoji visible */
  function freezeMascot(){
    var m = document.getElementById('bm-mascot');
    if (!m) return;
    var k = m.querySelectorAll('.bm-mk');
    for (var i = 0; i < k.length; i++) k[i].style.animation = 'none';
    freezing = true;
  }

  function resize(){
    if (!cv) return;
    DPR = Math.min(window.devicePixelRatio || 1, 1.5);
    W = window.innerWidth || 360;
    H = window.innerHeight || 720;
    cv.width = Math.round(W * DPR);
    cv.height = Math.round(H * DPR);
    if (cx) cx.setTransform(DPR, 0, 0, DPR, 0, 0);
  }

  function stop(){
    if (autoTimer){ clearTimeout(autoTimer); autoTimer = 0; }
    if (raf){ cancelAnimationFrame(raf); raf = 0; }
    if (onVis){ document.removeEventListener('visibilitychange', onVis); onVis = null; }
    var el = document.getElementById(LAYER_ID);
    if (el && el.parentNode) el.parentNode.removeChild(el);
    cv = null; cx = null; curKind = null; parts = []; spr = null;
  }

  function loop(now){
    if (!cv) return;
    raf = requestAnimationFrame(loop);
    if (!lastT) lastT = now - FPS_MS;
    if (now - lastT < FPS_MS) return;
    var dt = Math.min(now - lastT, 100);
    lastT = now;
    if (!startT) startT = now;
    draw(now, dt);
  }

  function draw(now, dt){
    cx.clearRect(0, 0, W, H);
    var t = (now - startT) / 1000, i, p, n = parts.length;

    if (curKind === 'newyear'){ drawFireworks(t); return; }

    for (i = 0; i < n; i++){
      p = parts[i];
      var y, x, size, rot = 0, alpha = p.a;

      if (curKind === 'halloween'){
        p.x += (p.v * dt) / 1000;
        if (p.v > 0 && p.x > 1.25) p.x = -0.25;
        if (p.v < 0 && p.x < -0.25) p.x = 1.25;
        x = p.x * W;
        y = p.y * H + Math.sin(t * 0.8 + p.ph) * p.am;
        var flap = 0.62 + 0.38 * Math.abs(Math.sin(t * p.flap + p.ph));
        size = p.s;
        cx.save();
        cx.globalAlpha = alpha;
        cx.translate(x, y);
        if (p.v < 0) cx.scale(-1, 1);
        cx.rotate(Math.sin(t * 0.5 + p.ph) * 0.12);
        cx.scale(1, flap);
        cx.drawImage(spr.bat, -size / 2, -size / 2, size, size);
        cx.restore();
        continue;
      }

      // falling / rising
      var speed = p.v;
      if (p.up){
        p.y -= (speed * dt) / 1000 * 1.4;
        if (p.y < -0.15) p.y = 1.2;
        y = p.y * H;
      } else {
        p.y += (speed * dt) / 1000 * 1.4;
        if (p.y > 1.12) p.y = -0.12;
        y = p.y * H;
      }
      x = p.x * W + Math.sin(t * p.sw + p.ph) * p.am;
      size = p.s || p.r;

      if (curKind === 'christmas'){
        cx.globalAlpha = alpha;
        cx.drawImage(spr.dot, x - size, y - size, size * 2, size * 2);
      } else {
        if (p.vr) p.rot += (p.vr * dt) / 1000;
        var img = curKind === 'thanksgiving' ? spr.leaves[p.c]
                : curKind === 'valentine' ? spr.hearts[p.c]
                : curKind === 'stpatrick' ? spr.clovers[p.c]
                : curKind === 'easter' ? spr.petals[p.c]
                : spr.poppy;
        cx.save();
        cx.globalAlpha = alpha;
        cx.translate(x, y);
        cx.rotate(p.rot || 0);
        cx.drawImage(img, -size / 2, -size / 2, size, size);
        cx.restore();
      }
    }
    cx.globalAlpha = 1;
  }

  function drawFireworks(t){
    var cyc = 3.6, n = parts.length, i, j;
    for (i = 0; i < n; i++){
      var b = parts[i];
      var local = (t - b.t0) % cyc;
      if (local < 0) local += cyc;
      if (local > 2.4) continue;                 // dark gap between bursts
      var px = b.x * W, py = b.y * H;
      var col = spr.fw[b.seed % spr.fw.length];
      // flash
      var fl = Math.max(0, 1 - local / 0.35);
      if (fl > 0.01){
        cx.globalAlpha = fl * 0.9;
        cx.drawImage(spr.flash, px - 34, py - 34, 68, 68);
      }
      // sparks (deterministic pseudo-random ring per burst)
      for (j = 0; j < 26; j++){
        var ang = (j / 26) * TAU + (b.seed * 0.7);
        var rr = (j % 3 === 0 ? 0.55 : 1) * (0.75 + ((j * 37 + b.seed * 11) % 100) / 100 * 0.45);
        var dist = (local / 1.5) * 95 * rr;
        var life = Math.max(0, 1 - local / 1.6);
        if (life <= 0) break;
        var sx = px + Math.cos(ang) * dist * (1 + local * 0.12);
        var sy = py + Math.sin(ang) * dist * (1 + local * 0.12) + local * local * 9;
        var s = 4 + (j % 4);
        cx.globalAlpha = life * 0.95;
        cx.drawImage(j % 3 === 0 ? spr.dot : col, sx - s, sy - s, s * 2, s * 2);
      }
    }
    cx.globalAlpha = 1;
  }

  /* ---------- public render API ---------- */
  function render(id, mascotIds, continuous){
    ensureStyle();
    var ids = mascotIds || (id ? [id] : []);
    if (!(freezing && id && EFFECTS[id])) setMascot(ids);
    if (!id || reduced() || !EFFECTS[id]){ stop(); return; }
    freezing = false;
    start(id, continuous);
  }

  function activeList(){
    var s = load();
    if (!s.enabled) return [];
    var t = todayIds(), out = [];
    for (var i = 0; i < t.length; i++){
      if (!s.off[t[i]]) out.push(t[i]);
    }
    return out;
  }
  function apply(){
    if (previewId) return;
    var ids = activeList();
    var eff = null;
    for (var i = 0; i < ids.length; i++){
      if (EFFECTS[ids[i]]){ eff = ids[i]; break; }
    }
    render(eff, ids);
  }

  function preview(id){
    previewId = id || null;
    if (!previewId){ apply(); return; }
    render(EFFECTS[previewId] ? previewId : null, [previewId], true);
  }
  function stopPreview(){
    previewId = null;
    apply();
  }

  function setEnabled(v){
    var s = load();
    s.enabled = !!v;
    save(s);
    apply();
  }
  function setHoliday(id, v){
    var s = load();
    if (v) delete s.off[id]; else s.off[id] = true;
    save(s);
    apply();
  }
  function isHolidayOn(id){
    var s = load();
    return s.enabled && !s.off[id];
  }

  window.BMHoliday = {
    KEY: KEY,
    holidays: HOLIDAYS,
    load: load,
    save: save,
    setEnabled: setEnabled,
    setHoliday: setHoliday,
    isHolidayOn: isHolidayOn,
    todayIds: todayIds,
    activeId: activeId,
    activeList: activeList,
    apply: apply,
    preview: preview,
    stopPreview: stopPreview,
    isPreviewing: function(){ return previewId; }
  };

  window.addEventListener('resize', function(){ if (cv) resize(); });
  apply();
  setInterval(function(){
    var k = dayKey(new Date());
    if (k !== lastDay){
      lastDay = k;
      if (!previewId) apply();
    }
  }, 30000);
})();
